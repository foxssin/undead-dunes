extends Node

# ---------------------------------------------------------------------------
# GameAudio (autoload, see project.godot): the single owner of all playback.
#
# WHY AN AUTOLOAD
# Scenes are replaced on every transition (title -> selection -> arena ->
# title). An autoload stays in the SceneTree, so there is exactly ONE music
# player for the whole game: returning to the title can never stack a
# second copy of the theme, and the theme continues seamlessly between the
# title and the character selection.
#
# PAUSE BEHAVIOR
# process_mode is ALWAYS, so music, UI blips, the upgrade jingle and result
# stingers keep working while the arena pauses the tree. Gameplay scripts
# simply never REQUEST gameplay sounds while paused (their own processing
# stops), and delayed cues such as the shotgun pump are counted down by the
# Player node itself, so they freeze with the game and die with the scene.
#
# BUSES AND LEVELS
# Two buses are created at startup when missing: "Music" and "SFX", both
# sending to Master. A hard limiter on SFX catches rare peaks when many
# sounds coincide. Default levels (linear 0..1, applied as bus volume):
#   music_volume = 0.45 (about -7 dB), sfx_volume = 0.8 (about -2 dB)
# Title-screen Options edits these bus levels live and saves them in the
# user's Godot data folder. Defaults apply only when no valid save exists.
#
# CACHING
# Every SFX is rendered once in _ready() and cached as an AudioStreamWAV.
# The music loops (16 s title, 57.6 s arena theme, 38.4 s boss theme,
# 21.3 s game-over loop) are rendered on WorkerThreadPool threads so the
# first frame is not delayed. (Area travel appends the 34.1 s
# "Cistern Depths" loop, about 1.5 MB, LAST in the prefetch order, so the
# order of the four older cues below is unchanged; the area cue is requested
# through the same play_music() path on every area swap, and the boss
# director's cached map cue follows the current area, so a boss-death
# restore can never restart the music of an area the player has left.)
# Startup prefetch renders them
# ONE AT A TIME in SoundBank.MUSIC_CUES order (title, arena, boss, game
# over), so at most one background render competes with the game and the
# title is never queued behind a longer cue; a scene that asks for a cue
# that is not even queued yet starts it immediately. play_music() calls made
# before a cue is ready are remembered and start automatically when the
# render finishes. Cached music costs about 5.8 MB (16-bit mono PCM: 0.7 MB
# title + 2.5 MB arena + 1.7 MB boss + 0.94 MB game over) and is never
# re-rendered. (The appended cistern, Saint and victory cues add about
# 1.5 + 1.3 + 1.58 MB; each is rendered and cached once, like the others.)
#
# BOSS MUSIC
# The BossDirector calls play_music(&"boss_battle") when a boss emerges and
# play_music(map cue) on the next PLAYING frame after it dies. Both go
# through the same single player and generation tokens as every other
# request, so a result screen (stop_music + stinger), Restart or Back to
# Title always wins, the upgrade/pause duck applies unchanged, and the saved
# Music/SFX bus volumes apply to the boss loop like to any other cue.
# The optional Insight boss uses the SAME path with its own
# appended cue (&"thirsting_saint", "Mirage Litany", 29.3 s, ~1.3 MB, LAST in
# SoundBank.MUSIC_CUES so no older cue's prefetch position moves). It is
# requested by the same BossDirector at the optional boss's spawn and the
# area cue is restored after its death; there is no second audio owner.
# The Necropolis world loop (&"necropolis", 64.0 s, ~2.8 MB) and its regular
# boss loop (&"gravekeeper", 39.2 s, ~1.7 MB) are appended after the victory
# theme and use this same path; the BossDirector picks the world boss cue.
#
# VICTORY RESULTS MUSIC
# The victory theme (&"victory_results", "Dawn Over the Dunes", appended after
# the older cues of SoundBank.MUSIC_CUES, ~1.58 MB) is one stream: a 7.18 s intro played
# once, then a 28.73 s loop (Synth.make_stream with loop_begin = intro end).
# The Arena requests it ONCE per run with play_music() at its accepted
# victory RESULT, remembers get_music_generation() as its token, and on
# teardown releases it with stop_music_if_current(token): a newer request
# (Restart, Title, any other cue) owns the music and is never touched. It
# uses no delayed start: if the render is not finished yet, the ordinary
# MUSIC OWNERSHIP rule below starts it when ready only while it is still the
# wanted cue. It plays on the Music bus (Music/Master volume and mute).
#
# DELAYED HANDOVER (game-over loop after the defeat stinger)
# play_music_after(cue, delay, fade_in) remembers the music generation at
# the moment of the request and starts the cue only if no other play/stop
# happened in between. Restart (arena play_music), Back to Title (title
# play_music) or a pause-menu transition (stop_music) therefore cancel it
# automatically, without any timer bookkeeping in the scenes. The render is
# kicked off immediately so the cue is usually cached by the time it fires.
#
# MUSIC OWNERSHIP (one player, no stale playback)
# _current_cue is the cue the game currently WANTS. A render that finishes
# for any other cue (the player went back to the title, or a result screen
# called stop_music) is cached but never started. Every play/stop also
# bumps _music_generation, and a fade-out only stops the player if no newer
# request happened meanwhile, so an old fade can never silence new music.
#
# MUSIC GAIN = fade + duck (both in dB, added onto the player volume)
#   fade  short fade-in on every start (no click when a loop begins on a
#         non-zero sample) and the fade-out of stop_music()
#   duck  a temporary dip while the upgrade modal (or the oasis gift
#         modal) pauses the run, so the jingle and menu blips
#         stand out; the music keeps running. Going from the gift modal
#         straight into an upgrade modal keeps the duck (idempotent call)
# The two are tweened separately, so a fade never cancels a duck or the
# other way round. A new cue (scene change) always starts un-ducked.
#
# POLYPHONY
# A fixed pool of VOICE_COUNT AudioStreamPlayers on the SFX bus plays all
# effects. Per-group limits, minimum intervals and priorities come from
# sound_bank.gd, so a wave of 80 zombies cannot produce 80 groans.
# Decorative Character Skill cues (steal_pool = false in sound_bank.gd) only
# take a free voice and never steal one; weapon, UI and warning requests keep
# their normal priority stealing and may take those decorative voices.
# ---------------------------------------------------------------------------

const SoundBank := preload("res://scripts/audio/sound_bank.gd")
const Synth := preload("res://scripts/audio/retro_synth.gd")

const MUSIC_BUS := &"Music"
const SFX_BUS := &"SFX"
const VOICE_COUNT := 16
const DEFAULT_MUSIC_VOLUME := 0.45
const DEFAULT_SFX_VOLUME := 0.8
const AUDIO_SETTINGS_PATH := "user://audio_settings.cfg"
# Volume the music fades toward before stopping (effectively silent).
const FADE_FLOOR_DB := -40.0
# Fade-in applied to every music start; too short to hear as a fade.
const MUSIC_FADE_IN_SECONDS := 0.05
# Upgrade-modal duck: depth and ramp times (down fast, back up gently).
const MUSIC_DUCK_DB := -8.0
const MUSIC_DUCK_IN_SECONDS := 0.15
const MUSIC_DUCK_OUT_SECONDS := 0.4

# SHUTDOWN MIX FENCE (see _fence_released_playbacks()). Only used when the
# autoload leaves the tree after it really released an owned playback.
# AudioServer mixes in steps of its internal buffer (hard-coded to 512 frames
# in Godot 4.8 audio_server.cpp). A driver callback starts a new step only when
# the frames of the previous step are used up, so callbacks that started after
# the stop and together cover MORE than one step's frames must contain a mix
# step that started after the stop.
const SHUTDOWN_MIX_STEP_FRAMES := 512
# Watchdog for the whole fence. Normally the fence ends after one or two
# driver periods (about 10-25 ms); the watchdog only matters when the audio
# thread stalls or stops mixing.
const SHUTDOWN_FENCE_WATCHDOG_USEC := 200000
# A last mix older than this at fence start means no live audio thread mixes
# (never started, inactive output, or a manually driven driver): skip the wait.
const SHUTDOWN_FENCE_STALE_USEC := 250000
# Sleep slice bounds. Each slice follows AudioServer.get_time_to_next_mix() and
# never exceeds the maximum, so the watchdog is checked regularly.
const SHUTDOWN_FENCE_MIN_SLICE_USEC := 250
const SHUTDOWN_FENCE_MAX_SLICE_USEC := 20000

# Navigation actions that may voice a focus change (see _input()).
const NAVIGATION_ACTIONS := [&"ui_up", &"ui_down", &"ui_left", &"ui_right", &"ui_focus_next", &"ui_focus_prev"]

# Linear 0..1 levels. Setters apply them to the buses immediately.
var music_volume: float = DEFAULT_MUSIC_VOLUME: set = set_music_volume
var sfx_volume: float = DEFAULT_SFX_VOLUME: set = set_sfx_volume

# Counters for debugging and the validation scripts. "throttled" means the
# group's min_interval rejected a request, "voice_limited" means the group
# was full and does not steal, "stolen" means an older voice was restarted,
# "dropped" means every voice was busy with higher-priority sounds (or, for a
# steal_pool = false sound, simply busy); "pool_refused" counts that second
# case separately (a decorative layer that declined to evict any voice).
var stats := {"played": 0, "throttled": 0, "voice_limited": 0, "stolen": 0, "dropped": 0, "unknown": 0,
	"pool_refused": 0}
# Started voices per sound ID (StringName -> int), cleared by reset_stats().
# Lets validation assert "exactly one saber_swing for this swing" even when
# hit/death sounds of the struck enemies start in the same frame.
var sfx_counts: Dictionary = {}
# Music diagnostics for the validation scripts: how many times a music
# stream actually started, the worker render time per cue, and the
# Time.get_ticks_msec() at which each cue became playable.
var music_start_count: int = 0
# Actual stream starts per cue (StringName -> int), e.g. "the victory intro
# started exactly once". Diagnostics only; never reset by the game.
var music_cue_starts: Dictionary = {}
var music_render_msec: Dictionary = {}  # StringName -> int
var music_ready_msec: Dictionary = {}   # StringName -> int

var _sfx_streams: Dictionary = {}      # StringName -> AudioStreamWAV
var _music_streams: Dictionary = {}    # StringName -> AudioStreamWAV (looping)
var _music_tasks: Dictionary = {}      # StringName -> WorkerThreadPool task ID
var _music_results: Dictionary = {}    # StringName -> {"pcm", "msec"}, filled by workers
var _music_failed: Dictionary = {}     # StringName -> true; prefetch skips these
var _results_mutex := Mutex.new()
var _music_player: AudioStreamPlayer
var _music_tween: Tween                # fade-in / fade-out (owns _fade_db)
var _duck_tween: Tween                 # upgrade duck (owns _duck_db)
var _current_cue: StringName = &""
var _music_generation: int = 0
var _fade_db: float = 0.0
var _duck_db: float = 0.0
var _music_ducked := false
# Fade-in to use when the wanted cue starts (immediately or after a render).
var _pending_fade_in: float = MUSIC_FADE_IN_SECONDS
# Diagnostics: delayed requests made / started / cancelled by a newer one.
var scheduled_music_requests: int = 0
var scheduled_music_started: int = 0
var scheduled_music_cancelled: int = 0

# Parallel arrays describing the voice pool.
var _voices: Array[AudioStreamPlayer] = []
var _voice_sound: Array[StringName] = []
var _voice_started_msec: Array[int] = []
var _last_group_start_msec: Dictionary = {}  # group -> Time.get_ticks_msec()
var _warned_ids: Dictionary = {}
# Frame number of the most recent keyboard/gamepad navigation event.
var _navigation_frame: int = -1
# Conservative shutdown ownership bit: set when an owned player really
# started a playback (at play()) or still hands one over on tree exit (see
# _note_released_playback()). Normal stops never clear it; it is consumed
# only by _fence_released_playbacks(), which runs exclusively at tree exit.
var _released_playback_pending := false


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_ensure_bus(MUSIC_BUS, false)
	_ensure_bus(SFX_BUS, true)
	_load_audio_settings()
	set_music_volume(music_volume)
	set_sfx_volume(sfx_volume)

	# CHILD-OWNED EARLY STOP (see _release_owned_audio_player()). Each owned
	# player stops ITSELF from its own tree_exiting signal. The connection is
	# made BEFORE add_child() so it already covers the very first exit and
	# every later re-entry/exit; it is an ordinary persistent connection (not
	# CONNECT_ONE_SHOT) because the player may enter and leave the tree again.
	_music_player = AudioStreamPlayer.new()
	_music_player.name = "MusicPlayer"
	_music_player.bus = MUSIC_BUS
	_music_player.tree_exiting.connect(_release_owned_audio_player.bind(_music_player))
	add_child(_music_player)

	for index in range(VOICE_COUNT):
		var voice := AudioStreamPlayer.new()
		voice.name = "SfxVoice%d" % index
		voice.bus = SFX_BUS
		voice.tree_exiting.connect(_release_owned_audio_player.bind(voice))
		add_child(voice)
		_voices.append(voice)
		_voice_sound.append(&"")
		_voice_started_msec.append(0)

	# Render every effect once. Most last under a second; result stingers
	# are slightly longer. This is a small one-time cost before the title.
	for id in SoundBank.SFX.keys():
		var pcm := Synth.to_pcm16(SoundBank.render_sfx(id))
		_sfx_streams[id] = Synth.make_stream(pcm, false)
	# File-backed effects (SoundBank.FILE_SFX): the imported sample is cached
	# under its id and then follows exactly the same pool rules.
	for id: StringName in SoundBank.FILE_SFX.keys():
		var path := String(SoundBank.FILE_SFX[id].get("path", ""))
		var stream: AudioStreamWAV = null
		if ResourceLoader.exists(path):
			stream = ResourceLoader.load(path) as AudioStreamWAV
		if stream != null:
			_sfx_streams[id] = stream
		else:
			_warn_once(id, "GameAudio: file sound effect %s could not load %s." % [id, path])

	# Start the music renders in the background, one cue at a time (title
	# first); _process() queues the next cue when one finishes.
	_prefetch_next_music()


func _release_owned_audio_player(owned_player: AudioStreamPlayer) -> void:
	# CHILD EXIT ORDERING (Godot 4.8 Node::_propagate_exit_tree). When this
	# autoload leaves the tree, the engine FIRST exits every child completely
	# and only then this node. For each child the order is: the child's own
	# children, its _exit_tree(), its tree_exiting signal (this handler), and
	# finally its native NOTIFICATION_EXIT_TREE. For an AudioStreamPlayer that
	# notification unconditionally pauses (set_stream_paused(true)) every
	# playback still in its playback list. GameAudio._exit_tree() below runs
	# only AFTER all of that, so it is too late to be the first stopper of its
	# own players: the native pause could still meet a live playback and, in
	# a timing-dependent way, leave an AudioStreamWAV / AudioStreamPlaybackWAV
	# reachable at engine exit.
	#
	# Stopping here, from the child's own signal, empties the playback list
	# before the native pause runs, so that pause has nothing to touch.
	# Dropping the stream releases the cached AudioStreamWAV reference too.
	# The handler only fires on tree exit (quit, or a test removing a private
	# instance); live playback, fades, ducking and pause behaviour are not
	# affected. Idempotent: stop() on a stopped player and clearing an empty
	# stream are no-ops, and the parent teardown below repeats both safely.
	#
	# stop() only MARKS the playback for deletion (AudioServer state
	# FADE_OUT_TO_DELETION); the audio thread removes it in a later mix step.
	# Remember that a playback was really handed over, so the parent teardown
	# can confirm that such a mix step ran (_fence_released_playbacks()). The
	# bit is usually already set since the player's last play(); this call
	# only adds it again for a playback still held at exit.
	if not is_instance_valid(owned_player):
		return
	_note_released_playback(owned_player)
	owned_player.stop()
	owned_player.stream = null


func _note_released_playback(owned_player: AudioStreamPlayer) -> void:
	# Sets the conservative shutdown ownership bit when the player really owns
	# a playback right now: it is playing or still holds a playback object (for
	# example a paused one). A failed play() (no stream, not inside the tree)
	# or a stopped / never used player sets nothing.
	#
	# Called at the two real start sites (_start_music_stream(), play_sfx())
	# right after play(), and again on exit. The bit is set from the first
	# real start on and is NEVER cleared by a normal stop, voice steal or
	# natural end: such a stop empties the player's own playback list at once,
	# while the AudioServer deletion of that playback is still asynchronous.
	# Without the early bit an instance whose players were already stopped
	# before the exit (e.g. stop_all_sfx() / stop_music(0.0) right before a
	# test frees it) would skip the fence. Only _fence_released_playbacks()
	# consumes the bit, and that runs exclusively at tree exit; live stops
	# never wait. Instances that never started anything stay false.
	if owned_player.playing or owned_player.has_stream_playback():
		_released_playback_pending = true


func _exit_tree() -> void:
	# SHUTDOWN TEARDOWN. The autoload leaves the tree only when the game quits
	# (or when a test frees a private instance). Release every playback
	# reference here so no AudioStreamWAV / AudioStreamPlaybackWAV is still
	# owned by a player when the engine checks for leaked objects at exit.
	#
	# This is the PARENT teardown. By the time it runs, every child player has
	# already exited the tree and has stopped itself through
	# _release_owned_audio_player() (child-owned early stop). This function
	# still owns everything the children cannot: request generations, tweens,
	# the stream caches, worker joins and the result buffers. Step 3 repeats
	# the player stop as a harmless safety net.
	#
	# 1) Forget the wanted cue and invalidate every outstanding request: a
	#    play_music_after() timer still pending in the SceneTree, a fade-out
	#    callback or a render that completes meanwhile all compare against
	#    _music_generation / _current_cue and therefore can no longer start
	#    (or restart) music during teardown.
	_current_cue = &""
	_music_generation += 1
	# 2) Stop the fade and duck tweens so no tween keeps a bound callback
	#    (and through it this node's player) alive.
	_kill_music_tween()
	_kill_duck_tween()
	# 3) Stop the music player and every SFX voice and drop their stream
	#    references; stopping marks the active stream playbacks for deletion
	#    by the audio thread (see step 6).
	if is_instance_valid(_music_player):
		_note_released_playback(_music_player)
		_music_player.stop()
		_music_player.stream = null
	for voice in _voices:
		if is_instance_valid(voice):
			_note_released_playback(voice)
			voice.stop()
			voice.stream = null
	# 4) Drop the cached streams. They are only rebuilt by _ready() (SFX) or a
	#    new render (music), so this matters solely for shutdown.
	_music_streams.clear()
	_sfx_streams.clear()
	# 5) Never leave a worker running past the autoload; waiting also releases
	#    the task IDs cleanly. Quitting within the first few seconds therefore
	#    waits for the remaining part of the arena-loop render (renders cannot
	#    be interrupted half-way; the validation report lists the measured time).
	for task_id in _music_tasks.values():
		WorkerThreadPool.wait_for_task_completion(task_id)
	_music_tasks.clear()
	# All workers are joined, so their raw PCM results can be dropped without
	# racing a writer; no stream is ever built from them after teardown.
	_results_mutex.lock()
	_music_results.clear()
	_results_mutex.unlock()
	set_process(false)
	# 6) Only if an owned player really started a playback since the last
	#    fence (stopped before this exit or handed over now): confirm that
	#    the audio thread completed a mix step that started after the stops,
	#    so the marked playbacks have left the AudioServer playback list before
	#    the engine shuts the driver down. Runs last so the worker joins above
	#    can already overlap with audio callbacks. Bounded; see the function.
	_fence_released_playbacks()


func _fence_released_playbacks() -> void:
	# WHY (Godot 4.8 AudioServer). stop() / stop_playback_stream() only sets
	# the playback state to FADE_OUT_TO_DELETION. The audio thread removes the
	# list node (and with it the AudioStreamPlayback reference) in its next
	# _mix_step(); the main thread frees removed nodes later. On quit the
	# engine stops the driver in AudioServer::finish() before that may have
	# happened, and a node still in the list keeps its AudioStreamWAV /
	# AudioStreamPlaybackWAV alive past the exit check. AudioServer.lock()
	# alone is only a fence: it waits for a running callback but cannot make a
	# pending deletion happen. So this function first OBSERVES real mixer
	# progress after the stops, then fences it with lock()/unlock().
	#
	# HOW progress is observed (no float-jitter heuristic). The driver records
	# the start time of every callback inside its driver lock, and
	# get_time_since_last_mix() reads it under the same lock, so a newer value
	# can only be seen after that callback has fully finished. Each sample
	# brackets the newest callback start between two Time.get_ticks_usec()
	# readings (same clock as the engine); a callback counts as NEW only when
	# its earliest possible start lies after the latest possible start of the
	# previously known one. With an unchanged callback this is impossible, so
	# there are no false positives; at worst progress is detected one poll
	# later. Each new callback contributes a lower bound of its frame count.
	# Once the new callbacks cover more than SHUTDOWN_MIX_STEP_FRAMES frames,
	# a mix step that started after the stops has run.
	#
	# GUARDS. Only called from _exit_tree() and only once per set of playbacks
	# started or handed over since the last fence (never on pause, travel,
	# music changes, live stops or running frames).
	# No await (the engine would not wait for it), no wait while holding the
	# AudioServer lock, every sleep bounded by SHUTDOWN_FENCE_MAX_SLICE_USEC
	# and the whole fence by SHUTDOWN_FENCE_WATCHDOG_USEC. Without a live
	# audio thread or with invalid timing values the fence is skipped. A skip
	# or timeout is reported with print_verbose and otherwise changes nothing:
	# no mute, no gain change, no suppressed engine diagnostics.
	if not _released_playback_pending:
		return
	_released_playback_pending = false
	var mix_rate := AudioServer.get_mix_rate()
	if not is_finite(mix_rate) or mix_rate <= 0.0:
		print_verbose("GameAudio: shutdown mix fence skipped (no valid mix rate).")
		return
	var fence_started := Time.get_ticks_usec()
	var baseline := _sample_mix_clock(mix_rate)
	if not bool(baseline["valid"]) or int(baseline["since_usec"]) > SHUTDOWN_FENCE_STALE_USEC:
		print_verbose("GameAudio: shutdown mix fence skipped (no live audio mixing).")
		return
	var known_start_max := int(baseline["start_max"])
	var covered_frames := 0
	var time_to_next := float(baseline["to_next"])
	while covered_frames <= SHUTDOWN_MIX_STEP_FRAMES:
		var elapsed := Time.get_ticks_usec() - fence_started
		if elapsed >= SHUTDOWN_FENCE_WATCHDOG_USEC:
			print_verbose("GameAudio: shutdown mix fence watchdog expired after %d us (%d frames confirmed)." % [elapsed, covered_frames])
			return
		# Sleep until the driver's next expected callback (plus a minimal slice
		# so an overdue callback is polled without spinning), never beyond the
		# maximum slice or the watchdog.
		var slice := SHUTDOWN_FENCE_MIN_SLICE_USEC
		if time_to_next > 0.0:
			slice += int(minf(time_to_next * 1000000.0, float(SHUTDOWN_FENCE_MAX_SLICE_USEC)))
		slice = mini(mini(slice, SHUTDOWN_FENCE_MAX_SLICE_USEC), SHUTDOWN_FENCE_WATCHDOG_USEC - elapsed)
		OS.delay_usec(maxi(slice, 1))
		var sample := _sample_mix_clock(mix_rate)
		if not bool(sample["valid"]):
			time_to_next = 0.0
			continue
		time_to_next = float(sample["to_next"])
		if int(sample["start_min"]) > known_start_max:
			covered_frames += int(sample["frames"])
			known_start_max = int(sample["start_max"])
	# A mix step after the stops is confirmed. Take and release the driver
	# lock once (nothing is waited for while holding it) as an explicit fence:
	# no callback is half-way through when the teardown continues.
	AudioServer.lock()
	AudioServer.unlock()


func _sample_mix_clock(mix_rate: float) -> Dictionary:
	# One reading of the driver's mix clock for _fence_released_playbacks().
	#   start_min / start_max  bracket of the newest callback start (usec, on
	#                          the Time.get_ticks_usec() clock): start = t - since
	#                          with the read time t between `before` and `after`.
	#   frames                 lower bound of that callback's frame count, or 0
	#                          when it cannot be bounded safely.
	#   to_next                driver estimate of the time to the next callback.
	var before := Time.get_ticks_usec()
	var since := AudioServer.get_time_since_last_mix()
	var after := Time.get_ticks_usec()
	var to_next := AudioServer.get_time_to_next_mix()
	var since_check := AudioServer.get_time_since_last_mix()
	var after_check := Time.get_ticks_usec()
	if not is_finite(since) or not is_finite(to_next) or not is_finite(since_check) or since < 0.0:
		return {"valid": false}
	# The engine divides whole microseconds by 1e6, so rounding recovers them.
	var since_usec := roundi(since * 1000000.0)
	var frames := 0
	# get_time_to_next_mix() = period - (t_next - start) and since = t - start
	# with t <= t_next, so (since + to_next) * mix_rate never exceeds the
	# callback's real frame count, PROVIDED no newer callback started between
	# the reads. A newer callback would make since_check smaller than the
	# whole read window; only a larger since_check proves the same callback.
	if roundi(since_check * 1000000.0) > after_check - before:
		frames = maxi(0, floori((since + to_next) * mix_rate))
	return {
		"valid": true,
		"since_usec": since_usec,
		"start_min": before - since_usec,
		"start_max": after - since_usec,
		"frames": frames,
		"to_next": to_next,
	}


func _process(_delta: float) -> void:
	# Poll background renders. Processing is disabled once none are pending.
	for cue in _music_tasks.keys():
		var task_id: int = _music_tasks[cue]
		if not WorkerThreadPool.is_task_completed(task_id):
			continue
		WorkerThreadPool.wait_for_task_completion(task_id)
		_music_tasks.erase(cue)
		_results_mutex.lock()
		var result: Dictionary = _music_results.get(cue, {})
		_music_results.erase(cue)
		_results_mutex.unlock()
		var pcm: PackedByteArray = result.get("pcm", PackedByteArray())
		if pcm.is_empty():
			_music_failed[cue] = true
			push_warning("GameAudio: music cue %s rendered no samples." % cue)
			continue
		# A cue with an intro (the victory theme) loops from its loop begin;
		# every other cue loops from sample 0 exactly as before.
		_music_streams[cue] = Synth.make_stream(pcm, true, SoundBank.get_music_loop_begin(cue))
		music_render_msec[cue] = int(result.get("msec", 0))
		music_ready_msec[cue] = Time.get_ticks_msec()
		# Start it now only if a scene asked for THIS cue while it was
		# rendering and still wants it. A late result for a cue the game has
		# moved away from stays cached and silent (see MUSIC OWNERSHIP).
		if _current_cue == cue and not _music_player.playing:
			_start_music_stream(_music_streams[cue], _pending_fade_in)
	_prefetch_next_music()
	if _music_tasks.is_empty():
		set_process(false)


func _input(event: InputEvent) -> void:
	# _input() runs before Control GUI handling, so when a navigation key
	# moves focus, this frame number is already recorded when the newly
	# focused button emits focus_entered. Programmatic grab_focus() calls
	# (opening a menu, restoring a selection) have no such event and stay
	# silent. Echo (held key) events count, so holding an arrow still ticks.
	# The event is only observed, never consumed.
	if not event.is_pressed():
		return
	for action in NAVIGATION_ACTIONS:
		if event.is_action_pressed(action, true):
			_navigation_frame = Engine.get_process_frames()
			return


# ---------------------------------------------------------------- volumes --

func _load_audio_settings() -> void:
	# ConfigFile is stored outside the repository and exported game files.
	# Missing/malformed files fall back to defaults; inspect Variant types
	# before conversion so an edited config cannot break game startup.
	var config := ConfigFile.new()
	if config.load(AUDIO_SETTINGS_PATH) != OK:
		return
	var music: Variant = config.get_value("audio", "music", DEFAULT_MUSIC_VOLUME)
	var sfx: Variant = config.get_value("audio", "sfx", DEFAULT_SFX_VOLUME)
	if (music is float or music is int) and is_finite(float(music)):
		music_volume = clampf(float(music), 0.0, 1.0)
	if (sfx is float or sfx is int) and is_finite(float(sfx)):
		sfx_volume = clampf(float(sfx), 0.0, 1.0)


# Nest-safe developer-session leases block persistence without changing the
# live bus values. Each fixture releases its own lease on every exit path.
var debug_persistence_leases: int = 0


func save_audio_settings() -> void:
	if debug_persistence_leases > 0:
		return
	# Saving once when Options closes avoids disk writes for each slider tick.
	# A write failure never discards the live values or locks the menu.
	var config := ConfigFile.new()
	config.set_value("audio", "music", music_volume)
	config.set_value("audio", "sfx", sfx_volume)
	var error := config.save(AUDIO_SETTINGS_PATH)
	if error != OK:
		push_warning("Could not save audio settings. Error: %s" % error)


func set_music_volume(value: float) -> void:
	music_volume = clampf(value, 0.0, 1.0)
	_apply_bus_volume(MUSIC_BUS, music_volume)


func set_sfx_volume(value: float) -> void:
	sfx_volume = clampf(value, 0.0, 1.0)
	_apply_bus_volume(SFX_BUS, sfx_volume)


func _apply_bus_volume(bus_name: StringName, linear: float) -> void:
	var index := AudioServer.get_bus_index(bus_name)
	if index < 0:
		return
	# linear_to_db(0) is -inf, so mute explicitly at zero instead.
	AudioServer.set_bus_mute(index, linear <= 0.0)
	AudioServer.set_bus_volume_db(index, linear_to_db(maxf(linear, 0.0001)))


func _ensure_bus(bus_name: StringName, add_limiter: bool) -> void:
	# Respect a bus layout that already defines the bus (for example a
	# future default_bus_layout.tres made in the editor's Audio panel).
	if AudioServer.get_bus_index(bus_name) >= 0:
		return
	AudioServer.add_bus()
	var index := AudioServer.bus_count - 1
	AudioServer.set_bus_name(index, bus_name)
	AudioServer.set_bus_send(index, &"Master")
	if add_limiter:
		# Ceiling just below full scale: overlapping effects are squeezed
		# instead of clipping harshly at the output.
		var limiter := AudioEffectHardLimiter.new()
		limiter.ceiling_db = -1.0
		AudioServer.add_bus_effect(index, limiter)


# ------------------------------------------------------------------ music --

func play_music(cue: StringName, fade_in_seconds: float = MUSIC_FADE_IN_SECONDS) -> void:
	# Idempotent: requesting the cue that is already playing (or rendering)
	# does nothing, which is what keeps the title theme continuous between
	# the title and selection screens without duplicates or restarts.
	# fade_in_seconds defaults to the near-instant anti-click fade; the
	# game-over handover passes a long, audible fade instead.
	if cue == &"":
		stop_music()
		return
	if not SoundBank.has_music(cue):
		_warn_once(cue, "GameAudio: unknown music cue %s." % cue)
		return
	# (stop_music() clears _current_cue, so a cue that is fading out does
	# not count as "already playing" and is restarted from its beginning.)
	if cue == _current_cue and (_music_player.playing or _music_tasks.has(cue)):
		return
	_current_cue = cue
	_music_generation += 1
	_pending_fade_in = maxf(MUSIC_FADE_IN_SECONDS, fade_in_seconds)
	_kill_music_tween()
	# A new cue means a new scene: never carry an upgrade duck into it.
	_reset_music_duck()
	_music_player.stop()
	_set_music_fade_db(0.0)
	if _music_streams.has(cue):
		_start_music_stream(_music_streams[cue], _pending_fade_in)
	elif not _music_tasks.has(cue):
		_start_music_render(cue)
	# Otherwise the render is in flight; _process() starts the cue later.


func play_music_after(cue: StringName, delay_seconds: float, fade_in_seconds: float = MUSIC_FADE_IN_SECONDS) -> void:
	# Schedule `cue` to replace whatever the music is doing after a delay
	# (see DELAYED HANDOVER in the header). The callback carries the current
	# generation; any play_music()/stop_music() before it fires makes the
	# request stale, and a stale request does nothing. The timer processes
	# while the tree is paused (result screens pause gameplay).
	if not SoundBank.has_music(cue):
		_warn_once(cue, "GameAudio: unknown music cue %s." % cue)
		return
	scheduled_music_requests += 1
	# Start rendering now (no-op if cached or in flight), so a slow cue is
	# usually ready when the delay ends. It is never started by the render
	# itself unless the request below is still current.
	_start_music_render(cue)
	var generation := _music_generation
	if not is_inside_tree() or delay_seconds <= 0.0:
		_on_scheduled_music(cue, generation, fade_in_seconds)
		return
	get_tree().create_timer(delay_seconds, true).timeout.connect(
		_on_scheduled_music.bind(cue, generation, fade_in_seconds))


func _on_scheduled_music(cue: StringName, generation: int, fade_in_seconds: float) -> void:
	# Ignore a handover that a newer play/stop request has superseded, e.g.
	# the player pressed Restart while the defeat stinger was still ringing.
	if generation != _music_generation:
		scheduled_music_cancelled += 1
		return
	scheduled_music_started += 1
	play_music(cue, fade_in_seconds)


func stop_music(fade_seconds: float = 0.4) -> void:
	_current_cue = &""
	_music_generation += 1
	_kill_music_tween()
	if not _music_player.playing:
		_set_music_fade_db(0.0)
		return
	if fade_seconds <= 0.0:
		_music_player.stop()
		_set_music_fade_db(0.0)
		return
	# The tween belongs to this Always-processing node, so it also runs
	# while the arena is paused (e.g. a result screen fading map music).
	# It starts from the current fade level, so calling stop_music() again
	# during a fade (or a fade-in) continues smoothly instead of jumping.
	# The callback carries this request's generation: if play_music() or
	# another stop_music() happens first, the old callback does nothing.
	_music_tween = create_tween()
	_music_tween.tween_method(_set_music_fade_db, _fade_db, FADE_FLOOR_DB, fade_seconds)
	_music_tween.tween_callback(_finish_fade_out.bind(_music_generation))


func get_music_generation() -> int:
	# The ownership token of the most recent play/stop request. A scene that
	# starts a cue may remember it right after play_music() and later release
	# ONLY its own request with stop_music_if_current().
	return _music_generation


func stop_music_if_current(generation: int, fade_seconds: float = 0.0) -> bool:
	# Stops the music only if no newer play_music()/stop_music() happened
	# since `generation` was read; returns true when it stopped. The Arena
	# uses this on teardown to cancel its own victory request (a playing
	# stream, or one still rendering, which then stays cached and silent)
	# without ever touching music a newer scene already asked for.
	if generation != _music_generation:
		return false
	stop_music(fade_seconds)
	return true


func set_music_ducked(ducked: bool) -> void:
	# Called by arena.gd when the upgrade modal opens (true) and when play
	# resumes (false). The music keeps playing underneath at a lower level.
	# Repeated calls with the same value (a burst of milestones re-presenting
	# the modal) do nothing.
	if ducked == _music_ducked:
		return
	_music_ducked = ducked
	_kill_duck_tween()
	var target := MUSIC_DUCK_DB if ducked else 0.0
	if not is_inside_tree():
		# No SceneTree for a tween (e.g. during shutdown): apply directly.
		_set_music_duck_db(target)
		return
	# Always-processing node: the ramp runs although the tree is paused.
	_duck_tween = create_tween()
	_duck_tween.tween_method(_set_music_duck_db, _duck_db, target,
		MUSIC_DUCK_IN_SECONDS if ducked else MUSIC_DUCK_OUT_SECONDS)


func is_music_ducked() -> bool:
	return _music_ducked


func is_music_playing(cue: StringName = &"") -> bool:
	if not _music_player.playing:
		return false
	return cue == &"" or cue == _current_cue


func is_music_ready(cue: StringName) -> bool:
	return _music_streams.has(cue)


func get_current_music_cue() -> StringName:
	return _current_cue


func get_music_stream(cue: StringName) -> AudioStreamWAV:
	return _music_streams.get(cue, null)


func _finish_fade_out(generation: int) -> void:
	# Ignore a fade that a newer play_music()/stop_music() has superseded.
	if generation != _music_generation:
		return
	_music_player.stop()
	_set_music_fade_db(0.0)


func _kill_music_tween() -> void:
	# Only stops the running fade; callers decide which level to continue
	# from (stop_music fades from wherever the old fade was).
	if _music_tween != null and _music_tween.is_valid():
		_music_tween.kill()
	_music_tween = null


func _kill_duck_tween() -> void:
	if _duck_tween != null and _duck_tween.is_valid():
		_duck_tween.kill()
	_duck_tween = null


func _reset_music_duck() -> void:
	_kill_duck_tween()
	_music_ducked = false
	_set_music_duck_db(0.0)


func _set_music_fade_db(value: float) -> void:
	_fade_db = value
	_apply_music_gain()


func _set_music_duck_db(value: float) -> void:
	_duck_db = value
	_apply_music_gain()


func _apply_music_gain() -> void:
	if _music_player != null:
		_music_player.volume_db = _fade_db + _duck_db


func _start_music_stream(stream: AudioStreamWAV, fade_in_seconds: float = MUSIC_FADE_IN_SECONDS) -> void:
	# The only place that starts the music player. A loop may begin on a
	# non-zero sample (wrapped note tails), so it fades in (50 ms by default)
	# from the floor instead of jumping to full level with a click.
	_kill_music_tween()
	_music_player.stream = stream
	_set_music_fade_db(FADE_FLOOR_DB)
	_music_player.play()
	# Shutdown ownership (see _note_released_playback()): from the first real
	# start on, the exit fence must run even if the music is stopped long
	# before the tree exit.
	_note_released_playback(_music_player)
	music_start_count += 1
	# Both callers start the stream of the currently wanted cue.
	music_cue_starts[_current_cue] = int(music_cue_starts.get(_current_cue, 0)) + 1
	if not is_inside_tree():
		# No SceneTree for a tween (private test instances): full level now.
		_set_music_fade_db(0.0)
		return
	_music_tween = create_tween()
	_music_tween.tween_method(_set_music_fade_db, FADE_FLOOR_DB, 0.0, maxf(MUSIC_FADE_IN_SECONDS, fade_in_seconds))


func _prefetch_next_music() -> void:
	# Background prefetch keeps at most one render of its own in flight and
	# goes through SoundBank.MUSIC_CUES in order. Failed cues are skipped so
	# a broken cue can never cause an endless render loop.
	if not _music_tasks.is_empty():
		return
	for cue in SoundBank.MUSIC_CUES:
		if not _music_streams.has(cue) and not _music_failed.has(cue):
			_start_music_render(cue)
			return


func _start_music_render(cue: StringName) -> void:
	if _music_tasks.has(cue) or _music_streams.has(cue):
		return
	_music_tasks[cue] = WorkerThreadPool.add_task(_render_music_task.bind(cue), false, "GameAudio music render")
	set_process(true)


func _render_music_task(cue: StringName) -> void:
	# WORKER THREAD: pure computation only, no nodes and no AudioServer.
	# The mutex protects the shared results dictionary from the main thread.
	# The arena loop takes a few seconds of GDScript work, the title well
	# under one; the measured time is kept for the validation report.
	var started := Time.get_ticks_msec()
	var pcm := Synth.to_pcm16(SoundBank.render_music(cue))
	var elapsed := Time.get_ticks_msec() - started
	_results_mutex.lock()
	_music_results[cue] = {"pcm": pcm, "msec": elapsed}
	_results_mutex.unlock()


# -------------------------------------------------------------------- sfx --

func play_sfx(id: StringName, pitch_scale: float = 1.0) -> bool:
	# Returns true when a voice actually started. An empty ID is a valid
	# "no sound" choice in definition resources and is ignored silently.
	if id == &"":
		return false
	if not _sfx_streams.has(id):
		stats["unknown"] += 1
		_warn_once(id, "GameAudio: unknown sound effect %s." % id)
		return false
	var spec := SoundBank.get_sfx_spec(id)
	var group: StringName = spec.get("group", id)
	var now := Time.get_ticks_msec()

	# 1) Throttle: at most one start per min_interval for the whole group.
	#    Several pellets/kills in the same physics frame collapse into one.
	var min_interval_msec := int(float(spec.get("min_interval", 0.0)) * 1000.0)
	if min_interval_msec > 0 and _last_group_start_msec.has(group):
		if now - int(_last_group_start_msec[group]) < min_interval_msec:
			stats["throttled"] += 1
			return false

	# 2) Per-group polyphony: steal the group's oldest voice or drop.
	var voice_index := -1
	var group_voices := _active_voices_in_group(group)
	if group_voices.size() >= int(spec.get("max_voices", 4)):
		if not bool(spec.get("steal", false)):
			stats["voice_limited"] += 1
			return false
		voice_index = _oldest_of(group_voices)
		stats["stolen"] += 1
	else:
		# 3) Global pool: a free voice, else the oldest voice whose sound
		#    has the same or lower priority. UI and stingers win over enemies.
		#    A sound with steal_pool = false (decorative Character Skill
		#    layers, see sound_bank.gd) only ever takes a FREE voice: with the
		#    pool full it is dropped and never evicts another voice.
		voice_index = _find_free_voice()
		if voice_index < 0:
			if not bool(spec.get("steal_pool", true)):
				stats["dropped"] += 1
				stats["pool_refused"] += 1
				return false
			voice_index = _find_stealable_voice(int(spec.get("priority", 0)))
			if voice_index < 0:
				stats["dropped"] += 1
				return false
			stats["stolen"] += 1

	var voice := _voices[voice_index]
	voice.stop()
	voice.stream = _sfx_streams[id]
	voice.volume_db = float(spec.get("volume_db", 0.0))
	var jitter := float(spec.get("pitch_jitter", 0.0))
	voice.pitch_scale = maxf(0.05, pitch_scale * (1.0 + randf_range(-jitter, jitter)))
	voice.play()
	# Shutdown ownership (see _note_released_playback()): a voice that is
	# stopped, stolen or ends naturally before the tree exit still needs the
	# exit fence.
	_note_released_playback(voice)
	_voice_sound[voice_index] = id
	_voice_started_msec[voice_index] = now
	_last_group_start_msec[group] = now
	stats["played"] += 1
	sfx_counts[id] = int(sfx_counts.get(id, 0)) + 1
	return true


func stop_gameplay_sfx() -> void:
	# Called when a new arena or the title opens. Gameplay sounds (weapons,
	# enemies, stingers) from the previous scene stop; UI sounds such as the
	# Restart/Title confirmation click are left to finish naturally.
	for index in range(_voices.size()):
		if not _voices[index].playing:
			continue
		var spec := SoundBank.get_sfx_spec(_voice_sound[index])
		if bool(spec.get("gameplay", false)):
			_voices[index].stop()


func stop_all_sfx() -> void:
	# Shutdown differs from a scene transition: even old UI confirmations
	# should end before closing the audio server. Keep that operation here
	# instead of letting menu code reach into the private voice pool.
	for voice in _voices:
		voice.stop()


func get_active_voice_count(group: StringName = &"") -> int:
	if group == &"":
		var total := 0
		for voice in _voices:
			if voice.playing:
				total += 1
		return total
	return _active_voices_in_group(group).size()


func get_playing_sfx() -> Array[StringName]:
	# Diagnostics (validation): the sound ID of every voice playing right now,
	# in pool order. Read-only; it never changes the pool.
	var result: Array[StringName] = []
	for index in range(_voices.size()):
		if _voices[index].playing:
			result.append(_voice_sound[index])
	return result


func get_sfx_voice_buses() -> Array[StringName]:
	# Diagnostics (validation): the bus of every pooled SFX voice.
	var result: Array[StringName] = []
	for voice in _voices:
		result.append(StringName(voice.bus))
	return result


func get_sfx_stream(id: StringName) -> AudioStreamWAV:
	return _sfx_streams.get(id, null)


func reset_stats() -> void:
	for key in stats.keys():
		stats[key] = 0
	sfx_counts.clear()
	_last_group_start_msec.clear()


func _active_voices_in_group(group: StringName) -> Array[int]:
	var result: Array[int] = []
	for index in range(_voices.size()):
		if not _voices[index].playing:
			continue
		var spec := SoundBank.get_sfx_spec(_voice_sound[index])
		if StringName(spec.get("group", _voice_sound[index])) == group:
			result.append(index)
	return result


func _oldest_of(indices: Array[int]) -> int:
	var best := indices[0]
	for index in indices:
		if _voice_started_msec[index] < _voice_started_msec[best]:
			best = index
	return best


func _find_free_voice() -> int:
	for index in range(_voices.size()):
		if not _voices[index].playing:
			return index
	return -1


func _find_stealable_voice(priority: int) -> int:
	var best := -1
	for index in range(_voices.size()):
		var spec := SoundBank.get_sfx_spec(_voice_sound[index])
		if int(spec.get("priority", 0)) > priority:
			continue
		if best < 0 or _voice_started_msec[index] < _voice_started_msec[best]:
			best = index
	return best


# --------------------------------------------------------------------- ui --

func connect_ui_sounds(root: Node) -> void:
	# Give every button below root a hover blip and a keyboard-focus blip.
	# Called by each menu's _ready() (and again after building dynamic
	# cards). The connections live on the buttons, so Godot removes them
	# automatically when the menu scene is freed: no stale callbacks.
	# Accept/press sounds are NOT connected here; each menu plays its own
	# confirm/back/select sound where the action is actually handled.
	for child in root.get_children():
		if child is BaseButton:
			var button := child as BaseButton
			var hover := _on_ui_hover.bind(button)
			if not button.mouse_entered.is_connected(hover):
				button.mouse_entered.connect(hover)
			var focus := _on_ui_focus.bind(button)
			if not button.focus_entered.is_connected(focus):
				button.focus_entered.connect(focus)
		connect_ui_sounds(child)


func _on_ui_hover(button: BaseButton) -> void:
	if button.disabled or not button.is_visible_in_tree():
		return
	play_sfx(&"ui_move")


func _on_ui_focus(button: BaseButton) -> void:
	# Only voice focus changes caused by a navigation key in this frame.
	if button.disabled or Engine.get_process_frames() != _navigation_frame:
		return
	play_sfx(&"ui_move")


func _warn_once(id: StringName, message: String) -> void:
	if _warned_ids.has(id):
		return
	_warned_ids[id] = true
	push_warning(message)
