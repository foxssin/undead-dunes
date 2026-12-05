extends SceneTree

# ---------------------------------------------------------------------------
# CURE & RESONANCE VISUAL: a deterministic rendered fixture over REAL arenas
# (all four persistence leases, fixed seeds, tree paused, fixed steps):
#   lineup.png       normal Cure ampoule, rescue ampoule (1.35x), a Resonance
#                    Gland and the four Mutation Shard tiers side by side
#   blink_on.png     a Cure in its expiry window, drawn phase
#   blink_off.png    the same Cure one blink phase later (ampoule hidden, the
#                    pixel shadow stays)
#   gland_blink.png  a gland in its own expiry window
#   resonance.png    Resonance active: the tinted player and a ring of shards
#                    6.5 m away flying in at once (7 m radius)
#   hud_en.png / hud_de.png / hud_pl.png   the HUD side panel with the
#                    localized "Resonance Gland: 30s" line and its bar
# Every scene also runs its checks headless; captures are only written with a
# rendering device. Captures go to res://tests/output/cure_resonance_visual/
# unless -- --out=<folder> is given.
#
#   <godot_console.exe> --path . --audio-driver Dummy --script res://tests/visual/cure_resonance_visual.gd
# Prints "CURE RESONANCE VISUAL captures=N checks=N failures=M".
# ---------------------------------------------------------------------------

const Paths := preload("res://tests/support/test_paths.gd")
const ARENA_SCENE := "res://scenes/run/arena.tscn"
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const OUTPUT := "cure_resonance_visual"
const STEP := 0.05

var checks := 0
var failures := 0
var captures := 0
var session: Node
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
	var gi: Node = root.get_node("GameInput")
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
	gl.set_locale_now("en")
	await _world_scenes()
	await _hud_scenes()
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(6)
	gl.set_locale_now("en")
	session.selected_character = saved_character
	session.selected_mode = saved_mode
	gp.end_debug_lease()
	ga.debug_persistence_leases = maxi(0, int(ga.debug_persistence_leases) - 1)
	gl.end_debug_lease()
	gi.end_debug_lease()
	ga.stop_all_sfx()
	ga.stop_music(0.0)
	print("CURE RESONANCE VISUAL captures=%d checks=%d failures=%d" % [captures, checks, failures])
	quit(0 if failures == 0 else 1)


func new_arena(show_hud: bool) -> Node:
	paused = false
	session.selected_character = 0
	session.selected_mode = 0
	var arena: Node = (load(ARENA_SCENE) as PackedScene).instantiate()
	arena.set("travel_fade_seconds", 0.0)
	for property in ["upgrade_seed", "loot_seed", "spawn_seed", "boss_seed", "oasis_seed", "area_seed"]:
		arena.set(property, 4242)
	change_scene_to_node(arena)
	await frames(4)
	arena.director.spawning_enabled = false
	arena.player.set_physics_process(false)
	arena.run_state.immunity_remaining = 9999.0
	arena.run_state.level = 5000
	if not show_hud:
		arena.hud.hide()
	return arena


func capture(file_name: String) -> void:
	await frames(3)
	if DisplayServer.get_name() == "headless":
		return
	await RenderingServer.frame_post_draw
	root.get_texture().get_image().save_png(Paths.output_file(OUTPUT, file_name))
	captures += 1


func gland_at(arena: Node, point: Vector3) -> bool:
	arena.resonance.model.cooldown_remaining = 0.0
	return arena.resonance.on_enemy_killed(point, 1.0, false, false) == ResonanceGlandModel.DROP_SUCCESS


func _world_scenes() -> void:
	var arena: Node = await new_arena(false)
	paused = true
	var start: Vector3 = arena.player.global_position
	# Line-up: ampoules, gland and shard tiers, 1.6 m apart, in front of the player.
	var row := start + Vector3(-5.6, 0.0, -2.6)
	var normal: Node3D = arena.cures.spawn_cure(row, false)
	var rescue: Node3D = arena.cures.spawn_cure(row + Vector3(1.6, 0.0, 0.0), true)
	check(gland_at(arena, row + Vector3(3.4, 0.0, 0.0)), "a gland lies in the line-up")
	var values := [1, 6, 20, 120]
	for index in range(values.size()):
		arena.shards.drop(row + Vector3(5.2 + 1.6 * float(index), 0.0, 0.0), int(values[index]))
	await frames(1)
	check(normal != null and rescue != null and int(arena.resonance.visible_count()) == 1
		and int(arena.shards.visible_count()) == 4, "two ampoules, one gland and four shard tiers are drawn")
	check(normal != null and rescue != null and normal.get_sprite().mesh == CureArt.quad_mesh(CureArt.Variant.NORMAL)
		and rescue.get_sprite().mesh == CureArt.quad_mesh(CureArt.Variant.RESCUE), "both ampoule variants use the cached quads")
	await capture("lineup.png")
	# Expiry blink of a Cure: drawn phase, then hidden phase.
	if normal != null:
		normal.advance(float(normal.lifetime) - 3.0)
		var phase_on := false
		for step in range(12):
			if normal.is_art_visible():
				phase_on = true
				break
			normal.advance(0.02)
		check(phase_on, "the Cure's drawn blink phase")
		await capture("blink_on.png")
		var phase_off := false
		for step in range(12):
			normal.advance(0.02)
			if not normal.is_art_visible():
				phase_off = true
				break
		check(phase_off and normal.get_ground_shadow().visible, "the hidden blink phase keeps the pixel shadow")
		await capture("blink_off.png")
	# The gland's own expiry window (it ages only in PLAYING frames).
	for index in range(int((ResonanceGlandModel.GROUND_LIFETIME - 2.5) / 0.5)):
		arena.resonance.model.advance(0.5)
	var gland_hidden := false
	for step in range(12):
		arena.advance_frame(0.02)
		if not arena.resonance.is_slot_art_visible(0):
			gland_hidden = true
			break
	check(gland_hidden and arena.resonance.ground_count() == 1, "the gland blinks in its last seconds")
	await capture("gland_blink.png")
	paused = false
	# Resonance in action: a ring of shards 6.5 m away flies in at once.
	var active: Node = await new_arena(false)
	paused = true
	var feet: Vector3 = active.player.global_position
	for index in range(8):
		var angle := TAU * float(index) / 8.0
		active.shards.drop(feet + Vector3(cos(angle), 0.0, sin(angle)) * 6.5, 6)
	check(gland_at(active, feet + Vector3(0.3, 0.0, 0.0)), "a gland at the feet")
	active.advance_frame(STEP)
	active.advance_frame(STEP)
	check(active.resonance.is_active() and active.shards.model.moving_count() == 8 and bool(active.player.status_resonance),
		"Resonance active: the whole 6.5 m ring flies in and the player is tinted")
	await capture("resonance.png")
	paused = false


func _hud_scenes() -> void:
	var arena: Node = await new_arena(true)
	paused = true
	var feet: Vector3 = arena.player.global_position
	check(gland_at(arena, feet + Vector3(0.3, 0.0, 0.0)), "a gland at the feet")
	arena.advance_frame(STEP)
	var expected := {"en": "Resonance Gland: 30s", "de": "Resonanzdrüse: 30s", "pl": "Gruczoł rezonansu: 30s"}
	for locale: String in ["en", "de", "pl"]:
		gl.set_locale_now(locale)
		arena.refresh_hud()
		check(arena.hud.get_resonance_text() == String(expected[locale]), "%s HUD line: %s" % [locale, arena.hud.get_resonance_text()])
		await capture("hud_%s.png" % locale)
	gl.set_locale_now("en")
	paused = false
