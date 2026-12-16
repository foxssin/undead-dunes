extends SceneTree

# ---------------------------------------------------------------------------
# VICTORY MUSIC: the victory results theme (&"victory_results") in real,
# composed arenas. Headless, all four persistence leases; the real input,
# locale, audio and progress files are compared by SHA-256 before and after.
# Autoloads are fetched from /root at runtime; no production class is named
# statically. Mirrored enum values are verified against the runtime scripts
# first ("constants").
#
#   constants       Arena/RunFlow/RunState/MutationState runtime constants,
#                   GameAudio API, Music bus and player routing
#   ready           the background prefetch caches the cue (bounded wait)
#   timed_victory   a genuine Timed run: 5:00 alone starts nothing, the
#                   finale kill SECURES (area music, no results music), the
#                   finale chest opens and its choices resolve (none), then
#                   the automatic RESULT starts the cue EXACTLY ONCE on the
#                   Music bus over the paused tree, without the separate
#                   victory stinger or any delayed start; playback advances
#                   while paused; repeated result callbacks, language
#                   switches and resizes neither restart nor layer it; live
#                   Music/SFX/Master volume and mute; Restart from the result
#                   screen hands over to the new run and nothing resurrects
#   rapid           result -> Title -> new run in quick succession; a result
#                   accepted in the same frame as a scene replacement
#   pending_render  private GameAudio instances (the cue NOT yet cached): a
#                   newer cue makes a pending victory start stale; the
#                   owner's teardown token releases a pending request; the
#                   stale completion stays cached and silent; an old token
#                   never stops newer music; nothing leaks
#   negatives       an Endless scheduled boss kill and an optional Thirsting
#                   Saint kill (debug fixture) are no victory and start no
#                   results music
#   defeat          the defeat stinger, the 1.35 s / 1.6 s game-over hand-over
#                   and its cue are unchanged; a defeat in the finale fight
#                   (before the kill) starts no victory music
#   teardown        no GameAudio node leaked, nothing ducked, the victory cue
#                   is not wanted after Title, leases restored
# Every section must reach its minimum number of checks (fail visible).
#
# Run (from the project root, after a fresh import):
#   <godot_console.exe> --headless --path . --audio-driver Dummy \
#       --script res://tests/regression/victory_music.gd
# Prints "SECTION <name> checks=N" lines and
# "VICTORY MUSIC checks=N failures=M"; exits 1 on failure.
# ---------------------------------------------------------------------------

const ARENA_SCENE := "res://scenes/run/arena.tscn"
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const DEBUG_ARENA_SCENE := "res://scenes/debug/debug_arena.tscn"
const AUDIO_MANAGER_SCRIPT := "res://scripts/audio/audio_manager.gd"
const SOUND_BANK_SCRIPT := "res://scripts/audio/sound_bank.gd"
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
const MODE_ENDLESS := 0
const MODE_SURVIVAL := 1
# Mirrors of RunFlow.State values, verified in _test_constants().
const FLOW_PLAYING := 0
const FLOW_UPGRADE := 2
const FLOW_RESULT := 3
const FLOW_MUTATION := 7
const FLOW_SECURED := 10
const FLOW_REVEAL := 11
const RevealFixture := preload("res://tests/support/reward_reveal_fixture.gd")
const VICTORY_CUE := &"victory_results"
const DEFEAT_CUE := &"game_over"
const TITLE_CUE := &"title"
const INTRO_FRAMES := 158400
const TOTAL_FRAMES := 792000
const OLDER_CUES := [&"title", &"desert_combat", &"boss_battle", &"game_over", &"cistern_depths", &"thirsting_saint"]
const READY_WALL_MSEC := 240000
# Section -> minimum checks (see the header).
const SECTION_MINIMUMS := {
	"constants": 10, "ready": 2, "timed_victory": 30, "rapid": 7, "pending_render": 13,
	"negatives": 7, "defeat": 7, "teardown": 5,
}

var checks := 0
var failures := 0
var section := ""
var section_checks: Dictionary = {}
var gi: Node
var gl: Node
var ga: Node
var gp: Node
var session: Node
var hit_fatal: StringName = &""
var mutation_decline: StringName = &""
var original_accumulated_input := true


func check(value: bool, label: String) -> void:
	checks += 1
	section_checks[section] = int(section_checks.get(section, 0)) + 1
	if not value:
		failures += 1
		print("FAIL [", section, "]: ", label)


func begin(section_name: String) -> void:
	section = section_name
	section_checks[section] = int(section_checks.get(section, 0))
	print("SECTION ", section_name)


func frames(count: int = 3) -> void:
	for _index in range(count):
		await process_frame


func wall(seconds: float) -> void:
	# Real time that also passes while the tree is paused (result screens).
	await create_timer(seconds, true, false, true).timeout


func _initialize() -> void:
	run.call_deferred()


func run() -> void:
	original_accumulated_input = Input.use_accumulated_input
	Input.use_accumulated_input = false
	gi = root.get_node("GameInput")
	gl = root.get_node("GameLocale")
	ga = root.get_node("GameAudio")
	gp = root.get_node("GameProgress")
	session = root.get_node("RunSession")
	var stamps := _file_stamps()
	var saved_character: int = session.selected_character
	var saved_mode: int = session.selected_mode
	var saved_music: float = ga.music_volume
	var saved_sfx: float = ga.sfx_volume
	var leases_before: int = ga.debug_persistence_leases
	gi.begin_debug_lease()
	gl.begin_debug_lease()
	ga.debug_persistence_leases += 1
	gp.begin_debug_lease()
	gi.reset_settings()
	gl.set_locale_now("en")
	var audio_children: int = ga.get_child_count()
	await _test_constants()
	await _test_ready()
	await _test_timed_victory()
	await _test_rapid_navigation()
	await _test_pending_render()
	await _test_negatives()
	await _test_defeat()
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(6)
	begin("teardown")
	check(ga.get_child_count() == audio_children, "no GameAudio player or voice leaked (%d children)" % ga.get_child_count())
	check(current_cue() == TITLE_CUE and not bool(ga.is_music_playing(VICTORY_CUE)), "after Title only the title cue is wanted")
	check(not bool(ga.is_music_ducked()), "no duck is left behind")
	check(is_equal_approx(float(ga.music_volume), saved_music) and is_equal_approx(float(ga.sfx_volume), saved_sfx),
		"the live Music/SFX levels are restored")
	gi.reset_settings()
	gl.set_locale_now("en")
	session.selected_character = saved_character
	session.selected_mode = saved_mode
	gp.end_debug_lease()
	ga.debug_persistence_leases = maxi(0, int(ga.debug_persistence_leases) - 1)
	gl.end_debug_lease()
	gi.end_debug_lease()
	check(int(ga.debug_persistence_leases) == leases_before, "the audio persistence lease is released")
	for section_name: String in SECTION_MINIMUMS.keys():
		var count := int(section_checks.get(section_name, 0))
		print("SECTION ", section_name, " checks=", count)
		if count < int(SECTION_MINIMUMS[section_name]):
			failures += 1
			print("FAIL: SECTION INCOMPLETE ", section_name, " (", count, " < ", SECTION_MINIMUMS[section_name], ")")
	section = "persistence"
	var after := _file_stamps()
	for path: String in PERSISTED:
		check(String(after[path]) == String(stamps[path]), "real user file unchanged byte-for-byte: %s" % path)
	ga.stop_all_sfx()
	ga.stop_music(0.0)
	Input.use_accumulated_input = original_accumulated_input
	await wall(0.3)
	print("VICTORY MUSIC checks=%d failures=%d" % [checks, failures])
	quit(0 if failures == 0 else 1)


# ------------------------------------------------------------------ helpers --

func _file_stamps() -> Dictionary:
	var result := {}
	for path: String in PERSISTED:
		if not FileAccess.file_exists(path):
			result[path] = "absent"
			continue
		var context := HashingContext.new()
		context.start(HashingContext.HASH_SHA256)
		context.update(FileAccess.get_file_as_bytes(path))
		result[path] = context.finish().hex_encode()
	return result


func current_cue() -> StringName:
	return StringName(ga.get_current_music_cue())


func cue_starts(cue: StringName, audio: Node = null) -> int:
	var source: Node = ga if audio == null else audio
	var starts: Dictionary = source.get("music_cue_starts")
	return int(starts.get(cue, 0))


func victory_starts() -> int:
	return cue_starts(VICTORY_CUE)


func sfx_count(id: StringName) -> int:
	var counts: Dictionary = ga.sfx_counts
	return int(counts.get(id, 0))


func music_player() -> AudioStreamPlayer:
	return ga.get_node("MusicPlayer") as AudioStreamPlayer


func new_arena(character: int = 0, mode: int = MODE_SURVIVAL) -> Node:
	paused = false
	session.selected_character = character
	session.selected_mode = mode
	var arena: Node = (load(ARENA_SCENE) as PackedScene).instantiate()
	arena.set("travel_fade_seconds", 0.0)
	for property in ["upgrade_seed", "loot_seed", "spawn_seed", "boss_seed", "oasis_seed", "area_seed"]:
		arena.set(property, 4242)
	change_scene_to_node(arena)
	await frames(4)
	arena.director.spawning_enabled = false
	root.gui_release_focus()
	return arena


func to_title() -> void:
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(6)


func steps(arena: Node, seconds: float, step: float = 0.1) -> void:
	for _index in range(roundi(seconds / step)):
		if int(arena.flow_state) != FLOW_PLAYING:
			return
		arena.advance_frame(step)


func secured_steps(arena: Node, seconds: float, step: float = 0.05) -> void:
	for _index in range(roundi(seconds / step)):
		if int(arena.flow_state) != FLOW_SECURED:
			return
		arena.advance_secured(step)


func emerge(enemy: Node) -> void:
	enemy.set_physics_process(false)
	for _attempt in range(16):
		if bool(enemy.call("can_take_damage")):
			return
		enemy.call("_physics_process", 0.5)


func kill(enemy: Node) -> void:
	if not is_instance_valid(enemy) or bool(enemy.get("is_dead")):
		return
	emerge(enemy)
	enemy.call("take_hit", float(enemy.get("health")) + 1.0)


func finale_boss(arena: Node) -> Node3D:
	# The REAL finale path: the timer reaches 5:00, the BossSchedule warning
	# runs, the BossDirector spawns the boss through the SpawnDirector.
	arena.elapsed_time = 299.9
	arena.advance_frame(0.1)
	steps(arena, 3.5, 0.1)
	var boss: Node3D = arena.bosses.get_boss()
	if boss != null:
		emerge(boss)
	return boss


func resolve_modals(arena: Node) -> void:
	for _attempt in range(80):
		var state := int(arena.flow_state)
		if state == FLOW_PLAYING or state == FLOW_SECURED or state == FLOW_RESULT:
			return
		await frames(2)
		state = int(arena.flow_state)
		if state == FLOW_REVEAL:
			# REWARD PRESENTATION (flow change only): continue the chest's
			# reveal through its real Continue; choices follow as before.
			RevealFixture.settle(arena)
			state = int(arena.flow_state)
		if state == FLOW_UPGRADE and not (arena.level_ups.current_offer as Array).is_empty():
			arena.level_ups.choose(arena.level_ups.current_offer[0])
		elif state == FLOW_MUTATION:
			arena.mutation.choose(arena.mutation.get_offer_token(), mutation_decline)
	await frames(1)


func settle_secured(arena: Node) -> void:
	# Step SECURED frames (bounded) until the boss shard XP is paid and every
	# choice it queued is resolved (same helper as timed_survival_events.gd).
	for _attempt in range(400):
		var state := int(arena.flow_state)
		if state == FLOW_RESULT:
			return
		if state == FLOW_SECURED:
			if bool(arena.shards.is_settled()) and int(arena.run_state.pending_level_ups) == 0 \
					and not bool(arena.mutation.has_pending_choice()):
				return
			arena.advance_secured(0.05)
		else:
			await resolve_modals(arena)
			paused = true


func secure_finale(arena: Node) -> Node3D:
	paused = true
	var boss := finale_boss(arena)
	if boss == null:
		return null
	kill(boss)
	await resolve_modals(arena)
	paused = true
	await settle_secured(arena)
	await frames(2)
	paused = true
	return boss


func place_finale_chest(arena: Node) -> Variant:
	secured_steps(arena, 0.6, 0.05)
	return arena.reward_chests.get_chest_point(arena.finale_chest_id)


func key_event(physical: int, pressed: bool) -> void:
	var event := InputEventKey.new()
	event.physical_keycode = physical as Key
	event.keycode = physical as Key
	event.pressed = pressed
	Input.parse_input_event(event)


func hold_finish(arena: Node) -> void:
	# The real finish/skip hold (dash binding, Space by default).
	key_event(KEY_SPACE, true)
	await frames(1)
	paused = true
	secured_steps(arena, 1.2, 0.05)
	key_event(KEY_SPACE, false)
	paused = false
	await frames(4)


func wait_ready(audio: Node, cue: StringName) -> bool:
	var started := Time.get_ticks_msec()
	while not bool(audio.is_music_ready(cue)) and Time.get_ticks_msec() - started < READY_WALL_MSEC:
		await frames(5)
	return bool(audio.is_music_ready(cue))


func private_audio(script: GDScript, node_name: String) -> Node:
	# A second, test-owned GameAudio instance whose victory cue is NOT cached
	# yet. Test-only bound: every cue is marked "failed" before _ready, so its
	# background prefetch renders nothing on its own; explicit play_music()
	# requests still render (GameAudio._start_music_render ignores that mark).
	var instance: Node = script.new()
	instance.name = node_name
	var skip: Dictionary = {}
	for cue: StringName in OLDER_CUES:
		skip[cue] = true
	skip[VICTORY_CUE] = true
	skip[&"necropolis"] = true
	skip[&"gravekeeper"] = true
	instance.set("_music_failed", skip)
	root.add_child(instance)
	# Its _ready() re-applied the SAVED bus levels; restore the live ones.
	ga.set_music_volume(float(ga.music_volume))
	ga.set_sfx_volume(float(ga.sfx_volume))
	return instance


# --------------------------------------------------------------- constants --

func _test_constants() -> void:
	begin("constants")
	var arena: Node = await new_arena(0, MODE_SURVIVAL)
	var arena_constants: Dictionary = (arena.get_script() as Script).get_script_constant_map()
	check(arena_constants.get("VICTORY_MUSIC_CUE") == VICTORY_CUE, "Arena.VICTORY_MUSIC_CUE is the victory results cue")
	check(arena_constants.get("DEFEAT_MUSIC_CUE") == DEFEAT_CUE
		and is_equal_approx(float(arena_constants.get("DEFEAT_MUSIC_DELAY", 0.0)), 1.35)
		and is_equal_approx(float(arena_constants.get("DEFEAT_MUSIC_FADE_IN", 0.0)), 1.6),
		"the defeat hand-over constants are unchanged (game_over, 1.35 s, 1.6 s)")
	var flow_constants: Dictionary = (arena.flow.get_script() as Script).get_script_constant_map()
	var states: Dictionary = flow_constants.get("State", {})
	check(int(states.get("PLAYING", -1)) == FLOW_PLAYING and int(states.get("UPGRADE", -1)) == FLOW_UPGRADE
		and int(states.get("RESULT", -1)) == FLOW_RESULT and int(states.get("MUTATION", -1)) == FLOW_MUTATION
		and int(states.get("SECURED", -1)) == FLOW_SECURED, "mirrored RunFlow states match the runtime enum")
	hit_fatal = StringName((arena.run_state.get_script() as Script).get_script_constant_map().get("HIT_FATAL", &""))
	mutation_decline = StringName((arena.run_state.mutations.get_script() as Script).get_script_constant_map().get("DECLINE", &""))
	check(hit_fatal != &"" and mutation_decline != &"", "RunState.HIT_FATAL and MutationState.DECLINE read at runtime")
	check(int(arena.victory_music_requests) == 0 and int(arena.results_shown) == 0, "a fresh run has requested no victory music")
	check(ga.has_method("get_music_generation") and ga.has_method("stop_music_if_current"), "GameAudio exposes the ownership token API")
	var bank_constants: Dictionary = (load(SOUND_BANK_SCRIPT) as Script).get_script_constant_map()
	var cues: Array = bank_constants.get("MUSIC_CUES", [])
	# Only the later Necropolis cues may follow the victory cue.
	check(cues.size() == OLDER_CUES.size() + 3 and cues[OLDER_CUES.size()] == VICTORY_CUE
		and cues.slice(OLDER_CUES.size() + 1) == [&"necropolis", &"gravekeeper"],
		"the cue follows the older cues in MUSIC_CUES, only the Necropolis cues after it")
	var music_index := AudioServer.get_bus_index(&"Music")
	check(music_index >= 0 and String(AudioServer.get_bus_send(music_index)) == "Master", "the Music bus exists and sends to Master")
	check(music_player() != null and music_player().bus == &"Music", "the single music player is on the Music bus")
	check(current_cue() == StringName(arena.areas.get_music_cue()), "the run starts with its area music")
	await to_title()


func _test_ready() -> void:
	begin("ready")
	var started := Time.get_ticks_msec()
	var cached_now: bool = await wait_ready(ga, VICTORY_CUE)
	var render_msec: Dictionary = ga.music_render_msec
	print("info: the victory cue was cached %d ms into this wait (render %d ms on a worker)"
		% [Time.get_ticks_msec() - started, int(render_msec.get(VICTORY_CUE, -1))])
	check(cached_now, "the background prefetch caches the victory cue (bounded wait)")
	var stream: AudioStreamWAV = ga.get_music_stream(VICTORY_CUE)
	check(stream != null and stream.loop_mode == AudioStreamWAV.LOOP_FORWARD and stream.loop_begin == INTRO_FRAMES
		and stream.loop_end == TOTAL_FRAMES, "the cached stream plays the intro once, then loops")


# ----------------------------------------------------------- timed victory --

func _test_timed_victory() -> void:
	begin("timed_victory")
	var arena: Node = await new_arena(0, MODE_SURVIVAL)
	arena.player.set_physics_process(false)
	var victory_before := victory_starts()
	var stinger_before := sfx_count(&"victory")
	var defeat_before := sfx_count(&"defeat")
	var scheduled_before: int = ga.scheduled_music_requests
	var area_cue := StringName(arena.areas.get_music_cue())
	paused = true
	# 5:00 alone: the finale starts, never the result or its music.
	var boss := finale_boss(arena)
	check(int(arena.flow_state) == FLOW_PLAYING and int(arena.results_shown) == 0 and victory_starts() == victory_before
		and current_cue() != VICTORY_CUE, "5:00 alone starts the finale, no results music")
	if boss == null:
		check(false, "the real finale boss emerged")
		await to_title()
		return
	check(current_cue() == &"boss_battle", "the finale fight plays the boss loop")
	kill(boss)
	check(bool(arena.victory_secured) and int(arena.results_shown) == 0, "the genuine finale kill SECURES the victory (no result yet)")
	check(victory_starts() == victory_before and current_cue() == area_cue,
		"SECURED hands back to the area music, never the results music")
	await resolve_modals(arena)
	paused = true
	await settle_secured(arena)
	await frames(2)
	paused = true
	check(int(arena.flow_state) == FLOW_SECURED and int(arena.victory_music_requests) == 0 and victory_starts() == victory_before,
		"shard collection and its level choices in SECURED start no results music")
	var point: Variant = place_finale_chest(arena)
	check(point is Vector3, "the finale chest is placed during SECURED")
	if point is Vector3:
		arena.player.global_position = (point as Vector3) + Vector3(0.0, 0.0, 1.0)
		secured_steps(arena, 0.2)
		root.gui_release_focus()
		check(bool(arena.reward_chests.try_open()), "the finale chest opens through the real path")
		await frames(3)
		await resolve_modals(arena)
		paused = true
		check(int(arena.results_shown) == 0 and victory_starts() == victory_before and current_cue() != VICTORY_CUE,
			"the chest and its choices start no results music")
		secured_steps(arena, 2.0, 0.05)
		paused = false
		await frames(4)
	else:
		await hold_finish(arena)
	check(int(arena.flow_state) == FLOW_RESULT and int(arena.results_shown) == 1 and bool(arena.get("_result_victory")),
		"the genuine victory reaches RESULT once")
	check(victory_starts() == victory_before + 1, "the victory intro started EXACTLY once")
	check(current_cue() == VICTORY_CUE and bool(ga.is_music_playing(VICTORY_CUE)), "the results theme plays")
	check(int(arena.victory_music_requests) == 1 and int(arena.get("_victory_music_generation")) == int(ga.get_music_generation()),
		"the arena owns the current music generation")
	check(sfx_count(&"victory") == stinger_before, "no separate victory stinger: the motif is heard once, in the intro")
	check(sfx_count(&"defeat") == defeat_before, "no defeat stinger at a victory")
	check(int(ga.scheduled_music_requests) == scheduled_before, "no delayed start was scheduled for the victory")
	check(paused and not bool(ga.is_music_ducked()), "the results screen pauses the tree; the music is not ducked")
	var player := music_player()
	check(player.bus == &"Music" and player.stream == ga.get_music_stream(VICTORY_CUE),
		"the cached intro+loop stream plays on the Music bus (never the SFX bus)")
	var position_before := player.get_playback_position()
	await wall(0.5)
	check(paused and player.playing and player.get_playback_position() > position_before + 0.2,
		"playback advances while the tree is paused (%.3f -> %.3f s; needs the Dummy driver to mix)"
		% [position_before, player.get_playback_position()])
	# Repeated and stale result callbacks.
	var generation := int(ga.get_music_generation())
	arena.call("_show_result", true)
	arena.call_deferred("_show_result", true)
	arena.call("_start_victory_music")
	await frames(3)
	check(victory_starts() == victory_before + 1 and int(arena.victory_music_requests) == 1
		and int(ga.get_music_generation()) == generation and bool(ga.is_music_playing(VICTORY_CUE)),
		"repeated result callbacks neither restart nor layer the cue")
	# Language switches re-render the result text only.
	gl.set_locale_now("de")
	await frames(2)
	gl.set_locale_now("pl")
	await frames(2)
	gl.set_locale_now("en")
	await frames(2)
	check(victory_starts() == victory_before + 1 and int(ga.get_music_generation()) == generation,
		"language switches on the result screen keep the same playback")
	var size_before: Vector2i = root.size
	root.size = Vector2i(640, 480)
	await frames(2)
	root.size = size_before
	await frames(2)
	check(victory_starts() == victory_before + 1 and int(ga.get_music_generation()) == generation,
		"a resize/redraw keeps the same playback")
	# Live Music/SFX/Master volume and mute on the paused results screen.
	var music_index := AudioServer.get_bus_index(&"Music")
	var saved_music: float = ga.music_volume
	var saved_sfx: float = ga.sfx_volume
	ga.music_volume = 0.0
	check(AudioServer.is_bus_mute(music_index) and player.playing and current_cue() == VICTORY_CUE,
		"Music 0 mutes the Music bus live; the cue keeps playing silently (no restart)")
	ga.music_volume = 0.3
	check(not AudioServer.is_bus_mute(music_index)
		and is_equal_approx(AudioServer.get_bus_volume_db(music_index), linear_to_db(0.3)),
		"a Music level applies live to the results music")
	ga.sfx_volume = 0.0
	check(not AudioServer.is_bus_mute(music_index) and player.playing, "the SFX level never touches the results music")
	var master_muted := AudioServer.is_bus_mute(0)
	AudioServer.set_bus_mute(0, true)
	check(player.playing and victory_starts() == victory_before + 1, "a Master mute silences without stopping or restarting")
	AudioServer.set_bus_mute(0, master_muted)
	ga.music_volume = saved_music
	ga.sfx_volume = saved_sfx
	check(victory_starts() == victory_before + 1 and int(ga.get_music_generation()) == generation,
		"no volume change restarted the cue")
	# Restart from the result screen (the real button handler).
	var old_arena: Node = arena
	arena.game_over.call("_restart")
	await frames(8)
	var fresh: Node = current_scene
	check(fresh != old_arena and fresh.has_method("advance_frame") and int(fresh.flow_state) == FLOW_PLAYING,
		"Restart starts a fresh run")
	check(current_cue() == StringName(fresh.areas.get_music_cue()) and not bool(ga.is_music_playing(VICTORY_CUE)),
		"the new run owns the music; the victory cue is gone")
	check(not is_instance_valid(old_arena), "the old arena was freed")
	await wall(1.0)
	check(victory_starts() == victory_before + 1 and current_cue() != VICTORY_CUE and int(fresh.victory_music_requests) == 0,
		"nothing resurrects the victory cue in the new run")
	await to_title()


# -------------------------------------------------------- rapid navigation --

func _test_rapid_navigation() -> void:
	begin("rapid")
	# Result -> Title -> a new run, as fast as the scenes allow.
	var arena: Node = await new_arena(1, MODE_SURVIVAL)
	arena.player.set_physics_process(false)
	await secure_finale(arena)
	place_finale_chest(arena)
	var before := victory_starts()
	await hold_finish(arena)
	check(int(arena.flow_state) == FLOW_RESULT and victory_starts() == before + 1,
		"the finish hold ends in the victory result with one intro")
	arena.game_over.call("_back_to_title")
	await frames(6)
	check(current_cue() == TITLE_CUE and not bool(ga.is_music_playing(VICTORY_CUE)), "Title takes the music at once")
	var next: Node = await new_arena(2, MODE_SURVIVAL)
	check(current_cue() == StringName(next.areas.get_music_cue()), "the next run starts its own area music")
	await wall(1.0)
	check(victory_starts() == before + 1 and current_cue() != VICTORY_CUE, "no stale victory start reaches the next run")
	await to_title()
	# A victory accepted in the SAME frame as a scene replacement: whichever
	# runs first (the deferred presentation or the teardown), the title wins.
	arena = await new_arena(0, MODE_SURVIVAL)
	arena.player.set_physics_process(false)
	await secure_finale(arena)
	paused = false
	arena.finish_run(true)
	change_scene_to_file(TITLE_SCENE)
	await frames(8)
	var settled := victory_starts()
	check(current_cue() == TITLE_CUE and not bool(ga.is_music_playing(VICTORY_CUE)),
		"a same-frame result + Title ends on the title music")
	check(settled - (before + 1) <= 1, "at most the one accepted presentation ever started the intro")
	await wall(1.0)
	check(victory_starts() == settled and current_cue() == TITLE_CUE, "nothing starts the victory cue afterwards")
	await to_title()


# ---------------------------------------------------------- pending render --

func _test_pending_render() -> void:
	begin("pending_render")
	var script: GDScript = load(AUDIO_MANAGER_SCRIPT)
	var children_before := root.get_child_count()
	# A: a pending victory start made stale by a newer cue.
	var a := private_audio(script, "VictoryPendingA")
	a.play_music(VICTORY_CUE)
	check(not bool(a.is_music_ready(VICTORY_CUE)) and StringName(a.get_current_music_cue()) == VICTORY_CUE
		and not bool(a.is_music_playing()), "A: the victory cue is wanted but still rendering (nothing plays)")
	a.play_music(DEFEAT_CUE)
	check(StringName(a.get_current_music_cue()) == DEFEAT_CUE, "A: another cue replaces the pending start")
	var a_ready: bool = await wait_ready(a, VICTORY_CUE)
	await frames(3)
	check(a_ready and cue_starts(VICTORY_CUE, a) == 0, "A: the stale victory render completed cached and SILENT")
	check(StringName(a.get_current_music_cue()) == DEFEAT_CUE, "A: the newer cue still owns the player")
	# B: the owner's teardown token releases a pending request (Arena._exit_tree).
	var b := private_audio(script, "VictoryPendingB")
	b.play_music(VICTORY_CUE)
	var token := int(b.get_music_generation())
	check(bool(b.stop_music_if_current(token, 0.0)) and StringName(b.get_current_music_cue()) == &"",
		"B: the owner's token releases its pending request")
	check(not bool(b.stop_music_if_current(token, 0.0)), "B: a stale token releases nothing")
	var b_ready: bool = await wait_ready(b, VICTORY_CUE)
	await frames(3)
	check(b_ready and cue_starts(VICTORY_CUE, b) == 0 and not bool(b.is_music_playing()),
		"B: the completion after the release stays cached and silent")
	# B: cached now. A newer request makes the old owner's token stale.
	b.play_music(VICTORY_CUE)
	var owned := int(b.get_music_generation())
	check(cue_starts(VICTORY_CUE, b) == 1 and bool(b.is_music_playing(VICTORY_CUE)), "B: a cached cue starts at once, once")
	b.play_music(TITLE_CUE)
	check(not bool(b.stop_music_if_current(owned, 0.0)) and StringName(b.get_current_music_cue()) == TITLE_CUE,
		"B: an old token never stops newer music")
	var b_stream: AudioStreamWAV = b.get_music_stream(VICTORY_CUE)
	check(b_stream != null and b_stream.loop_begin == INTRO_FRAMES and b_stream.loop_end == TOTAL_FRAMES,
		"B: the production stream built after a pending render has the intro/loop points")
	check(int(b.get_child_count()) == int(ga.get_child_count()), "a GameAudio instance owns one music player + the voice pool only")
	root.remove_child(a)
	a.queue_free()
	root.remove_child(b)
	b.queue_free()
	await frames(3)
	check(not is_instance_valid(a) and not is_instance_valid(b) and root.get_child_count() == children_before,
		"the private instances are freed (their render tasks joined in _exit_tree)")
	check(bool(ga.is_music_ready(VICTORY_CUE)) and current_cue() == TITLE_CUE, "the real GameAudio is untouched")


# -------------------------------------------------------------- negatives --

func _test_negatives() -> void:
	begin("negatives")
	var before := victory_starts()
	# An ordinary scheduled Endless boss: a genuine kill, no victory.
	var arena: Node = await new_arena(0, MODE_ENDLESS)
	arena.player.set_physics_process(false)
	arena.run_state.immunity_remaining = 9999.0
	paused = true
	arena.bosses.debug_force_event(arena.elapsed_time)
	arena.advance_frame(0.1)
	check(bool(arena.bosses.is_event_active()), "Endless: the scheduled boss event starts")
	arena.bosses.advance(10.0, arena.elapsed_time)
	var boss: Node3D = arena.bosses.get_boss()
	check(boss != null, "Endless: the scheduled boss emerged")
	if boss != null:
		kill(boss)
	await frames(2)
	paused = true
	for _index in range(40):
		if int(arena.flow_state) == FLOW_PLAYING:
			arena.advance_frame(0.05)
		elif int(arena.flow_state) != FLOW_RESULT:
			await resolve_modals(arena)
			paused = true
	check(int(arena.boss_kills) == 1, "Endless: the scheduled boss died a genuine death")
	check(int(arena.flow_state) != FLOW_RESULT and int(arena.results_shown) == 0 and int(arena.victory_music_requests) == 0
		and victory_starts() == before and current_cue() != VICTORY_CUE,
		"an ordinary boss kill is no victory and starts no results music")
	await to_title()
	# The optional Thirsting Saint through the real debug-fixture summon.
	paused = false
	change_scene_to_file(DEBUG_ARENA_SCENE)
	await frames(8)
	var fixture: Node = current_scene
	var debug_arena: Node = fixture.get("arena")
	debug_arena.debug_hooks.execute(&"no_damage", true)
	debug_arena.debug_hooks.execute(&"insight", 3)
	debug_arena.debug_hooks.execute(&"saint_summon")
	await frames(3)
	check(bool(debug_arena.bosses.is_optional_event_active()), "the optional Saint summon begins")
	debug_arena.bosses.advance(5.0, debug_arena.elapsed_time)
	await frames(3)
	var saint: Node3D = debug_arena.bosses.get_boss()
	if saint != null:
		saint.set_physics_process(false)
		saint.call("_physics_process", 3.0)
		saint.call("take_hit", float(saint.get("health")) + 1.0)
	await frames(3)
	check(saint != null and int(debug_arena.optional_boss.rewards_granted) == 1, "a genuine optional boss victory")
	check(int(debug_arena.flow_state) != FLOW_RESULT and int(debug_arena.victory_music_requests) == 0
		and victory_starts() == before and current_cue() != VICTORY_CUE,
		"the optional boss victory is no run victory and starts no results music")
	await to_title()


# ----------------------------------------------------------------- defeat --

func _test_defeat() -> void:
	begin("defeat")
	var victory_before := victory_starts()
	var arena: Node = await new_arena(0, MODE_ENDLESS)
	var stinger_before := sfx_count(&"victory")
	var defeat_before := sfx_count(&"defeat")
	var scheduled_before: int = ga.scheduled_music_requests
	var started_before: int = ga.scheduled_music_started
	var game_over_before := cue_starts(DEFEAT_CUE)
	arena.call("_on_hit_accepted", hit_fatal, null)
	paused = false
	await frames(4)
	check(int(arena.flow_state) == FLOW_RESULT and not bool(arena.get("_result_victory")) and int(arena.results_shown) == 1,
		"an Endless fatal hit defeats")
	check(sfx_count(&"defeat") == defeat_before + 1 and sfx_count(&"victory") == stinger_before,
		"the defeat stinger plays once; the victory stinger never")
	check(int(ga.scheduled_music_requests) == scheduled_before + 1 and current_cue() == &"" and int(arena.victory_music_requests) == 0,
		"the area loop fades out and ONE delayed game-over hand-over is scheduled")
	await wall(1.75)
	check(current_cue() == DEFEAT_CUE and cue_starts(DEFEAT_CUE) == game_over_before + 1
		and int(ga.scheduled_music_started) == started_before + 1, "after 1.35 s the game-over loop starts (unchanged)")
	check(victory_starts() == victory_before, "a defeat never starts the victory cue")
	await to_title()
	# A defeat during the finale fight (before the kill) stays a defeat.
	var early: Node = await new_arena(2, MODE_SURVIVAL)
	early.player.set_physics_process(false)
	paused = true
	var finale := finale_boss(early)
	early.call("_on_hit_accepted", hit_fatal, null)
	if finale != null:
		kill(finale)
	paused = false
	await frames(4)
	check(int(early.flow_state) == FLOW_RESULT and not bool(early.get("_result_victory")) and not bool(early.victory_secured),
		"a fatal hit in the finale fight defeats; the later boss death secures nothing")
	check(victory_starts() == victory_before and int(early.victory_music_requests) == 0 and current_cue() != VICTORY_CUE,
		"that defeat starts no victory music")
	await to_title()
