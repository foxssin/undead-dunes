extends SceneTree

# ---------------------------------------------------------------------------
# CARRION SWARM VISUAL (docs/PASSIVES.md "Carrion Swarm"): REAL rendered
# captures of the equipped Carrion Swarm in the shipped arena for all three
# characters, at the base form (rank 0: one wave of three vultures) and at
# max (rank III: five birds raking up to three enemies, the second wave), at
# 1280x720 and the compact 640x480, plus its card in the passive selection
# dialog (locked and owned, keyboard focus scrolls it into view, Equip with
# the armed dialog; EN / DE / PL) and travel / Restart / result. What is seen
# is what strikes: every drawn vulture and its dive shadow sit on the
# effect's authoritative swept position of the same step, spectral feathers
# on the struck enemy's aim; no idle follower, pooled sprites only. With a
# real display the RENDERER is asserted (Forward+ or GL Compatibility) and
# the drawn pixels are compared with the same frame without ONLY the birds,
# ONLY the shadows, ONLY the feathers. Run it once per renderer:
#
#   <godot.exe> --path . --audio-driver Dummy --rendering-method forward_plus \
#       --script res://tests/visual/carrion_swarm_visual.gd -- --out=<folder>/forward
#   <godot.exe> --path . --audio-driver Dummy --rendering-method gl_compatibility \
#       --script res://tests/visual/carrion_swarm_visual.gd -- --out=<folder>/compat
#
# The geometry checks also run headless (no captures, no pixel checks); every
# section minimum counts only checks that run in every mode.
# Summary: "CARRION SWARM VISUAL captures=N checks=N failures=0 sections=3/3".
# Scripts that name autoloads are reached through the running scene, never
# preloaded here.
# ---------------------------------------------------------------------------

const Paths := preload("res://tests/support/test_paths.gd")
const Rules := preload("res://scripts/passives/carrion_swarm_rules.gd")
const View := preload("res://scripts/passives/carrion_swarm_view.gd")
const ARENA_SCENE := "res://scenes/run/arena.tscn"
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const SELECT_SCENE := "res://scenes/ui/menus/character_select.tscn"
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
const WALKER := "res://data/enemies/walker.tres"
const CHARACTER_IDS: Array[StringName] = [&"gunslinger", &"desert_reaper", &"scattergunner"]
const SIZES: Array[Vector2i] = [Vector2i(1280, 720), Vector2i(640, 480)]
const RENDERERS := ["forward_plus", "gl_compatibility"]
const SECTION_MINIMUMS := {"ranks": 72, "selection": 40, "lifecycle": 6}
const GROUNDED := &"carrion_vultures_defeated_25"
const RUN_FACTS := {"character_id": &"gunslinger", "mode": &"endless", "starting_map_id": &"desert_dunes", "eligible": true}
const NAMES := {"en": "Carrion Swarm", "de": "Aasschwarm", "pl": "Rój Padlinożerców"}
const MIN_CHANGED_PIXELS := 6

var checks := 0
var failures := 0
var captures := 0
var section := ""
var section_counts := {}
var sections_complete := 0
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
	gp.begin_debug_lease()
	gl.set_locale_now("en")
	var renderer := String(RenderingServer.get_current_rendering_method())
	print("RENDERER ", renderer, " display=", DisplayServer.get_name())
	begin_section("ranks")
	if not headless():
		check(RENDERERS.has(renderer), "a real renderer is active (%s)" % renderer)
	for index in range(CHARACTER_IDS.size()):
		await _ranks_scenario(index, SIZES[index % SIZES.size()])
	# A second character (the Gunslinger) at the compact 640x480 window; the
	# loop above already covers the Desert Reaper there, so this adds unique shots.
	await _ranks_scenario(0, SIZES[1])
	end_section()
	begin_section("selection")
	for dimensions in SIZES:
		await _selection_scenario(dimensions, "en")
	await _selection_scenario(SIZES[1], "de")
	await _selection_scenario(SIZES[0], "pl")
	end_section()
	begin_section("lifecycle")
	await _lifecycle_scenario()
	end_section()
	paused = false
	gl.set_locale_now("en")
	change_scene_to_file(TITLE_SCENE)
	await frames(6)
	set_window(SIZES[0])
	session.selected_character = saved_character
	session.selected_mode = saved_mode
	gp.end_debug_lease()
	gl.end_debug_lease()
	gi.end_debug_lease()
	ga.debug_persistence_leases = maxi(0, int(ga.debug_persistence_leases) - 1)
	ga.stop_all_sfx()
	ga.stop_music(0.0)
	section = "teardown"
	check(_file_stamps() == stamps, "the real input/locale/audio/progress files are byte-identical (SHA-256)")
	if not headless():
		check(captures >= 16, "base, max, selection and lifecycle captures were written (%d)" % captures)
	await create_timer(0.3, true, false, true).timeout
	print("CARRION SWARM VISUAL captures=%d checks=%d failures=%d sections=%d/%d" % [captures, checks, failures,
		sections_complete, SECTION_MINIMUMS.size()])
	quit(0 if failures == 0 and sections_complete == SECTION_MINIMUMS.size() else 1)


# ---------------------------------------------------------------- helpers --

func headless() -> bool:
	return DisplayServer.get_name() == "headless"


func _file_stamps() -> Dictionary:
	var result := {}
	for path: String in PERSISTED:
		result[path] = FileAccess.get_sha256(path) if FileAccess.file_exists(path) else "missing"
	return result


func frames(count: int = 3) -> void:
	for index in range(count):
		await process_frame


func physics(count: int) -> void:
	for index in range(maxi(count, 0)):
		await physics_frame


func steps_for(seconds: float) -> int:
	return int(ceilf(seconds * float(Engine.physics_ticks_per_second)))


func tap_key(code: Key) -> void:
	for down in [true, false]:
		var event := InputEventKey.new()
		event.physical_keycode = code
		event.keycode = code
		event.pressed = down
		Input.parse_input_event(event)
		await frames(2)


func click(control: Control) -> void:
	# A real mouse click at the control's centre (canvas -> window transform,
	# as in tests/visual/passive_selection_visual.gd).
	var logical := control.get_global_transform_with_canvas() * (control.size * 0.5)
	var at := root.get_final_transform() * logical
	for down in [true, false]:
		var event := InputEventMouseButton.new()
		event.button_index = MOUSE_BUTTON_LEFT
		event.pressed = down
		event.position = at
		event.global_position = at
		Input.parse_input_event(event)
		await frames(1)


func inside(control: Control) -> bool:
	return control != null and control.is_visible_in_tree() and root.get_visible_rect().grow(1).encloses(control.get_global_rect())


func capture(file_name: String) -> void:
	if headless():
		return
	await RenderingServer.frame_post_draw
	var renderer := String(RenderingServer.get_current_rendering_method())
	root.get_texture().get_image().save_png(Paths.output_file("carrion_swarm", "%s-%s.png" % [file_name, renderer]))
	captures += 1


func set_window(dimensions: Vector2i) -> void:
	if not headless():
		DisplayServer.window_set_size(dimensions)
	root.size = dimensions


func lease_profile(earn: bool) -> bool:
	# A fresh in-memory profile; `earn`: Grounded earned the GENUINE way (a
	# real eligible run with 25 Carrion Vulture kills reaching its result).
	paused = false
	gp.end_debug_lease()
	gp.begin_debug_lease({"store": MemoryProfileStore.new(ProfileOwner.local_owner())})
	if not earn:
		return not bool(gp.is_achievement_earned(GROUNDED))
	var run: ProgressRun = gp.begin_run(RUN_FACTS.duplicate())
	if run == null:
		return false
	for index in range(25):
		run.record_kill(&"carrion_vulture")
	run.finish({"victory": false, "elapsed": 200.0, "kills": 25, "bosses_defeated": 0})
	await frames(2)
	return bool(gp.is_achievement_earned(GROUNDED))


func equip_profile(character_id: StringName) -> bool:
	var earned: bool = await lease_profile(true)
	return earned and bool(gp.equip_passive(character_id, 0, Rules.ID).ok)


func new_arena(character_index: int) -> Node:
	paused = false
	session.selected_character = character_index
	session.selected_mode = 0
	session.set_ultimate(character_index, &"")
	var arena: Node = (load(ARENA_SCENE) as PackedScene).instantiate()
	arena.set("travel_fade_seconds", 0.0)
	arena.set("area_seed", 77)
	for property in ["spawn_seed", "upgrade_seed", "loot_seed", "boss_seed", "oasis_seed", "mutation_seed"]:
		arena.set(property, 8383)
	change_scene_to_node(arena)
	await frames(5)
	if arena.get("passives") == null:
		return null
	arena.director.spawning_enabled = false
	arena.run_state.immunity_remaining = 1.0e6
	arena.combat.clear_transient_actors(null)
	await physics(2)
	return arena


func effect_of(arena: Node) -> RefCounted:
	return (arena.passives as Node).get("swarm") if arena != null and arena.get("passives") != null else null


func view_of(arena: Node) -> Node3D:
	return (arena.passives as Node).get("swarm_view")


func open_direction(arena: Node, distance: float) -> Vector3:
	var space: PhysicsDirectSpaceState3D = (arena.player as Node3D).get_world_3d().direct_space_state
	var from: Vector3 = arena.player.global_position
	for index in range(16):
		var angle := TAU * float(index) / 16.0
		var direction := Vector3(cos(angle), 0.0, sin(angle))
		var end := from + direction * (distance + Rules.TAIL) + Vector3.UP * Rules.AIM_HEIGHT
		if space.intersect_ray(PhysicsRayQueryParameters3D.create(from + Vector3.UP * Rules.EYE_HEIGHT, end, 1)).is_empty():
			return direction
	return Vector3.RIGHT


func cluster(arena: Node, direction: Vector3, distance: float) -> Array[Node3D]:
	var result: Array[Node3D] = []
	var side := direction.cross(Vector3.UP).normalized()
	var centre: Vector3 = arena.player.global_position + direction * distance
	for offset: Vector3 in [Vector3.ZERO, side * 0.9 + direction * 0.4, -side * 0.9 + direction * 0.4]:
		var enemy: Node3D = arena.director.spawn_definition(load(WALKER), {"health_multiplier": 1000.0, "xp_reward": 0,
			"elite": false}, centre + offset)
		if enemy != null:
			enemy.set("movement_speed", 0.0)
			result.append(enemy)
	return result


func striking_bird(arena: Node, wave_serial: int) -> Dictionary:
	# A bird of wave `wave_serial` (-1 = any) in its STRIKE glide, {} if none.
	for bird: Dictionary in effect_of(arena).call("active_birds"):
		if int(bird.phase) == Rules.PHASE_STRIKE and (wave_serial < 0 or int(bird.wave) == wave_serial):
			return bird
	return {}


func wait_strike_moment(arena: Node, bursts_before: int, wave_kind: int, seconds: float) -> bool:
	# Physics steps until the step in which a strike burst feathers (after
	# `bursts_before`) while the latest wave is of `wave_kind` and one of its
	# birds is still gliding. The caller checks that very step before the
	# next physics step.
	var effect := effect_of(arena)
	var view := view_of(arena)
	var last := int(view.get("bursts"))
	for index in range(steps_for(seconds)):
		await physics_frame
		var now := int(view.get("bursts"))
		var burst_now := now > last and now > bursts_before
		last = now
		var waves: Array = effect.call("wave_log")
		if not burst_now or waves.is_empty() or int(waves[waves.size() - 1].kind) != wave_kind:
			continue
		if not striking_bird(arena, int(waves[waves.size() - 1].serial)).is_empty():
			return true
	return false


func drawn_matches(arena: Node) -> bool:
	# Every flying bird is drawn at the effect's position of this step, its
	# shadow on the floor straight below; waiting birds are not drawn.
	var drawn := {}
	for record: Dictionary in view_of(arena).call("drawn_birds"):
		drawn[int(record.slot)] = record
	var flying := 0
	for bird: Dictionary in effect_of(arena).call("active_birds"):
		if int(bird.phase) == Rules.PHASE_WAIT:
			if drawn.has(int(bird.slot)):
				return false
			continue
		flying += 1
		var record: Dictionary = drawn.get(int(bird.slot), {})
		var at: Vector3 = bird.position
		if record.is_empty() or (record.position as Vector3).distance_to(at) > 0.0001:
			return false
		var shadow: Vector3 = record.shadow
		if absf(shadow.x - at.x) > 0.0001 or absf(shadow.z - at.z) > 0.0001 \
				or absf(shadow.y - (float(bird.floor_y) + View.SHADOW_LIFT)) > 0.0001:
			return false
	return flying > 0 and drawn.size() == flying


func feather_on_struck(arena: Node) -> Vector3:
	# A visible feather near the LAST struck enemy's aim (INF when none).
	var entries: Array = effect_of(arena).call("hit_log")
	if entries.is_empty():
		return Vector3.INF
	var aim: Vector3 = entries[entries.size() - 1].enemy_aim
	for feather: Sprite3D in view_of(arena).get("feathers"):
		if feather.visible and feather.global_position.distance_to(aim) <= View.FEATHER_SPREAD + View.FEATHER_FALL * 0.25 + 0.1:
			return feather.global_position
	return Vector3.INF


func projected(point: Vector3) -> Vector2:
	var camera: Camera3D = root.get_camera_3d()
	return camera.unproject_position(point) if camera != null else Vector2.ZERO


func changed_pixels_alone(layers: Array) -> Array[int]:
	# REAL renderer check of ONE sprite group at a time (paused once): the
	# frame with and without ONLY that group, around its SCREEN point.
	var counts: Array[int] = []
	if headless():
		return counts
	paused = true
	await RenderingServer.frame_post_draw
	var shown := root.get_texture().get_image()
	for layer: Dictionary in layers:
		var hidden_nodes: Array[Node3D] = []
		for node: Variant in layer.hide:
			if is_instance_valid(node) and node is Node3D and (node as Node3D).visible:
				(node as Node3D).visible = false
				hidden_nodes.append(node)
		await process_frame
		await RenderingServer.frame_post_draw
		var hidden := root.get_texture().get_image()
		for node in hidden_nodes:
			node.visible = true
		counts.append(_changed_near(shown, hidden, layer.point))
	await process_frame
	paused = false
	return counts


func _changed_near(shown: Image, hidden: Image, point: Vector2) -> int:
	var scale_x := float(shown.get_width()) / maxf(1.0, float(root.get_visible_rect().size.x))
	var scale_y := float(shown.get_height()) / maxf(1.0, float(root.get_visible_rect().size.y))
	var cx := int(point.x * scale_x)
	var cy := int(point.y * scale_y)
	var count := 0
	for y in range(maxi(cy - 6, 0), mini(cy + 7, shown.get_height())):
		for x in range(maxi(cx - 6, 0), mini(cx + 7, shown.get_width())):
			var a := shown.get_pixel(x, y)
			var b := hidden.get_pixel(x, y)
			if absf(a.r - b.r) + absf(a.g - b.g) + absf(a.b - b.b) > 0.12:
				count += 1
	return count


func pixel_checks(arena: Node, tag: String) -> void:
	# The striking bird, its shadow and a feather, each alone (real renderer).
	var bird := striking_bird(arena, -1)
	var feather := feather_on_struck(arena)
	if headless() or bird.is_empty() or feather == Vector3.INF:
		return
	var at: Vector3 = bird.position
	var view := view_of(arena)
	var counts: Array[int] = await changed_pixels_alone([
		{"hide": view.get("birds"), "point": projected(at)},
		{"hide": view.get("shadows"), "point": projected(Vector3(at.x, float(bird.floor_y) + View.SHADOW_LIFT, at.z))},
		{"hide": view.get("feathers"), "point": projected(feather)}])
	check(counts.size() == 3 and counts[0] >= MIN_CHANGED_PIXELS, "%s: the renderer draws the vulture on its swept point (%s)" % [tag, str(counts)])
	check(counts.size() == 3 and counts[1] >= MIN_CHANGED_PIXELS, "%s: the renderer draws its dive shadow below it (%s)" % [tag, str(counts)])
	check(counts.size() == 3 and counts[2] >= MIN_CHANGED_PIXELS, "%s: the renderer draws the feathers on the struck enemy (%s)" % [tag, str(counts)])


# ------------------------------------------------------------------ ranks --

func _ranks_scenario(character_index: int, dimensions: Vector2i) -> void:
	var character_id := CHARACTER_IDS[character_index]
	var tag := "%s-%dx%d" % [character_id, dimensions.x, dimensions.y]
	set_window(dimensions)
	check(await equip_profile(character_id), "%s: Grounded earned through a real run; equipped" % tag)
	var arena: Node = await new_arena(character_index)
	check(arena != null and effect_of(arena) != null, "%s: the arena composed the swarm" % tag)
	if arena == null or effect_of(arena) == null:
		return
	var effect := effect_of(arena)
	var view := view_of(arena)
	check((arena.passives as Node).owned_visuals().is_empty(), "%s: no idle follower before the first wave" % tag)
	var direction := open_direction(arena, 4.0)
	check(cluster(arena, direction, 4.0).size() == 3, "%s: a group of three enemies" % tag)
	# BASE: one wave of three vultures.
	check(await wait_strike_moment(arena, 0, Rules.WAVE_FIRST, Rules.INTERVAL + 1.0), "%s base: a vulture strikes the group" % tag)
	var waves: Array = effect.call("wave_log")
	check(waves.size() == 1 and int(waves[0].birds) == 3 and int(waves[0].cap) == 1, "%s base: one wave of three birds" % tag)
	check(drawn_matches(arena), "%s base: every drawn vulture and shadow is on the effect's swept position" % tag)
	check(feather_on_struck(arena) != Vector3.INF, "%s base: spectral feathers burst on the struck enemy" % tag)
	check((arena.passives as Node).owned_visuals().size() <= int(view.call("pool_size")), "%s base: pooled sprites" % tag)
	await pixel_checks(arena, tag + " base")
	await capture("carrion-%s-base" % tag)
	await physics(steps_for(1.2))
	check((arena.passives as Node).owned_visuals().is_empty() and int(effect.call("live_count")) == 0,
		"%s base: every vulture is gone after the swoop" % tag)
	# MAX: rank III (cumulative).
	for rank in range(Rules.MAX_RANK):
		check(bool(arena.player.upgrades.apply(Rules.CARD_ID)), "%s: rank %d chosen" % [tag, rank + 1])
	var bursts := int(view.get("bursts"))
	check(await wait_strike_moment(arena, bursts, Rules.WAVE_SECOND, Rules.INTERVAL + 1.5),
		"%s max: the second wave strikes" % tag)
	waves = effect.call("wave_log")
	var last: Dictionary = waves[waves.size() - 1]
	var before: Dictionary = waves[waves.size() - 2] if waves.size() >= 2 else {}
	check(int(last.kind) == Rules.WAVE_SECOND and int(before.get("kind", -1)) == Rules.WAVE_FIRST and int(last.birds) == 5
		and int(before.get("birds", 0)) == 5 and int(last.cap) == 3, "%s max: two waves of five birds, three targets each" % tag)
	check(drawn_matches(arena), "%s max: every drawn vulture and shadow is on the effect's swept position" % tag)
	check(feather_on_struck(arena) != Vector3.INF, "%s max: feathers on the struck enemy" % tag)
	var distinct := true
	var birds := {}
	for entry: Dictionary in effect.call("hit_log"):
		var key := "%d:%d" % [int(entry.wave), int(entry.bird)]
		var struck: Array = birds.get(key, [])
		distinct = distinct and not struck.has(int(entry.key)) and struck.size() < Rules.PIERCE_TARGETS
		struck.append(int(entry.key))
		birds[key] = struck
	check(distinct and (arena.passives as Node).owned_visuals().size() <= int(view.call("pool_size")),
		"%s max: no bird strikes an enemy twice or more than three; pooled sprites" % tag)
	await pixel_checks(arena, tag + " max")
	await capture("carrion-%s-max" % tag)


# -------------------------------------------------------------- selection --

func open_loadout(locale: String, dimensions: Vector2i) -> Control:
	set_window(dimensions)
	gl.set_locale_now(locale)
	await frames()
	session.selected_character = 0
	session.set_ultimate(0, &"")
	change_scene_to_file(SELECT_SCENE)
	await frames(8)
	var select: Control = current_scene
	await tap_key(KEY_M)
	await frames(4)
	return select


func open_slot(select: Control, index: int) -> Control:
	var slot: Button = (select.loadout_modal.passive_panel.get("slot_buttons") as Array)[index]
	slot.grab_focus()
	await frames(2)
	await tap_key(KEY_ENTER)
	await frames(6)
	return select.loadout_modal.passive_panel.get("select_modal")


func reach_card(picker: Control, passive_id: StringName) -> bool:
	# Real keyboard navigation: from the FIRST card down the list until the
	# card has focus (bounded); the list must scroll it into view.
	var cards: Array = picker.call("visible_cards")
	if cards.is_empty():
		return false
	(picker.call("card_button", cards[0]) as Control).grab_focus()
	await frames(2)
	var target: Control = picker.call("card_button", passive_id)
	for index in range(cards.size() + 2):
		if root.gui_get_focus_owner() == target:
			break
		await tap_key(KEY_DOWN)
	await frames(4)
	return root.gui_get_focus_owner() == target


func card_text(card: Control) -> String:
	var texts := PackedStringArray()
	for label: Label in card.find_children("*", "Label", true, false):
		texts.append(label.text)
	return " | ".join(texts)


func wait_armed(picker: Control) -> bool:
	for index in range(60):
		if bool(picker.call("is_armed")):
			return true
		await create_timer(0.05, true, false, true).timeout
	return false


func _selection_scenario(dimensions: Vector2i, locale: String) -> void:
	var tag := "%s-%dx%d" % [locale, dimensions.x, dimensions.y]
	# LOCKED: Grounded not earned.
	check(await lease_profile(false), "%s: a fresh profile without Grounded" % tag)
	var select: Control = await open_loadout(locale, dimensions)
	var picker: Control = await open_slot(select, 0)
	check(picker != null and picker.visible, "%s: slot 1 opens the selection dialog" % tag)
	if picker == null or not picker.visible:
		return
	check(await reach_card(picker, Rules.ID), "%s: keyboard Down reaches the Carrion Swarm card" % tag)
	var card: Control = picker.call("card_button", Rules.ID)
	check(inside(card) and StringName(picker.get("selected")) == Rules.ID, "%s: the focused card is scrolled into view and selected" % tag)
	check(card_text(card).contains(String(NAMES[locale])), "%s: the card shows the translated name" % tag)
	var state := String((card.find_child("State", true, false) as Label).text)
	check(not state.is_empty() and (locale != "en" or state.contains("Grounded")), "%s: locked: names the achievement (%s)" % [tag, state])
	check((picker.get("equip_button") as Button).disabled and not String((picker.get("status_label") as Label).text).is_empty(),
		"%s: locked: Equip off, the reason shown" % tag)
	await capture("selection-locked-%s" % tag)
	await tap_key(KEY_ESCAPE)
	if locale != "en":
		return
	# OWNED: earned through a real run, then equipped with the armed dialog.
	check(await lease_profile(true), "%s: Grounded earned" % tag)
	select = await open_loadout(locale, dimensions)
	picker = await open_slot(select, 0)
	check(await reach_card(picker, Rules.ID), "%s: owned: keyboard reaches the card" % tag)
	card = picker.call("card_button", Rules.ID)
	state = String((card.find_child("State", true, false) as Label).text)
	check(state == "Owned" and not (picker.get("equip_button") as Button).disabled and inside(card),
		"%s: owned: Owned, Equip enabled, in view" % tag)
	check(String(picker.call("detail_text")).contains("Grounded"), "%s: the detail names its achievement origin" % tag)
	await capture("selection-owned-%s" % tag)
	check(await wait_armed(picker), "%s: the dialog arms after its real delay" % tag)
	await click(picker.get("equip_button"))
	await frames(4)
	check(not picker.visible and gp.get_run_passives(&"gunslinger") == [Rules.ID], "%s: Equip puts it into slot 1" % tag)
	await capture("selection-equipped-%s" % tag)


# -------------------------------------------------------------- lifecycle --

func _lifecycle_scenario() -> void:
	set_window(SIZES[1])
	check(await equip_profile(&"gunslinger"), "Gunslinger equipped")
	var arena: Node = await new_arena(0)
	check(arena != null and effect_of(arena) != null, "the lifecycle arena composed the swarm")
	if arena == null or effect_of(arena) == null:
		return
	for rank in range(Rules.MAX_RANK):
		arena.player.upgrades.apply(Rules.CARD_ID)
	cluster(arena, open_direction(arena, 3.5), 3.5)
	var effect := effect_of(arena)
	check(await wait_strike_moment(arena, 0, Rules.WAVE_FIRST, Rules.INTERVAL + 1.0) and drawn_matches(arena),
		"it strikes; the vultures are drawn where they sweep")
	arena.travel.debug_enabled = true
	arena.travel.debug_travel_now(true)
	var travel_frames := 0
	var shown_during := 0
	for index in range(240):
		if int(arena.flow.state) == RunFlow.State.AREA_TRAVEL:
			travel_frames += 1
			shown_during += (arena.passives as Node).owned_visuals().size()
		elif travel_frames > 0 and arena.flow.is_playing():
			break
		await process_frame
	check(travel_frames > 0 and shown_during == 0 and int(effect.call("live_count")) == 0
		and (view_of(arena).call("drawn_birds") as Array).is_empty(), "nothing shows during or after AREA_TRAVEL")
	await capture("after-travel-gunslinger")
	arena.toggle_pause()
	arena.leave_paused_run(true)
	await frames(8)
	var fresh: Node = current_scene
	fresh.director.spawning_enabled = false
	fresh.run_state.immunity_remaining = 1.0e6
	await physics(steps_for(1.0))
	check(fresh != arena and effect_of(fresh) != null and (fresh.passives as Node).owned_visuals().is_empty()
		and int((fresh.passives as Node).call("passive_rank", Rules.ID)) == 0, "Restart: a fresh base form, no idle follower")
	cluster(fresh, open_direction(fresh, 3.5), 3.5)
	await wait_strike_moment(fresh, 0, Rules.WAVE_FIRST, Rules.INTERVAL + 1.0)
	fresh.finish_run(false, &"hit")
	var hits_at_result := int(effect_of(fresh).hits_attempted)
	await frames(6)
	await physics(steps_for(Rules.INTERVAL + 0.5))
	check(bool(effect_of(fresh).closed) and (fresh.passives as Node).owned_visuals().is_empty()
		and int(effect_of(fresh).hits_attempted) == hits_at_result, "RESULT hides every vulture and feather; no further strike")
	await capture("result-gunslinger")
