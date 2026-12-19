extends SceneTree

# Screenshot captures of the optional Thirsting Saint summon card (1280x720
# and 640x480), its reflections and its pools. Not a pass/fail suite: a human
# reviews the images. Versioned test tool, never exported.
#
# Run with a rendering device (not --headless), from the project root:
#   <godot_console.exe> --path . --audio-driver Dummy \
#       --script res://tests/visual/saint_visual.gd [-- --out=<folder>]
# Default output: tests/output/saint/ (git-ignored).

const TestPaths := preload("res://tests/support/test_paths.gd")
const ARENA_SCENE := "res://scenes/run/arena.tscn"
const Fixture := preload("res://tests/support/saint_fixture.gd")

func _initialize():
	call_deferred("run")

func settle():
	for index in range(5):
		await process_frame
	await RenderingServer.frame_post_draw

func capture(file_name: String):
	await settle()
	root.get_texture().get_image().save_png(TestPaths.output_file("saint", file_name))

func run():
	# Hold the progression lease before the arena exists (the fixture run is
	# tainted as well, so nothing could count anyway).
	var progress: Node = root.get_node("GameProgress")
	progress.begin_debug_lease()
	var arena = load(ARENA_SCENE).instantiate()
	arena.debug_fixture = true
	arena.travel_fade_seconds = 0.0
	change_scene_to_node(arena)
	await settle()
	arena.director.spawning_enabled = false
	arena.combat.clear_transient_actors(null)
	arena.run_state.immunity_remaining = 1.0e6
	arena.debug_hooks.execute(&"insight", 3)
	# Insight quest: the mirror appears only after the real quest's shrine.
	arena.debug_hooks.execute(&"insight_quest", &"thirsting_saint")
	await settle()
	arena.discovery.debug_visit(&"thirsting_saint")
	await capture("thirsting-saint-summon-1280.png")
	DisplayServer.window_set_size(Vector2i(640, 480))
	root.size = Vector2i(640, 480)
	await capture("thirsting-saint-summon-640.png")
	DisplayServer.window_set_size(Vector2i(1280, 720))
	root.size = Vector2i(1280, 720)
	arena.discovery.choose(arena.discovery.model.token, &"accept")
	await settle()
	arena.bosses.advance(5.0, arena.elapsed_time)
	await settle()
	var actor = arena.bosses.get_boss()
	# A pending quest reward may open during the emergence animation.
	for tick in 300:
		if not is_instance_valid(actor) or actor.state == Fixture.S_APPROACH:
			break
		if not arena.level_ups.current_offer.is_empty():
			arena.level_ups.choose(arena.level_ups.current_offer[0])
		await physics_frame
	var ready: bool = is_instance_valid(actor) and actor.state == Fixture.S_APPROACH and not paused
	if ready:
		actor.set_physics_process(false)
		actor.global_position = arena.player.global_position + Vector3(4, 0, -2)
		var pattern = actor.boss.patterns[1]
		actor._start_windup(pattern, arena.player.global_position - actor.global_position)
		actor._sync_sheet()
		await capture("thirsting-saint-reflections.png")
		actor.state_time = pattern.reflection_seconds
		actor._update_windup_visual(0.5)
		actor._sync_sheet()
		await capture("thirsting-saint-pools.png")
		ready = not paused and arena.level_ups.current_offer.is_empty()
	paused = false
	root.remove_child(arena)
	arena.queue_free()
	progress.end_debug_lease()
	root.get_node("GameAudio").stop_all_sfx()
	root.get_node("GameAudio").stop_music(0.0)
	await settle()
	if ready:
		print("VISUAL CAPTURES COMPLETE")
	else:
		printerr("FAIL: summon did not reach active play")
	quit(0 if ready else 1)
