extends "res://tests/regression/gravebound_pursuer_load.gd"
# Survive 15 Min load adapter: the existing real-weapon fights and constant240 stress,
# in Survival15 rather than Endless. Boundaries are advanced by the fixture;
# this is NOT a normal fifteen-minute player run or a balance guarantee.
func make_arena(character: int) -> Node:
 gp.end_debug_lease()
 gp.begin_debug_lease()
 paused = false
 _release_moves()
 Input.action_release(&"shoot")
 session.selected_character = character
 session.selected_mode = 2
 session.selected_map_id = &"desert_dunes"
 session.set_ultimate(character, &"")
 var arena: Node = (load(ARENA_SCENE) as PackedScene).instantiate()
 arena.set("travel_fade_seconds", 0.0)
 for property in ["upgrade_seed", "loot_seed", "spawn_seed", "boss_seed", "oasis_seed", "area_seed", "mutation_seed"]:
  arena.set(property, 5151)
 change_scene_to_node(arena)
 await frames(6)
 arena.director.spawning_enabled = false
 arena.run_state.immunity_remaining = 1.0e6
 arena.combat.clear_transient_actors(null)
 await physics(2)
 check(arena.mode_policy.mode == 2 and arena.survival_duration == 900.0, "load/fight is the real Survival15 mode")
 check(arena.bosses.schedule.plan_mode and arena.mode_policy.director_pacing_scale == 1.0, "authored plan and real director clock")
 return arena

func spawn_event(arena: Node, hunter: bool) -> Node3D:
 if hunter:
  return await super.spawn_event(arena,true)
 # The old Endless helper places time at599.95 and sets a scalar stage.
 # In an authored plan that could still start the missed300-second entry.
 # Enter the real600-second boundary so update_plan supersedes entry0 and
 # starts the real stage2 event, without forging any kill or changing HP.
 arena.elapsed_time = 600.0
 for step in range(600):
  if arena.bosses.get_boss() != null:break
  await physics_frame
 var boss: Node3D = arena.bosses.get_boss()
 check(boss != null and arena.bosses.schedule.active_midboss_stage() == 2,"real planned stage2 baseline")
 return boss
