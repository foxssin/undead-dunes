extends SceneTree

# ---------------------------------------------------------------------------
# GRAVEBOUND PURSUER VISUAL: deterministic captures over the REAL game scenes,
# nodes, camera and render pipeline (no mock-ups, no concept images). All
# four persistence leases; fixed seeds; lease profiles. Every scene also runs
# its assertions headless; PNGs are written only with a rendering device.
#
#   arrival-warning      the off-screen marked point (edge arrow) and the HUD
#                        "HUNTS YOU" banner at 900 s
#   arrival-emerge       the hunter rising out of its grave mound, on screen
#   attack-cleave        the marked 150 degree blade sector (windup)
#   attack-furrow        the marked 14 m lane (windup) and its eruption
#   attack-ring          the three broken burial arcs with their gaps
#   phase2               the raised blade (red edge/eyes) at <= 50% HP
#   chest                the special chest after the genuine defeat
#   character-select-<locale>           NORMAL CharacterSelect (EN/DE/PL, +EN
#                                       640x480): no world summary, no
#                                       Necropolis unlock text (user-specified)
#   character-select-unlocked-<locale>  the same after the unlock (no
#                                       "Unlocked - In development" line)
#   character-select-refused-en         a forged Necropolis Play is refused
#                                       with the actionable reason
#   necropolis-progress  Progress > Content row of the earned future world
# Checks: the boss and every marked piece project inside the camera viewport
# (the warning point OUTSIDE it), resolved texts, labels inside the view.
#
#   <godot_console.exe> --path . --audio-driver Dummy \
#       --script res://tests/visual/gravebound_pursuer_visual.gd [-- --out=<folder>]
# Prints "SECTION <name>", "CAPTURE <name>" per capture and
# "GRAVEBOUND PURSUER VISUAL captures=N checks=N failures=M sections=K/K".
# ---------------------------------------------------------------------------

const Paths := preload("res://tests/support/test_paths.gd")
const UnreadyWorld := preload("res://tests/support/unready_world_fixture.gd")
const DamageSource := preload("res://scripts/combat/damage_source.gd")
const ARENA_SCENE := "res://scenes/run/arena.tscn"
const SELECT_SCENE := "res://scenes/ui/menus/character_select.tscn"
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const OUTPUT := "gravebound_pursuer_visual"
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
const S_APPROACH := 1
const S_WINDUP := 2
const S_ATTACK := 3
const SECTION_MINIMUMS := {"fight": 14, "necropolis": 10}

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


func physics(count: int) -> void:
	for index in range(maxi(count, 0)):
		await physics_frame


func capture(file_name: String) -> void:
	await frames(4)
	print("CAPTURE ", file_name)
	if DisplayServer.get_name() == "headless":
		return
	await RenderingServer.frame_post_draw
	root.get_texture().get_image().save_png(Paths.output_file(OUTPUT, file_name + ".png"))
	captures += 1


func set_window(size: Vector2i) -> void:
	if DisplayServer.get_name() != "headless":
		DisplayServer.window_set_size(size)
	root.size = size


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
	gi.begin_debug_lease()
	gl.begin_debug_lease()
	ga.debug_persistence_leases += 1
	gp.begin_debug_lease()
	gl.set_locale_now("en")
	set_window(Vector2i(1280, 720))
	await _fight_scenes()
	await _necropolis_scenes()
	set_window(Vector2i(1280, 720))
	gl.set_locale_now("en")
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(6)
	session.selected_character = saved_character
	session.selected_map_id = &"desert_dunes"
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
	print("GRAVEBOUND PURSUER VISUAL captures=%d checks=%d failures=%d sections=%d/%d" % [captures, checks, failures,
		complete, SECTION_MINIMUMS.size()])
	quit(0 if failures == 0 and complete == SECTION_MINIMUMS.size() else 1)


func _file_stamps() -> Dictionary:
	var result := {}
	for path: String in PERSISTED:
		result[path] = FileAccess.get_sha256(path) if FileAccess.file_exists(path) else "missing"
	return result


func on_screen(camera: Camera3D, point: Vector3) -> bool:
	if camera.is_position_behind(point):
		return false
	return root.get_visible_rect().has_point(camera.unproject_position(point))


func wait_state(boss: Node3D, wanted: int, max_frames: int) -> bool:
	for index in range(max_frames):
		if not is_instance_valid(boss):
			return false
		if int(boss.get("state")) == wanted:
			return true
		await physics_frame
	return is_instance_valid(boss) and int(boss.get("state")) == wanted


func force_attack(arena: Node, boss: Node3D, pattern_id: StringName, distance: float) -> bool:
	var hero: Node3D = arena.player
	hero.global_position = boss.global_position + Vector3(0.0, 0.0, distance)
	boss.set("screen_check_override", 1)
	boss.set("cooldown_remaining", 0.0)
	boss.set("debug_next_pattern", pattern_id)
	return await wait_state(boss, S_WINDUP, 240)


func pieces_on_screen(arena: Node) -> int:
	var camera: Camera3D = arena.camera
	var count := 0
	for hazard: Node3D in arena.hazards.live_hazards():
		var shape: HazardShape = hazard.get("shape")
		if shape == null:
			continue
		var centre := shape.anchor3(hazard.global_position.y)
		if on_screen(camera, centre) or on_screen(camera, hazard.global_position):
			count += 1
	return count


# ------------------------------------------------------------------ fight --

func _fight_scenes() -> void:
	begin("fight")
	gp.end_debug_lease()
	gp.begin_debug_lease()
	paused = false
	session.selected_character = 0
	session.selected_mode = 0
	session.selected_map_id = &"desert_dunes"
	session.set_ultimate(0, &"")
	var arena: Node = (load(ARENA_SCENE) as PackedScene).instantiate()
	arena.set("travel_fade_seconds", 0.0)
	for property in ["upgrade_seed", "loot_seed", "spawn_seed", "boss_seed", "oasis_seed", "area_seed", "mutation_seed"]:
		arena.set(property, 7373)
	change_scene_to_node(arena)
	await frames(6)
	arena.director.spawning_enabled = false
	arena.run_state.immunity_remaining = 1.0e6
	arena.combat.clear_transient_actors(null)
	await physics(2)
	var camera: Camera3D = arena.camera
	# Arrival warning (real schedule at 900 s; the 600 boss is over).
	arena.bosses.schedule.next_event_time = 1200.0
	arena.elapsed_time = 899.95
	# The schedule uses the process clock; physics ticks can precede its
	# next advance under variable GPU frame rates. Wait for the real event.
	for arrival_tick in range(120):
		if bool(arena.bosses.is_hunter_event_active()):
			break
		await physics_frame
	check(bool(arena.bosses.is_hunter_event_active()), "arrival: the hunter warning is running")
	var point: Vector3 = arena.bosses.warning_point
	check(not on_screen(camera, point + Vector3.UP), "arrival: the marked point is off screen")
	check(bool(arena.hud.boss_banner.visible) and String(arena.hud.boss_banner.text).contains("HUNTS YOU"),
		"arrival: the HUNTS YOU banner is shown")
	await capture("arrival-warning")
	# Walk the player towards the mark so the emergence is framed.
	arena.player.global_position = point + (arena.player.global_position - point).normalized() * 10.0
	for step in range(600):
		if arena.bosses.get_boss() != null:
			break
		await physics_frame
	var boss: Node3D = arena.bosses.get_boss()
	check(boss != null, "arrival: the hunter emerged")
	if boss == null:
		return
	await physics(30)
	check(on_screen(camera, boss.global_position + Vector3.UP * 1.5), "emerge: the hunter is on screen")
	await capture("arrival-emerge")
	await wait_state(boss, S_APPROACH, 300)
	# Grave Cleave windup.
	var started: bool = await force_attack(arena, boss, &"pursuer_cleave", 3.0)
	await physics(30)
	check(started and pieces_on_screen(arena) >= 1, "cleave: the marked sector is on screen")
	await capture("attack-cleave")
	await wait_state(boss, S_APPROACH, 400)
	# Death Furrow: warning, then an eruption.
	started = await force_attack(arena, boss, &"pursuer_furrow", 7.0)
	await physics(20)
	check(started and pieces_on_screen(arena) >= 3, "furrow: the marked lane is on screen")
	await capture("attack-furrow")
	await wait_state(boss, S_ATTACK, 200)
	await physics(10)
	await capture("attack-furrow-eruption")
	await wait_state(boss, S_APPROACH, 400)
	# Burial Ring with its gaps.
	arena.player.global_position = boss.global_position + Vector3(0.0, 0.0, 6.0)
	started = await force_attack(arena, boss, &"pursuer_ring", 6.0)
	await physics(30)
	check(started and pieces_on_screen(arena) >= 4, "ring: the broken arcs are on screen")
	await capture("attack-ring")
	await wait_state(boss, S_APPROACH, 400)
	# Phase 2: the raised blade.
	boss.take_attributed_hit(float(boss.get("max_health")) * 0.5 + 1.0, DamageSource.PROJECTILE)
	await physics(12)
	check(bool(boss.call("is_phase2")), "phase2: entered at half health")
	var sheet: Sprite3D = boss.get("visual_binding").model.get_node("Body")
	check(sheet.is_visible_in_tree() and sheet.frame_coords.y in range(8, 16)
		and sheet.frame_coords.x in range(12), "phase2: the raised blade is on the active body sheet")
	arena.player.global_position = boss.global_position + Vector3(0.0, 0.0, 6.0)
	await physics(10)
	var hint := String(boss.call("get_phase_text"))
	check(hint == "pursuer.blade_is_raised" and not tr(hint).is_empty() and tr(hint) != hint,
		"phase2: the raised blade hint resolves through the catalog")
	await capture("phase2")
	# The genuine defeat and the special chest.
	boss.take_attributed_hit(float(boss.get("health")) + 1.0, DamageSource.PROJECTILE)
	await frames(2)
	check(int(arena.hunter_boss.victories) == 1, "chest: the genuine victory")
	for step in range(12):
		if arena.reward_chests.reserved_points().size() > 0:
			break
		arena.reward_chests.advance(0.016)
		await frames(1)
	var points: Array = arena.reward_chests.reserved_points()
	check(points.size() == 1, "chest: exactly one chest placed")
	if points.size() == 1:
		arena.player.global_position = (points[0] as Vector3) + Vector3(0.0, 0.0, 3.0)
		await physics(20)
		check(on_screen(camera, points[0] as Vector3), "chest: on screen")
	await capture("chest")
	check(gp.is_achievement_earned(&"hunter_becomes_hunted"), "chest: the achievement notice was raised")


# ------------------------------------------------------------- necropolis --

func _open_select(locale: String, size: Vector2i) -> Control:
	set_window(size)
	gl.set_locale_now(locale)
	paused = false
	change_scene_to_file(SELECT_SCENE)
	await frames(6)
	return current_scene as Control


func _select_capture(locale: String, size: Vector2i, name_value: String, absent: Array) -> void:
	# CHANGED CONTRACT (dedicated starting-world selection): the NORMAL character
	# selection shows ONE read-only summary of the world confirmed in
	# MapSelection ("World: Desert Dunes") and no Necropolis unlock
	# explanation (the refusal label stays hidden); controller focus is unchanged.
	var select: Control = await _open_select(locale, size)
	var label: Label = select.get("world_label")
	var shown := _visible_text(select)
	var clean := not shown.contains("{")
	for fragment: Variant in absent:
		clean = clean and not shown.contains(String(fragment))
	check(label != null and not label.visible and String(label.text).is_empty() and clean,
		"%s: no refusal / Necropolis unlock line" % name_value)
	var summary: Label = select.get("world_summary")
	var expected := LocText.tr_format("World: {world}", {"world": LocText.translate("Desert Dunes")})
	check(summary != null and summary.is_visible_in_tree() and String(summary.text) == expected
		and root.get_visible_rect().grow(1.0).encloses(summary.get_global_rect()),
		"%s: the confirmed world is summarised ('%s')" % [name_value, expected])
	check(_buttons_ok(select), "%s: Play / Loadout / Skill Tree focusable, inside the view, focus links valid" % name_value)
	await capture(name_value)


func _buttons_ok(select: Control) -> bool:
	var view_rect := root.get_visible_rect().grow(1.0)
	var play: Button = select.get("play_button")
	var loadout: Button = select.get("loadout_button")
	var skill_tree: Button = select.get("skill_tree_button")
	for control: Button in [play, loadout, skill_tree]:
		if control == null or not control.is_visible_in_tree() or control.disabled or control.focus_mode == Control.FOCUS_NONE \
				or not view_rect.encloses(control.get_global_rect()):
			return false
	return loadout.get_node(loadout.focus_neighbor_bottom) == play and loadout.get_node(loadout.focus_neighbor_right) == skill_tree \
		and skill_tree.get_node(skill_tree.focus_neighbor_left) == loadout and skill_tree.get_node(skill_tree.focus_neighbor_bottom) == play


func _visible_text(node: Node) -> String:
	# Every VISIBLE label / button text (the source and its translation).
	var parts := PackedStringArray()
	var raw := ""
	if node is Label and (node as Label).is_visible_in_tree():
		raw = (node as Label).text
	elif node is Button and (node as Button).is_visible_in_tree():
		raw = (node as Button).text
	if not raw.is_empty():
		parts.append(raw)
		parts.append(node.tr(raw))
	for child in node.get_children():
		var inner := _visible_text(child)
		if not inner.is_empty():
			parts.append(inner)
	return "\n".join(parts)


func _necropolis_scenes() -> void:
	begin("necropolis")
	gp.end_debug_lease()
	# The in-development captures use an UNREADY fixture copy of the Necropolis
	# (same rule, hint and texts); the shipped Necropolis is playable.
	gp.begin_debug_lease({"catalog": UnreadyWorld.catalog_with_unready(
		load("res://data/progression/progression_catalog.tres") as ProgressionCatalog)})
	session.selected_map_id = &"desert_dunes"
	var locked := {"en": ["Necropolis: Locked", "Defeat the Gravebound Pursuer"],
		"de": ["Nekropole: Gesperrt", "Besiege den Grabgebundenen Verfolger"],
		"pl": ["Nekropolia: zablokowane", "Pokonaj Grobowego Prześladowcę"]}
	for locale: String in ["en", "de", "pl"]:
		await _select_capture(locale, Vector2i(1280, 720), "character-select-%s" % locale, locked[locale])
	await _select_capture("en", Vector2i(640, 480), "character-select-en-640x480", locked["en"])
	var run: ProgressRun = gp.begin_run({"character_id": &"gunslinger", "mode": &"endless", "starting_map_id": &"desert_dunes"})
	run.record_kill(&"gravebound_pursuer", 5)
	run.record_scheduled_boss(5)
	run.record_hunter_victory(5, &"gravebound_pursuer")
	run.abandon()
	var opened := {"en": ["Necropolis: Unlocked - In development"],
		"de": ["Nekropole: Freigeschaltet – in Entwicklung"],
		"pl": ["Nekropolia: odblokowane — w przygotowaniu"]}
	for locale: String in ["en", "de", "pl"]:
		await _select_capture(locale, Vector2i(1280, 720), "character-select-unlocked-%s" % locale, opened[locale])
	# A forged / unavailable world is still refused by Play, with actionable
	# feedback (the only time the status label shows).
	var refusing: Control = await _open_select("en", Vector2i(1280, 720))
	session.selected_map_id = &"necropolis"
	var refused_before := int(refusing.get("refused_plays"))
	refusing.call("_play")
	await frames(3)
	var feedback: Label = refusing.get("world_label")
	check(current_scene == refusing and int(refusing.get("refused_plays")) == refused_before + 1 and feedback.visible
		and String(feedback.text).contains("still in development")
		and root.get_visible_rect().grow(1.0).encloses(feedback.get_global_rect()),
		"refused: a forged Necropolis selection is refused and says why")
	await capture("character-select-refused-en")
	session.selected_map_id = &"desert_dunes"
	set_window(Vector2i(1280, 720))
	gl.set_locale_now("en")
	change_scene_to_file(TITLE_SCENE)
	await frames(6)
	var title: Node = current_scene
	title.get("progress_button").emit_signal(&"pressed")
	await frames(3)
	var screen: Control = title.get("progress_screen")
	screen.call("_select_tab", 1)
	await frames(4)
	var ids: Array = screen.call("get_row_ids")
	var row := ids.find(&"starting_map.necropolis")
	check(row >= 0 and String(screen.call("get_row_text", row)).contains("Unlocked - In development"), "progress: the Content row")
	await capture("necropolis-progress")
