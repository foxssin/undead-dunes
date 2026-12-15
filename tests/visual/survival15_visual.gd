extends "res://tests/regression/survival15_gameplay.gd"
# Survive 15 Min captures of actual mode-selection, HUD, finale and payout UI.
# Uses production flow and real accepted fixture kills. Not a balance run.
var capture_count := 0
var capture_dir := "res://tests/output/survival15_visual"
func shot(label: String) -> void:
 await frames(3)
 await RenderingServer.frame_post_draw
 DirAccess.make_dir_recursive_absolute(capture_dir)
 var destination := capture_dir.path_join("survival15-" + label + ".png")
 var result := root.get_texture().get_image().save_png(destination)
 check(result == OK, "capture saved: " + label)
 capture_count += 1
 print("CAPTURE ", destination)
func _run_suite() -> void:
 if DisplayServer.get_name() == "headless":
  print("Survival15 visual requires a rendering device")
  quit(2)
  return
 for argument in OS.get_cmdline_user_args():
  if argument.begins_with("--out="):
   capture_dir = argument.substr(6)
 gi = root.get_node("GameInput")
 gl = root.get_node("GameLocale")
 ga = root.get_node("GameAudio")
 gp = root.get_node("GameProgress")
 session = root.get_node("RunSession")
 var stamps := _file_stamps()
 gi.begin_debug_lease()
 gl.begin_debug_lease()
 ga.debug_persistence_leases += 1
 gp.begin_debug_lease()
 begin("visual")
 for locale: String in ["en", "de", "pl"]:
  gl.set_locale_now(locale)
  for size: Vector2i in [Vector2i(1280,720), Vector2i(640,480)]:
   _window(size)
   var tag := "%s-%dx%d" % [locale,size.x,size.y]
   paused = false
   session.selected_mode = 2
   change_scene_to_file(TITLE_SCENE)
   await frames(5)
   await shot("title-" + tag)
   change_scene_to_file(SELECT_SCENE)
   await frames(5)
   await shot("selection-" + tag)
   lease(false)
   var arena: Node = await make_arena(2)
   await shot("hud-" + tag)
   paused = true
   arena.elapsed_time = 899.95
   arena.advance_frame(0.1)
   check(arena.bosses.is_event_active(), "finale warning active")
   await shot("final-warning-" + tag)
   arena.bosses.advance(10.0, arena.elapsed_time)
   await frames(2)
   var boss: Node3D = arena.bosses.get_boss()
   check(is_instance_valid(boss), "real finale spawned")
   if is_instance_valid(boss):
    kill(boss)
    paused = false
    await frames(5)
    check(arena.victory_secured and profile().has_unlock(UNLOCK), "real finale secured and Necropolis earned")
    await shot("secured-" + tag)
    await open_only_chest(arena)
    await shot("chest-reveal-" + tag)
    for tick in range(1200):
     if arena.results_shown > 0:break
     if RevealFixture.is_revealing(arena):RevealFixture.settle(arena)
     elif int(arena.flow.state) == RunFlow.State.UPGRADE and not arena.level_ups.current_offer.is_empty():arena.level_ups.choose(arena.level_ups.current_offer[0])
     elif int(arena.flow.state) == RunFlow.State.MUTATION:arena.mutation.choose(arena.mutation.get_offer_token(), MutationState.DECLINE)
     await process_frame
    check(arena.results_shown == 1 and arena._result_victory, "victory result displayed")
    await shot("victory-" + tag)
   paused = false
 paused = false
 change_scene_to_file(TITLE_SCENE)
 await frames(6)
 gp.end_debug_lease()
 ga.debug_persistence_leases = maxi(0,int(ga.debug_persistence_leases)-1)
 gl.end_debug_lease()
 gi.end_debug_lease()
 ga.stop_all_sfx()
 ga.stop_music(0.0)
 for drain_step in range(5):
  OS.delay_msec(100)
  await process_frame
 check(_file_stamps() == stamps, "persisted settings/profile unchanged")
 check(capture_count == 42, "all42 actual production UI states captured")
 print("SURVIVAL15 VISUAL checks=%d failures=%d captures=%d" % [checks,failures,capture_count])
 quit(0 if failures == 0 and capture_count == 42 else 1)
