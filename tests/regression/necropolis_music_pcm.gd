extends SceneTree

# ---------------------------------------------------------------------------
# NECROPOLIS MUSIC PCM: deterministic checks of the Necropolis world loop
# (&"necropolis") and the Gravekeeper boss loop (&"gravekeeper"), see
# SoundBank NECROPOLIS THEMES. No gameplay scene; the audio scripts are loaded
# by path at runtime and no autoload is used.
#
#   catalog  both cues appended after the victory theme, older prefetch order
#            unchanged, peaks 0.48 / 0.54; unknown cues stay unknown
#   lengths  exact loop frames from the supplied scores (whole bars), no
#            intro, older cue lengths unchanged
#   score    the score data is deterministic, every event starts inside the
#            loop on the step grid, and some tails cross the loop end
#   pcm      exact size, finite, peak exactly the cue peak, no DC offset, no
#            silent bar, 16-bit PCM inside the peak
#   seam     the render equals the unrolled mix with its tail folded onto the
#            start, normalized the same way; the seam step is an ordinary step
#   stream   make_stream() loops the whole buffer forward from frame 0
#
# Run (from the project root, after a fresh import):
#   <godot_console.exe> --headless --path . --audio-driver Dummy \
#       --script res://tests/regression/necropolis_music_pcm.gd
# Prints "SECTION <name> checks=N" and "NECROPOLIS MUSIC PCM checks=N
# failures=M sections=K/K"; exits 1 on any failure or incomplete section.
# ---------------------------------------------------------------------------

const BANK_PATH := "res://scripts/audio/sound_bank.gd"
const SYNTH_PATH := "res://scripts/audio/retro_synth.gd"
const SCORES_PATH := "res://scripts/audio/necropolis_scores.gd"
const RATE := 22050
const OLDER_CUES := [&"title", &"desert_combat", &"boss_battle", &"game_over", &"cistern_depths", &"thirsting_saint",
	&"victory_results"]
const OLDER_LOOP_FRAMES := {
	&"title": 352800, &"desert_combat": 1270080, &"boss_battle": 846720, &"game_over": 470400,
	&"cistern_depths": 752640, &"thirsting_saint": 645120, &"victory_results": 633600,
}
# cue -> [boss flag, step frames, loop frames, peak]
const CUES := {
	&"necropolis": [false, 3675, 1411200, 0.48],
	&"gravekeeper": [true, 2250, 864000, 0.54],
}
const SECTION_MINIMUMS := {"catalog": 5, "lengths": 7, "score": 8, "pcm": 12, "seam": 6, "stream": 4}

var checks := 0
var failures := 0
var section := ""
var section_counts := {}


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


func _initialize() -> void:
	_run_suite.call_deferred()


func _run_suite() -> void:
	var bank: Variant = load(BANK_PATH)
	var synth: Variant = load(SYNTH_PATH)
	var scores: Variant = load(SCORES_PATH)
	var constants: Dictionary = (bank as Script).get_script_constant_map()
	_test_catalog(bank, constants)
	_test_lengths(bank, scores)
	var renders := {}
	_test_score(scores)
	for cue: StringName in CUES:
		renders[cue] = bank.render_music(cue)
	_test_pcm(synth, renders)
	_test_seam(bank, synth, scores, renders)
	_test_stream(bank, synth, renders)
	var complete := 0
	for name_value: String in SECTION_MINIMUMS:
		var count := int(section_counts.get(name_value, 0))
		print("SECTION %s checks=%d" % [name_value, count])
		if count >= int(SECTION_MINIMUMS[name_value]):
			complete += 1
		else:
			failures += 1
			print("FAIL: SECTION INCOMPLETE %s (%d < %d)" % [name_value, count, int(SECTION_MINIMUMS[name_value])])
	print("NECROPOLIS MUSIC PCM checks=%d failures=%d sections=%d/%d" % [checks, failures, complete, SECTION_MINIMUMS.size()])
	quit(0 if failures == 0 and complete == SECTION_MINIMUMS.size() else 1)


func _test_catalog(bank: Variant, constants: Dictionary) -> void:
	begin("catalog")
	var cues: Array = constants.get("MUSIC_CUES", [])
	check(cues.size() == OLDER_CUES.size() + 2 and cues.slice(0, OLDER_CUES.size()) == OLDER_CUES,
		"the older prefetch order is unchanged")
	check(cues.slice(OLDER_CUES.size()) == [&"necropolis", &"gravekeeper"], "the world cue, then the boss cue, are appended last")
	check(bool(bank.has_music(&"necropolis")) and bool(bank.has_music(&"gravekeeper")), "both cues are known to SoundBank")
	check(not bool(bank.has_music(&"necropolis_boss")) and (bank.render_music(&"necropolis_boss") as PackedFloat32Array).is_empty()
		and int(bank.get_music_loop_frames(&"necropolis_boss")) == 0, "an unknown cue renders nothing and has no frames")
	check(is_equal_approx(float(constants.get("NECROPOLIS_PEAK", 0.0)), 0.48)
		and is_equal_approx(float(constants.get("GRAVEKEEPER_PEAK", 0.0)), 0.54), "the world peak is 0.48, the boss peak 0.54")


func _test_lengths(bank: Variant, scores: Variant) -> void:
	begin("lengths")
	for cue: StringName in CUES:
		var spec: Array = CUES[cue]
		var frames := int(bank.get_music_loop_frames(cue))
		check(frames == int(spec[2]) and frames == int(scores.loop_frames(bool(spec[0]))),
			"%s: the loop is 24 bars x 16 steps x %d = %d frames (got %d)" % [cue, int(spec[1]), int(spec[2]), frames])
		check(int(bank.get_music_loop_begin(cue)) == 0 and int(bank.get_music_total_frames(cue)) == frames,
			"%s: no intro, the whole render loops" % cue)
		check(frames % (16 * int(spec[1])) == 0, "%s: whole bars" % cue)
	var older_ok := true
	for cue: StringName in OLDER_LOOP_FRAMES:
		older_ok = older_ok and int(bank.get_music_loop_frames(cue)) == int(OLDER_LOOP_FRAMES[cue])
	check(older_ok, "every older cue keeps its loop length")


func _test_score(scores: Variant) -> void:
	begin("score")
	for cue: StringName in CUES:
		var spec: Array = CUES[cue]
		var boss := bool(spec[0])
		var frames := int(spec[2])
		var unit := float(spec[1]) / RATE
		var layers: Array = scores.layers(boss)
		check(not layers.is_empty() and layers == scores.layers(boss), "%s: the score is non-empty and deterministic" % cue)
		var inside := true
		var on_grid := true
		var crossing := 0
		for layer: Dictionary in layers:
			var at := float(layer.get("at", 0.0))
			var start := int(at * RATE)
			inside = inside and start >= 0 and start < frames
			var steps := at / unit
			on_grid = on_grid and absf(steps - roundf(steps)) < 0.000001
			if start + int(float(layer.get("len", 0.1)) * RATE) > frames:
				crossing += 1
		check(inside, "%s: every event starts inside the loop" % cue)
		check(on_grid, "%s: every event starts on the sixteenth grid" % cue)
		check(crossing > 0, "%s: %d tails cross the loop end (the wrap is exercised)" % [cue, crossing])


func _test_pcm(synth: Variant, renders: Dictionary) -> void:
	begin("pcm")
	for cue: StringName in CUES:
		var spec: Array = CUES[cue]
		var frames := int(spec[2])
		var peak_target := float(spec[3])
		var buffer: PackedFloat32Array = renders[cue]
		check(buffer.size() == frames, "%s: the render has exactly %d frames (got %d)" % [cue, frames, buffer.size()])
		var finite := true
		var total := 0.0
		for value in buffer:
			finite = finite and is_finite(value)
			total += value
		check(finite, "%s: every sample is finite" % cue)
		var peak := float(synth.peak_of(buffer))
		check(absf(peak - peak_target) < 0.00001, "%s: the peak is exactly %.2f (got %.6f)" % [cue, peak_target, peak])
		check(absf(total / maxf(1.0, buffer.size())) < 0.01, "%s: no DC offset" % cue)
		var bar := int(frames / 24.0)
		var silent_bars := 0
		for index in range(24):
			var bar_peak := 0.0
			for frame in range(index * bar, (index + 1) * bar, 7):
				bar_peak = maxf(bar_peak, absf(buffer[frame]))
			if bar_peak < 0.05:
				silent_bars += 1
		check(silent_bars == 0, "%s: no silent bar" % cue)
		var pcm: PackedByteArray = synth.to_pcm16(buffer)
		var pcm_peak := 0
		for frame in range(0, frames):
			pcm_peak = maxi(pcm_peak, absi(pcm.decode_s16(frame * 2)))
		check(pcm.size() == frames * 2 and pcm_peak <= roundi(peak_target * 32767.0) + 1 and pcm_peak > 0,
			"%s: 16-bit PCM of the right size inside the peak (%d)" % [cue, pcm_peak])


func _test_seam(bank: Variant, synth: Variant, scores: Variant, renders: Dictionary) -> void:
	begin("seam")
	for cue: StringName in CUES:
		var spec: Array = CUES[cue]
		var frames := int(spec[2])
		var layers: Array = scores.layers(bool(spec[0]))
		var tail := 0
		for layer: Dictionary in layers:
			var end := int(float(layer.get("at", 0.0)) * RATE) + int(float(layer.get("len", 0.1)) * RATE)
			tail = maxi(tail, end - frames)
		check(tail > 0 and tail < frames, "%s: a tail of %d frames runs past the loop end" % [cue, tail])
		# The reference: the unrolled mix, its tail folded onto the start.
		var unrolled: PackedFloat32Array = bank.mix_layers(layers, frames + tail, false)
		var folded := unrolled.slice(0, frames)
		for index in range(tail):
			folded[index] += unrolled[frames + index]
		folded = synth.normalize(folded, float(spec[3]))
		var render: PackedFloat32Array = renders[cue]
		var diff := 0.0
		var inner_step := 0.0
		for index in range(frames):
			diff = maxf(diff, absf(render[index] - folded[index]))
			if index > 0:
				inner_step = maxf(inner_step, absf(render[index] - render[index - 1]))
		check(diff <= 0.00001, "%s: the render is the folded unrolled mix (max diff %.8f)" % [cue, diff])
		var seam := absf(render[0] - render[frames - 1])
		check(seam <= inner_step, "%s: the loop seam (%.5f) is an ordinary step (max %.5f)" % [cue, seam, inner_step])


func _test_stream(bank: Variant, synth: Variant, renders: Dictionary) -> void:
	begin("stream")
	for cue: StringName in CUES:
		var frames := int(CUES[cue][2])
		var stream: AudioStreamWAV = synth.make_stream(synth.to_pcm16(renders[cue]), true, int(bank.get_music_loop_begin(cue)))
		check(stream.loop_mode == AudioStreamWAV.LOOP_FORWARD and stream.loop_begin == 0 and stream.loop_end == frames,
			"%s: forward loop over [0, %d)" % [cue, frames])
		check(stream.format == AudioStreamWAV.FORMAT_16_BITS and stream.mix_rate == RATE and not stream.stereo
			and stream.data.size() == frames * 2, "%s: mono 16-bit at 22050 Hz" % cue)
