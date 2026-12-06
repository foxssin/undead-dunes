extends SceneTree

# ---------------------------------------------------------------------------
# VICTORY MUSIC AUDITION: exports the victory results theme "Dawn Over the
# Dunes" as native 16-bit mono WAV files for LISTENING (coordinator review).
# PCM assertions (tests/audio/victory_music.gd) never replace listening.
# Versioned fixture, never exported; it writes only into the git-ignored
# tests/output/victory_music/ folder (or -- --out=<folder>) and drops a
# .gdignore there so the editor never imports the previews.
#
#   dawn_over_the_dunes_preview.wav  the intro once + the loop N times
#                                    (default 2, so the loop seam is heard
#                                    once; -- --loops=1..4)
#   dawn_over_the_dunes_seam.wav     the last 3 s of the loop followed by its
#                                    first 3 s (the seam in isolation)
#
# Run (from the project root, after a fresh import):
#   <godot_console.exe> --headless --path . --audio-driver Dummy \
#       --script res://tests/audio/victory_music_audition.gd [-- --loops=2 --out=<folder>]
# Prints the written paths and "VICTORY MUSIC AUDITION files=N failed=M";
# exits 1 on failure.
# ---------------------------------------------------------------------------

const Paths := preload("res://tests/support/test_paths.gd")
const BANK_PATH := "res://scripts/audio/sound_bank.gd"
const SYNTH_PATH := "res://scripts/audio/retro_synth.gd"
const CUE := &"victory_results"
const SAMPLE_RATE := 22050
const SUBFOLDER := "victory_music"


func _initialize() -> void:
	run.call_deferred()


func run() -> void:
	var bank = load(BANK_PATH)
	var synth = load(SYNTH_PATH)
	var loops := 2
	for argument in OS.get_cmdline_user_args():
		if argument.begins_with("--loops="):
			loops = clampi(argument.trim_prefix("--loops=").to_int(), 1, 4)
	var full: PackedFloat32Array = bank.render_music(CUE)
	var intro_frames: int = bank.get_music_loop_begin(CUE)
	var loop_frames: int = bank.get_music_loop_frames(CUE)
	var failed := 0
	if full.size() != intro_frames + loop_frames or loop_frames <= 0:
		print("FAIL: unexpected render length ", full.size())
		failed += 1
	var body := full.slice(intro_frames)
	var preview := PackedFloat32Array(full)
	for _repeat in range(loops - 1):
		preview.append_array(body)
	var seam_frames := 3 * SAMPLE_RATE
	var seam := body.slice(body.size() - seam_frames)
	seam.append_array(body.slice(0, seam_frames))

	var folder := Paths.output_dir(SUBFOLDER)
	_write_gdignore(folder)
	var files := 0
	for entry: Array in [["dawn_over_the_dunes_preview.wav", preview], ["dawn_over_the_dunes_seam.wav", seam]]:
		var path := folder.path_join(String(entry[0]))
		var samples: PackedFloat32Array = entry[1]
		var stream: AudioStreamWAV = synth.make_stream(synth.to_pcm16(samples), false)
		var error: Error = stream.save_to_wav(path)
		if error != OK or not FileAccess.file_exists(path):
			print("FAIL: could not write ", path, " (error ", error, ")")
			failed += 1
			continue
		files += 1
		print("WROTE ", path, " seconds=%.3f frames=%d" % [float(samples.size()) / SAMPLE_RATE, samples.size()])
	print("info: intro %d frames (%.3f s), loop %d frames (%.3f s), preview = intro + %d loop(s); the seam is at %.3f s"
		% [intro_frames, float(intro_frames) / SAMPLE_RATE, loop_frames, float(loop_frames) / SAMPLE_RATE, loops,
		float(intro_frames + loop_frames) / SAMPLE_RATE])
	print("VICTORY MUSIC AUDITION files=%d failed=%d" % [files, failed])
	quit(0 if failed == 0 else 1)


func _write_gdignore(folder: String) -> void:
	# Keeps the editor from importing the generated WAVs as project assets.
	var marker := folder.path_join(".gdignore")
	if FileAccess.file_exists(marker):
		return
	var file := FileAccess.open(marker, FileAccess.WRITE)
	if file != null:
		file.store_string("")
		file.close()
