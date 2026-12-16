extends SceneTree

# ---------------------------------------------------------------------------
# VICTORY MUSIC PCM: native checks of the victory results theme
# "Dawn Over the Dunes" (&"victory_results", SoundBank VICTORY RESULTS THEME).
# Versioned test suite, never exported. No gameplay scene is created; the
# only autoload used (GameAudio) is fetched from /root at runtime, and the
# production audio scripts are loaded at runtime (never named statically).
#
#   catalog   appended after the older cues (only the later Necropolis cues
#             follow), older prefetch order unchanged
#   lengths   exact intro/loop/total sample frames (whole bars on the
#             3300-sample step grid), durations inside the 5-8 s / 24-32 s
#             targets, older cues' frame counts and loop begins unchanged
#   pcm       finite, non-silent, peak exactly VICTORY_PEAK (no clipping in
#             16-bit), no DC offset, no dropout in the loop, the loop
#             quieter than the fanfare, one shared normalization gain
#   seam      only the shared turnaround's events cross a segment end, the
#             same ones for intro and loop; the intro's last samples equal
#             the loop's last samples; the junction steps are ordinary
#             sample steps; wrap-around folds exactly the unrolled tails
#   motif     the intro opens with the old stinger's D4 F#4 A4 -> D5 motif;
#             the &"victory" SFX entry is unchanged and still renders
#   stream    make_stream() with an intro (loop_begin) and without (0)
#   runtime   GameAudio's cached stream (background prefetch) has the same
#             PCM bytes and loop points; older cached cues still loop from 0
# Every section must reach its minimum number of checks (fail visible).
#
# Run (from the project root, after a fresh import):
#   <godot_console.exe> --headless --path . --audio-driver Dummy \
#       --script res://tests/audio/victory_music.gd
# Prints "SECTION <name> checks=N" lines and
# "VICTORY MUSIC PCM checks=N failures=M"; exits 1 on failure.
# ---------------------------------------------------------------------------

const BANK_PATH := "res://scripts/audio/sound_bank.gd"
const SYNTH_PATH := "res://scripts/audio/retro_synth.gd"
const CUE := &"victory_results"
const SAMPLE_RATE := 22050
const STEP_FRAMES := 3300
const BAR_FRAMES := 16 * 3300
const INTRO_FRAMES := 3 * 16 * 3300
const LOOP_FRAMES := 12 * 16 * 3300
const TOTAL_FRAMES := 15 * 16 * 3300
const PEAK := 0.5
const OLDER_CUES := [&"title", &"desert_combat", &"boss_battle", &"game_over", &"cistern_depths", &"thirsting_saint"]
const LATER_CUES := [&"necropolis", &"gravekeeper"]
const OLDER_FRAMES := {
	&"title": 352800, &"desert_combat": 1270080, &"boss_battle": 846720,
	&"game_over": 470400, &"cistern_depths": 752640, &"thirsting_saint": 645120,
}
const PERSISTED := ["user://audio_settings.cfg", "user://profiles/local/profile.json"]
# Bounded wait for GameAudio's background prefetch (the victory cue renders
# after every older cue).
const READY_WALL_MSEC := 240000
# Section -> minimum checks (see the header).
const SECTION_MINIMUMS := {
	"catalog": 4, "lengths": 9, "pcm": 10, "seam": 9, "motif": 5, "stream": 6, "runtime": 4,
}

var checks := 0
var failures := 0
var section := ""
var section_checks: Dictionary = {}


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


func _initialize() -> void:
	run.call_deferred()


func run() -> void:
	var stamps := _file_stamps()
	var bank = load(BANK_PATH)
	var synth = load(SYNTH_PATH)
	var constants: Dictionary = bank.get_script_constant_map()

	begin("catalog")
	var cues: Array = constants.get("MUSIC_CUES", [])
	# The Necropolis cues were appended after it later; the victory cue keeps
	# its slot directly after the older cues, and exactly those follow it.
	check(cues.size() == OLDER_CUES.size() + 1 + LATER_CUES.size() and cues[OLDER_CUES.size()] == CUE
		and cues.slice(OLDER_CUES.size() + 1) == LATER_CUES, "the victory cue follows the older cues, only later cues after it")
	var prefix_ok := true
	for index in range(OLDER_CUES.size()):
		if index >= cues.size() or cues[index] != OLDER_CUES[index]:
			prefix_ok = false
	check(prefix_ok, "the older prefetch order is unchanged")
	check(bool(bank.has_music(CUE)) and constants.get("VICTORY_CUE") == CUE, "the cue is known to SoundBank")
	check(bool(bank.has_sfx(&"victory")) and bool(bank.has_sfx(&"defeat")), "both result stinger entries still exist")

	begin("lengths")
	var loop_begin: int = bank.get_music_loop_begin(CUE)
	var loop_frames: int = bank.get_music_loop_frames(CUE)
	var total_frames: int = bank.get_music_total_frames(CUE)
	check(loop_begin == INTRO_FRAMES, "intro = 3 bars x 16 steps x 3300 = 158,400 frames (got %d)" % loop_begin)
	check(loop_frames == LOOP_FRAMES, "loop = 12 bars x 16 steps x 3300 = 633,600 frames (got %d)" % loop_frames)
	check(total_frames == TOTAL_FRAMES and total_frames == loop_begin + loop_frames, "total = 792,000 frames")
	check(loop_begin % BAR_FRAMES == 0 and loop_frames % BAR_FRAMES == 0, "intro and loop are whole bars")
	check(int(constants.get("VICTORY_STEP_FRAMES", 0)) == STEP_FRAMES, "one step is exactly 3300 samples")
	var intro_seconds := float(loop_begin) / SAMPLE_RATE
	var loop_seconds := float(loop_frames) / SAMPLE_RATE
	print("info: intro %.4f s, loop %.4f s, total %.4f s, %d bytes PCM16" % [intro_seconds, loop_seconds,
		float(total_frames) / SAMPLE_RATE, total_frames * 2])
	check(intro_seconds >= 5.0 and intro_seconds <= 8.0, "the intro (incl. the motif) is 5-8 s")
	check(loop_seconds >= 24.0 and loop_seconds <= 32.0, "the loop is 24-32 s")
	var older_ok := true
	for cue: StringName in OLDER_CUES:
		if int(bank.get_music_loop_frames(cue)) != int(OLDER_FRAMES[cue]) or int(bank.get_music_loop_begin(cue)) != 0 \
				or int(bank.get_music_total_frames(cue)) != int(OLDER_FRAMES[cue]):
			older_ok = false
	check(older_ok, "every older cue keeps its frame count and loops from sample 0")
	check(int(bank.get_music_loop_begin(&"unknown_cue")) == 0 and int(bank.get_music_total_frames(&"unknown_cue")) == 0,
		"unknown cues report no frames")

	begin("pcm")
	var render_started := Time.get_ticks_msec()
	var full: PackedFloat32Array = bank.render_music(CUE)
	print("info: render_music(victory_results) took %d ms on the main thread (production renders on a worker)"
		% (Time.get_ticks_msec() - render_started))
	check(full.size() == TOTAL_FRAMES, "the render has exactly the declared sample count (%d)" % full.size())
	var finite := true
	var peak := 0.0
	for sample in full:
		if not is_finite(sample):
			finite = false
		peak = maxf(peak, absf(sample))
	check(finite, "every sample is finite")
	check(absf(peak - PEAK) <= 0.0001, "normalized to VICTORY_PEAK exactly (%.6f)" % peak)
	var intro_rms := _rms(full, 0, 2 * BAR_FRAMES)
	var loop_rms := _rms(full, INTRO_FRAMES, TOTAL_FRAMES)
	print("info: fanfare RMS %.4f, loop RMS %.4f, ratio %.3f" % [intro_rms, loop_rms, loop_rms / maxf(intro_rms, 0.000001)])
	check(intro_rms > 0.03 and loop_rms > 0.02, "intro and loop are audibly non-silent")
	check(loop_rms <= 0.85 * intro_rms, "the results loop is quieter than the fanfare (restrained)")
	check(absf(_mean(full, INTRO_FRAMES, TOTAL_FRAMES)) < 0.01 and absf(_mean(full, 0, INTRO_FRAMES)) < 0.02,
		"no DC offset in the intro or the loop")
	var longest_quiet := _longest_quiet_run(full, INTRO_FRAMES, TOTAL_FRAMES, 0.0001)
	check(longest_quiet < roundi(0.25 * SAMPLE_RATE), "no dropout longer than 0.25 s in the loop (longest %d frames)" % longest_quiet)
	var pcm16: PackedByteArray = synth.to_pcm16(full)
	var max_s16 := 0
	for index in range(0, pcm16.size(), 2):
		max_s16 = maxi(max_s16, absi(pcm16.decode_s16(index)))
	check(pcm16.size() == TOTAL_FRAMES * 2, "16-bit PCM holds every frame")
	# 0.5 * 32767 = 16383.5; float32 rounding of the peak may land on either side.
	check(max_s16 < 32767 and absi(max_s16 - roundi(PEAK * 32767.0)) <= 1, "no 16-bit clipping (max %d)" % max_s16)
	# One shared gain: the production render equals the separately mixed
	# intro (no wrap) + loop (wrap) scaled by one factor.
	var intro_layers: Array = bank.build_victory_intro_layers()
	var loop_layers: Array = bank.build_victory_loop_layers()
	var intro_raw: PackedFloat32Array = bank.mix_layers(intro_layers, INTRO_FRAMES, false)
	var loop_raw: PackedFloat32Array = bank.mix_layers(loop_layers, LOOP_FRAMES, true)
	var raw_peak := maxf(_peak(intro_raw), _peak(loop_raw))
	var gain := PEAK / maxf(raw_peak, 0.000001)
	var worst := 0.0
	for index in range(TOTAL_FRAMES):
		var raw: float = intro_raw[index] if index < INTRO_FRAMES else loop_raw[index - INTRO_FRAMES]
		worst = maxf(worst, absf(full[index] - raw * gain))
	check(worst <= 0.000001, "intro and loop share ONE normalization gain (max deviation %.10f)" % worst)

	begin("seam")
	check(_all_start_inside(intro_layers, INTRO_FRAMES) and _all_start_inside(loop_layers, LOOP_FRAMES),
		"every event starts inside its own segment (nothing starts past an end)")
	var intro_crossing := _crossing(intro_layers, INTRO_FRAMES)
	var loop_crossing := _crossing(loop_layers, LOOP_FRAMES)
	print("info: events crossing the segment end: intro %d, loop %d" % [intro_crossing.size(), loop_crossing.size()])
	check(not loop_crossing.is_empty() and intro_crossing == loop_crossing,
		"the intro and the loop cross their ends with the SAME (shared turnaround) events")
	check(_crossing_starts_in_last_bar(loop_layers, LOOP_FRAMES) and _crossing_starts_in_last_bar(intro_layers, INTRO_FRAMES),
		"only last-bar events cross a segment end")
	var tail_diff := 0.0
	for offset in range(256):
		tail_diff = maxf(tail_diff, absf(full[INTRO_FRAMES - 256 + offset] - full[TOTAL_FRAMES - 256 + offset]))
	check(tail_diff <= 0.000001, "the intro's last 256 samples equal the loop's last 256 (diff %.10f)" % tail_diff)
	var max_step := 0.0
	for index in range(INTRO_FRAMES, TOTAL_FRAMES - 1):
		max_step = maxf(max_step, absf(full[index + 1] - full[index]))
	var junction := absf(full[INTRO_FRAMES] - full[INTRO_FRAMES - 1])
	var seam := absf(full[INTRO_FRAMES] - full[TOTAL_FRAMES - 1])
	print("info: intro->loop step %.5f, loop seam step %.5f, largest step inside the loop %.5f" % [junction, seam, max_step])
	check(seam <= max_step and seam <= 0.25, "the loop seam (end -> loop begin) is an ordinary sample step")
	check(junction <= max_step and absf(junction - seam) <= 0.000001,
		"entering the loop from the intro is the same step as repeating it")
	# Wrap-around folds exactly the unrolled tails onto the loop start.
	var tail_room := 2 * SAMPLE_RATE
	var unrolled: PackedFloat32Array = bank.mix_layers(loop_layers, LOOP_FRAMES + tail_room, false)
	var fold_diff := 0.0
	for index in range(LOOP_FRAMES):
		var expected: float = unrolled[index]
		if index < tail_room:
			expected += unrolled[LOOP_FRAMES + index]
		fold_diff = maxf(fold_diff, absf(loop_raw[index] - expected))
	check(fold_diff <= 0.00001, "the loop start holds exactly its own folded tails (diff %.10f)" % fold_diff)
	var spill := 0.0
	for index in range(LOOP_FRAMES, LOOP_FRAMES + tail_room):
		spill = maxf(spill, absf(unrolled[index]))
	check(spill > 0.0, "the turnaround echo really rings past the loop end (the fold is exercised)")
	check(_last_event_end(loop_layers) - LOOP_FRAMES < tail_room, "no tail is longer than the checked fold window")

	begin("motif")
	var motif := [[0, 62], [1, 66], [2, 69], [3, 74]]
	var motif_found := 0
	for entry: Array in motif:
		for layer: Dictionary in intro_layers:
			if String(layer.get("wave", "")) == "pulse" and is_equal_approx(float(layer.get("duty", 0.0)), 0.25) \
					and int(layer.get("note", -1)) == int(entry[1]) \
					and int(float(layer.get("at", -1.0)) * SAMPLE_RATE) == int(entry[0]) * STEP_FRAMES:
				motif_found += 1
				break
	check(motif_found == 4, "the intro opens with D4 F#4 A4 -> D5 on steps 0-3 (the victory motif)")
	var held := false
	for layer: Dictionary in intro_layers:
		if int(layer.get("note", -1)) == 74 and int(float(layer.get("at", -1.0)) * SAMPLE_RATE) == 3 * STEP_FRAMES \
				and float(layer.get("len", 0.0)) >= 4.0 * STEP_FRAMES / SAMPLE_RATE:
			held = true
	check(held, "the motif's D5 is held (>= 4 steps), like the stinger")
	var sfx: Dictionary = constants.get("SFX", {})
	var victory_spec: Dictionary = sfx.get(&"victory", {})
	var stinger_notes: Array = []
	for layer: Dictionary in victory_spec.get("layers", []):
		if String(layer.get("wave", "")) == "pulse" and is_equal_approx(float(layer.get("duty", 0.0)), 0.25):
			stinger_notes.append(int(layer.get("note", -1)))
	check(stinger_notes == [62, 66, 69, 74], "the &\"victory\" SFX recipe is unchanged (motif %s)" % str(stinger_notes))
	check(String(victory_spec.get("group", "")) == "stinger" and int(victory_spec.get("priority", -1)) == 3,
		"the &\"victory\" SFX keeps its stinger group and priority")
	var stinger: PackedFloat32Array = bank.render_sfx(&"victory")
	var stinger_peak := _peak(stinger)
	var stinger_finite := true
	for sample in stinger:
		if not is_finite(sample):
			stinger_finite = false
	check(stinger.size() > 0 and stinger_finite and stinger_peak > 0.0 and stinger_peak <= 0.8001,
		"the &\"victory\" SFX still renders (callable for compatibility)")

	begin("stream")
	var stream: AudioStreamWAV = synth.make_stream(pcm16, true, INTRO_FRAMES)
	check(stream.loop_mode == AudioStreamWAV.LOOP_FORWARD and stream.loop_begin == INTRO_FRAMES and stream.loop_end == TOTAL_FRAMES,
		"the stream plays the intro once, then loops [158400, 792000)")
	check(stream.format == AudioStreamWAV.FORMAT_16_BITS and stream.mix_rate == SAMPLE_RATE and not stream.stereo,
		"16-bit mono at 22,050 Hz like every cue")
	check(stream.data.size() == TOTAL_FRAMES * 2, "the stream holds every frame")
	var plain: AudioStreamWAV = synth.make_stream(pcm16, true)
	check(plain.loop_begin == 0 and plain.loop_end == TOTAL_FRAMES, "the default make_stream() still loops from sample 0")
	var one_shot: AudioStreamWAV = synth.make_stream(pcm16, false)
	check(one_shot.loop_mode == AudioStreamWAV.LOOP_DISABLED, "one-shots stay unlooped")
	var clamped: AudioStreamWAV = synth.make_stream(pcm16, true, TOTAL_FRAMES + 10)
	check(clamped.loop_begin < clamped.loop_end, "an out-of-range loop begin is clamped inside the data")

	begin("runtime")
	var audio: Node = root.get_node("GameAudio")
	var waited := Time.get_ticks_msec()
	while not bool(audio.is_music_ready(CUE)) and Time.get_ticks_msec() - waited < READY_WALL_MSEC:
		await process_frame
	check(bool(audio.is_music_ready(CUE)), "GameAudio's background prefetch cached the cue (waited %d ms)"
		% (Time.get_ticks_msec() - waited))
	var cached: AudioStreamWAV = audio.get_music_stream(CUE)
	check(cached != null and cached.loop_begin == INTRO_FRAMES and cached.loop_end == TOTAL_FRAMES,
		"the cached production stream has the intro/loop points")
	check(cached != null and cached.data == pcm16, "the cached production PCM equals this render byte for byte")
	var older_streams_ok := true
	for cue: StringName in OLDER_CUES:
		var older: AudioStreamWAV = audio.get_music_stream(cue)
		if older == null or older.loop_begin != 0 or older.loop_end != int(OLDER_FRAMES[cue]):
			older_streams_ok = false
	check(older_streams_ok, "every older cached cue still loops [0, end)")

	for section_name: String in SECTION_MINIMUMS.keys():
		var count := int(section_checks.get(section_name, 0))
		print("SECTION ", section_name, " checks=", count)
		if count < int(SECTION_MINIMUMS[section_name]):
			failures += 1
			print("FAIL: SECTION INCOMPLETE ", section_name, " (", count, " < ", SECTION_MINIMUMS[section_name], ")")
	var after := _file_stamps()
	for path: String in PERSISTED:
		section = "persistence"
		check(String(after[path]) == String(stamps[path]), "real user file unchanged byte-for-byte: %s" % path)
	audio.stop_all_sfx()
	audio.stop_music(0.0)
	await create_timer(0.25, true, false, true).timeout
	print("VICTORY MUSIC PCM checks=%d failures=%d" % [checks, failures])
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


func _peak(buffer: PackedFloat32Array) -> float:
	var result := 0.0
	for sample in buffer:
		result = maxf(result, absf(sample))
	return result


func _rms(buffer: PackedFloat32Array, from: int, to: int) -> float:
	var total := 0.0
	for index in range(from, to):
		total += buffer[index] * buffer[index]
	return sqrt(total / maxf(1.0, float(to - from)))


func _mean(buffer: PackedFloat32Array, from: int, to: int) -> float:
	var total := 0.0
	for index in range(from, to):
		total += buffer[index]
	return total / maxf(1.0, float(to - from))


func _longest_quiet_run(buffer: PackedFloat32Array, from: int, to: int, threshold: float) -> int:
	var longest := 0
	var current := 0
	for index in range(from, to):
		if absf(buffer[index]) < threshold:
			current += 1
			longest = maxi(longest, current)
		else:
			current = 0
	return longest


func _start_frame(layer: Dictionary) -> int:
	return int(float(layer.get("at", 0.0)) * SAMPLE_RATE)


func _end_frame(layer: Dictionary) -> int:
	return _start_frame(layer) + int(float(layer.get("len", 0.1)) * SAMPLE_RATE)


func _all_start_inside(layers: Array, frames: int) -> bool:
	for layer: Dictionary in layers:
		var start := _start_frame(layer)
		if start < 0 or start >= frames:
			return false
	return true


func _crossing(layers: Array, boundary: int) -> Array:
	# Every event that runs past `boundary`, described RELATIVE to it, as a
	# sorted list of strings (so two segments can be compared exactly).
	var result: Array = []
	for layer: Dictionary in layers:
		if _end_frame(layer) <= boundary:
			continue
		var copy := layer.duplicate()
		copy.erase("at")
		copy["relative_start"] = _start_frame(layer) - boundary
		result.append(var_to_str(copy))
	result.sort()
	return result


func _crossing_starts_in_last_bar(layers: Array, boundary: int) -> bool:
	for layer: Dictionary in layers:
		if _end_frame(layer) > boundary and _start_frame(layer) < boundary - BAR_FRAMES:
			return false
	return true


func _last_event_end(layers: Array) -> int:
	var result := 0
	for layer: Dictionary in layers:
		result = maxi(result, _end_frame(layer))
	return result
