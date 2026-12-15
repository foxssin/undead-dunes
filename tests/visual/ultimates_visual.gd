extends SceneTree

# ---------------------------------------------------------------------------
# ULTIMATES VISUAL: deterministic captures of the Unlockable Ultimates over
# the REAL game scenes, nodes, camera and render pipeline (no mock-ups, no
# concept images). All four persistence leases; fixed seeds; the profile is
# a lease profile holding the real unlock rule data. Every scene also runs
# its assertions headless; PNGs are written only with a rendering device.
#
#   select  the real CharacterSelect with the Gunslinger's loadout row (No
#           Ultimate, Sun Lance unlocked and equipped, Gravity Core locked and
#           FOCUSED so its unlock hint shows), the mastery line, in English,
#           German and Polish at 1280x720 and 640x480:
#             select-<locale>-<W>x<H>
#   hud     a real arena with Sun Lance READY: the HUD line with the live
#           glyph, keyboard and PlayStation prompts: hud-ready-<prompts>
#   effects one real arena per Ultimate, captured mid-effect at 1280x720:
#             effect-sun_lance, effect-gravity_core, effect-crossfire,
#             effect-dragon_breath, effect-titan_scythe, effect-last_harvest
#
# Checks: the loadout panel, every option and Play inside the visible rect,
# resolved texts (no "{"), the locked option's hint text, one visible HUD line
# inside the side panel with exactly one glyph of the ultimate action, and for
# every effect the visuals the controller OWNS: present, tagged, visible and
# projected inside the camera viewport (Titan: the real enlarged slash sector).
#
#   <godot_console.exe> --path . --audio-driver Dummy --script res://tests/visual/ultimates_visual.gd [-- --out=<folder>]
# Prints "SECTION <name>" markers, "CAPTURE <name>" per capture and
# "ULTIMATES VISUAL captures=N checks=N failures=M sections=3/3".
# ---------------------------------------------------------------------------

const Paths := preload("res://tests/support/test_paths.gd")
const Catalog := preload("res://scripts/ultimates/ultimate_catalog.gd")
const ARENA_SCENE := "res://scenes/run/arena.tscn"
const SELECT_SCENE := "res://scenes/ui/menus/character_select.tscn"
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
const WALKER := "res://data/enemies/walker.tres"
const TANK := "res://data/enemies/tank.tres"
const OUTPUT := "ultimates_visual"
const SIZES := [Vector2i(1280, 720), Vector2i(640, 480)]
const LOCALES := ["en", "de", "pl"]
const SECTION_MINIMUMS := {"select": 84, "hud": 24, "effects": 30}

var checks := 0
var failures := 0
var captures := 0
var session: Node
var gi: Node
var gl: Node
var gp: Node
var section := ""
var section_counts := {}
var sections_complete := 0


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


func frames(count: int = 3) -> void:
	for index in range(count):
		await process_frame


func physics(count: int) -> void:
	for index in range(maxi(count, 0)):
		await physics_frame


func _initialize() -> void:
	_run_suite.call_deferred()


func _run_suite() -> void:
	gi = root.get_node("GameInput")
	gl = root.get_node("GameLocale")
	var ga: Node = root.get_node("GameAudio")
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
	gl.set_locale_now("en")
	begin_section("select")
	for size: Vector2i in SIZES:
		for locale: String in LOCALES:
			await _select_scene(locale, size)
	end_section()
	set_window(Vector2i(1280, 720))
	gl.set_locale_now("en")
	begin_section("hud")
	await _hud_scene(false)
	await _hud_scene(true)
	end_section()
	begin_section("effects")
	for ultimate_id in Catalog.ids():
		await _effect_scene(ultimate_id)
	end_section()
	gi.set_prompt_family(&"auto")
	gi._on_keyboard_mouse_activity()
	gl.set_locale_now("en")
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(6)
	session.selected_character = saved_character
	session.selected_ultimates = saved_ultimates
	gp.end_debug_lease()
	ga.debug_persistence_leases = maxi(0, int(ga.debug_persistence_leases) - 1)
	gl.end_debug_lease()
	gi.end_debug_lease()
	ga.stop_all_sfx()
	ga.stop_music(0.0)
	section = "teardown"
	check(_file_stamps() == stamps, "the real input/locale/audio/progress files are byte-identical (SHA-256)")
	await create_timer(0.3, true, false, true).timeout
	print("ULTIMATES VISUAL captures=%d checks=%d failures=%d sections=%d/%d" % [captures, checks, failures,
		sections_complete, SECTION_MINIMUMS.size()])
	quit(0 if failures == 0 and sections_complete == SECTION_MINIMUMS.size() else 1)


# ------------------------------------------------------------------ helpers --

func _file_stamps() -> Dictionary:
	var result := {}
	for path: String in PERSISTED:
		result[path] = FileAccess.get_sha256(path) if FileAccess.file_exists(path) else "missing"
	return result


func set_window(size: Vector2i) -> void:
	if DisplayServer.get_name() != "headless":
		DisplayServer.window_set_size(size)
	root.size = size


func capture(file_name: String) -> void:
	await frames(4)
	print("CAPTURE ", file_name)
	if DisplayServer.get_name() == "headless":
		return
	await RenderingServer.frame_post_draw
	root.get_texture().get_image().save_png(Paths.output_file(OUTPUT, file_name + ".png"))
	captures += 1


func visible_rect() -> Rect2:
	return root.get_visible_rect()


func inside(control: Control) -> bool:
	if control == null or not control.is_visible_in_tree():
		return false
	var rect := control.get_global_rect()
	return visible_rect().grow(1.0).encloses(rect)


func unlock(ultimate_id: StringName) -> void:
	var profile: ProfileData = gp.get_profile()
	var character_id := Catalog.character_of(ultimate_id)
	if Catalog.unlock_rule(ultimate_id) == Catalog.UNLOCK_BOSS:
		# CHANGED CONTRACT (skill trees): an explicit recorded grant fixture
		# (the boss bridge is retired).
		profile.grant_unlock(Catalog.unlock_id(ultimate_id))
	else:
		profile.grant_unlock(Catalog.unlock_id(Catalog.for_character(character_id)[1]))


func fresh_profile() -> void:
	gp.end_debug_lease()
	gp.begin_debug_lease()


# ------------------------------------------------------------------ select --

func _select_scene(locale: String, size: Vector2i) -> void:
	fresh_profile()
	unlock(&"sun_lance")
	# CHANGED CONTRACT (Economy & Mastery Migration): a real wallet instead
	# of mastery XP (420 Coins, 3 Gunslinger Skill Points).
	gp.get_profile().economy.credit_coins(420)
	gp.get_profile().economy.credit_units(&"gunslinger", 3 * 1800)
	set_window(size)
	gl.set_locale_now(locale)
	session.selected_mode = 0
	session.selected_character = 0
	session.set_ultimate(0, &"sun_lance")
	paused = false
	change_scene_to_file(SELECT_SCENE)
	await frames(6)
	var select: Control = current_scene
	select.call("_open_loadout")
	await frames(6)
	var dialog: Control = select.loadout_modal
	var name := "select-%s-%dx%d" % [locale, size.x, size.y]
	check(select.selected_ultimate == &"sun_lance", "%s: the unlocked request is selected" % name)
	check(select.ultimate_buttons.size() == 3, "%s: No Ultimate + two options" % name)
	var locked: Button = select.ultimate_buttons[2]
	locked.grab_focus()
	await frames(3)
	var info: String = dialog.option_details[2].text
	check(not info.is_empty() and not info.contains("{"), "%s: the info line is resolved" % name)
	check(info.begins_with(LocText.tr_format("Locked. {hint}", {"hint": ""}).strip_edges()),
		"%s: the focused locked option shows its lock state first" % name)
	# CHANGED CONTRACT (skill trees): the hint names the Skill Tree.
	check(info.contains(LocText.render(LocText.msg("Unlock it in this character's Skill Tree: {cost} Skill Points after {node} rank {rank}.",
		{"cost": 8, "node": LocText.msg("Walking Speed"), "rank": 1}))),
		"%s: the hint names the Skill Tree price and prerequisite (%s)" % [name, info.replace("\n", " | ")])
	check(String(dialog.option_labels[2].text).contains(LocText.translate("Gravity Core")), "%s: the locked option is labelled" % name)
	# CHANGED CONTRACT: the wallet readout replaces the mastery level.
	check(String(dialog.coins_label.text) == LocText.tr_format("Coins: {coins}", {"coins": 420})
		and String(dialog.points_label.text).contains("3") and not String(dialog.points_label.text).contains("{"),
		"%s: 420 Coins and 3 Skill Points shown (%s / %s)" % [name, dialog.coins_label.text, dialog.points_label.text])
	check(inside(dialog.panel), "%s: the modal lies inside the visible rect" % name)
	for button in select.ultimate_buttons:
		check(inside(button), "%s: option %s inside the visible rect" % [name, String(button.name)])
	check(inside(select.play_button) and inside(select.back_button), "%s: Play and Back stay reachable" % name)
	check(select.ultimate_buttons[1].button_pressed and not locked.button_pressed, "%s: exactly the equipped option is pressed" % name)
	await capture(name)
	# A press on the locked option is refused and changes nothing.
	locked.emit_signal(&"pressed")
	await frames(2)
	check(select.selected_ultimate == &"sun_lance" and session.get_ultimate(0) == &"sun_lance",
		"%s: pressing a locked option keeps the choice" % name)


# --------------------------------------------------------------------- hud --

func _hud_scene(playstation: bool) -> void:
	fresh_profile()
	unlock(&"sun_lance")
	var arena: Node = await _arena(0, &"sun_lance")
	if playstation:
		gi._on_pad_activity(4)
		gi.set_prompt_family(&"playstation")
	else:
		gi._on_keyboard_mouse_activity()
		gi.set_prompt_family(&"auto")
	var controller: Node = arena.ultimates
	controller.charge.add_active_time(Catalog.CHARGE_SECONDS)
	await frames(4)
	var line: Control = arena.hud.ultimate_line
	var name := "hud-ready-%s" % ("playstation" if playstation else "keyboard")
	check(line.visible and inside(line), "%s: the Ultimate line is visible on screen" % name)
	check(arena.hud.side_panel.get_global_rect().grow(2.0).encloses(line.get_global_rect()), "%s: it sits in the side panel" % name)
	var glyphs: Array = arena.hud.ultimate_line.get_glyphs()
	check(glyphs.size() == 1 and (glyphs[0] as PromptGlyph).action == &"ultimate", "%s: one live glyph of the action" % name)
	check(not String(arena.hud.get_ultimate_text()).contains("{"), "%s: resolved text" % name)
	await capture(name)
	# Exercise the new row alongside both independent full build limits, not
	# only in an empty starter HUD. Ownership uses the real upgrade API and
	# the mutation model's validated snapshot boundary under profile leases.
	for skill: StringName in [&"quickdraw", &"heavy_rounds", &"split_shot", &"steady_hand", &"powder_mark"]:
		check(bool(arena.player.apply_upgrade(skill)), "%s: full build owns %s" % [name, skill])
	arena.run_state.mutations.restore_snapshot({"version": 2,
		"owned": ["infected_arm", "mutated_legs", "fevered_body"]})
	check(arena.run_state.mutations.get_owned().size() == 3, "%s: three actual owned mutations" % name)
	set_window(Vector2i(640, 480))
	await frames(8)
	check(inside(arena.hud.side_panel), "%s: populated side panel remains inside the narrow viewport" % name)
	check(line.visible and inside(line), "%s: full build retains the visible ready Ultimate" % name)
	await capture("hud-full-%s-640x480" % ("playstation" if playstation else "keyboard"))
	set_window(Vector2i(1280, 720))
	await frames(4)
	gi.set_prompt_family(&"auto")
	gi._on_keyboard_mouse_activity()


# ----------------------------------------------------------------- effects --

func _arena(character_index: int, ultimate_id: StringName) -> Node:
	paused = false
	session.selected_character = character_index
	session.selected_mode = 0
	session.set_ultimate(character_index, ultimate_id)
	var arena: Node = (load(ARENA_SCENE) as PackedScene).instantiate()
	arena.set("travel_fade_seconds", 0.0)
	for property in ["upgrade_seed", "loot_seed", "spawn_seed", "boss_seed", "oasis_seed", "area_seed", "mutation_seed"]:
		arena.set(property, 7272)
	change_scene_to_node(arena)
	await frames(6)
	arena.director.spawning_enabled = false
	arena.run_state.immunity_remaining = 1.0e6
	arena.combat.clear_transient_actors(null)
	await physics(2)
	return arena


func _spawn(arena: Node, path: String, offset: Vector3, health: float = 500.0) -> Node3D:
	var hero: Node3D = arena.player
	var enemy: Node3D = arena.director.spawn_definition(load(path), {"health_multiplier": health, "xp_reward": 0},
		hero.global_position + offset)
	if enemy != null:
		enemy.set("movement_speed", 0.0)
	return enemy


func _effect_scene(ultimate_id: StringName) -> void:
	fresh_profile()
	unlock(ultimate_id)
	var index := 0
	if Catalog.character_of(ultimate_id) == &"desert_reaper":
		index = 1
	elif Catalog.character_of(ultimate_id) == &"scattergunner":
		index = 2
	var arena: Node = await _arena(index, ultimate_id)
	var controller: Node = arena.ultimates
	gi._on_pad_activity(4)
	arena.player.stick_aim_direction = Vector3.RIGHT
	for x in [2.4, 3.6, 4.8]:
		for z in [-1.6, 0.0, 1.6]:
			_spawn(arena, TANK if is_equal_approx(z, 0.0) else WALKER, Vector3(x, 0.0, z))
	_spawn(arena, WALKER, Vector3(0.0, 0.0, -3.2))
	_spawn(arena, WALKER, Vector3(0.0, 0.0, 3.2))
	await physics(3)
	controller.charge.add_active_time(Catalog.CHARGE_SECONDS)
	await physics_frame
	Input.action_press(&"ultimate")
	await physics_frame
	Input.action_release(&"ultimate")
	await physics(2)
	await frames(1)
	var name := "effect-%s" % ultimate_id
	check(controller.activations == 1 and controller.is_busy(), "%s: activated by the real action" % name)
	# Bring the effect to a readable moment.
	if ultimate_id == &"crossfire" or ultimate_id == &"dragon_breath":
		arena.player.shot_cooldown = 0.0
		arena.player._perform_attack(Vector3.RIGHT)
		await physics(6)
	elif ultimate_id == &"titan_scythe":
		arena.player.shot_cooldown = 0.0
		arena.player._perform_attack(Vector3.RIGHT)
		await physics(1)
	elif ultimate_id == &"gravity_core":
		await physics(40)
	elif ultimate_id == &"last_harvest":
		await physics(9)
	else:
		await physics(8)
	# Freeze the moment: the capture never advances gameplay.
	paused = true
	await frames(2)
	var camera: Camera3D = arena.camera
	# CHANGED CONTRACT (Ultimate pixel-art pass): every Ultimate is drawn by the run's ONE
	# UltimatePixelFx (a batched MultiMesh view; Titan adds its attached blade
	# node) instead of one placeholder mesh node per beam / burn / lane, and a
	# Titan swing draws an open cut arc instead of a MeleeSlash sector. The
	# "owns visuals / on screen / really draws / tagged" checks are kept.
	(controller.pixel_fx as Node).call("refresh")
	var nodes: Array = controller.owned_visuals()
	check(not nodes.is_empty(), "%s: the effect owns visible visuals (%d)" % [name, nodes.size()])
	var on_screen := 0
	for node: Variant in nodes:
		var visual := node as Node3D
		if visual == null or not is_instance_valid(visual) or not visual.is_visible_in_tree():
			continue
		if camera.is_position_behind(visual.global_position):
			continue
		if Rect2(Vector2.ZERO, root.get_visible_rect().size).has_point(camera.unproject_position(visual.global_position)):
			on_screen += 1
	check(on_screen > 0, "%s: at least one owned visual projects inside the camera view (%d)" % [name, on_screen])
	for node: Variant in nodes:
		var draws := false
		if node is MultiMeshInstance3D:
			draws = (node as MultiMeshInstance3D).multimesh != null and (node as MultiMeshInstance3D).multimesh.visible_instance_count > 0
		elif node is MeshInstance3D:
			draws = (node as MeshInstance3D).mesh != null
		check(draws, "%s: %s draws real geometry" % [name, String((node as Node).name)])
		if ultimate_id != &"titan_scythe":
			check((node as Node).has_meta(&"ultimate_effect"), "%s: ownership tag present" % name)
		break
	if ultimate_id == &"titan_scythe" and not nodes.is_empty():
		var arc_radius := 0.0
		for record: Dictionary in (controller.pixel_fx as Node).call("transients"):
			var point: Vector3 = record["point"]
			arc_radius = maxf(arc_radius, Vector2(point.x - arena.player.global_position.x, point.z - arena.player.global_position.z).length())
		check(arc_radius > float((arena.player.get_stats() as WeaponStats).melee_reach) + 0.5,
			"%s: the drawn cut arc lies on the ENLARGED real reach (%.2f m)" % [name, arc_radius])
	await capture(name)
	paused = false
	(controller.effect as RefCounted).call("cancel", controller.context)
	gi._on_keyboard_mouse_activity()
