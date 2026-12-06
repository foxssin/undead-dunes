extends SceneTree

# ---------------------------------------------------------------------------
# CHARACTER SKILL AUDIO AUDITION: exports the new Character Skill / Bleeding
# Edge cues as native 16-bit mono 22,050 Hz WAV files for LISTENING by the
# coordinator/user. It is a fixture, not an approval: numeric checks here and
# in tests/audio/character_skill_audio.gd never replace a subjective listening
# judgement. Versioned, never exported; it writes only into the git-ignored
# tests/output/character_skill_audio/ folder (or -- --out=<absolute folder>)
# and drops a .gdignore there so the editor never imports the previews.
#
# FILES
#   one_shot_<id>.wav   ISOLATED one-shots: each new cue alone, rendered by
#                       SoundBank exactly as GameAudio caches it, scaled by its
#                       configured mix gain (volume_db). No pitch jitter.
#   reference_<id>.wav  existing sounds the new cues sit next to (Sand Step,
#                       pistol, scythe, Whirlwind, shotgun, pump), at their gains
#   mix_<name>.wav      short deterministic REPRESENTATIVE MIXES of gameplay
#                       moments. Every event goes through an offline copy of
#                       GameAudio's group rules (min_interval, max_voices,
#                       steal) so throttled/limited requests are dropped (or a
#                       stealing weapon voice cut) as in the game; the
#                       manifest lists every event and its result. Pitch
#                       jitter is not applied; the SFX bus level (default 0.8)
#                       and its limiter are not applied.
#   manifest.json       machine-readable list: file, kind (one_shot /
#                       reference / mix), sound IDs, gains (dB and linear),
#                       pitches, duration, frames, peak and peak dBFS, and per
#                       mix the scheduled events and their results.
#
# Run (from the project root, after a fresh import):
#   <godot_console.exe> --headless --path . --audio-driver Dummy \
#       --script res://tests/audio/character_skill_audio_audition.gd [-- --out=<absolute folder>]
# Prints "WROTE <path> ..." per file, "MANIFEST <path>" and
# "CHARACTER SKILL AUDIO AUDITION files=N failed=M"; exits 1 when any file
# could not be rendered or written, a render is not finite/non-silent, a file
# would clip, or fewer than the expected files were written.
# ---------------------------------------------------------------------------

const Paths := preload("res://tests/support/test_paths.gd")
const BANK_PATH := "res://scripts/audio/sound_bank.gd"
const SYNTH_PATH := "res://scripts/audio/retro_synth.gd"
const SUBFOLDER := "character_skill_audio"
const SAMPLE_RATE := 22050
const CLIP_LIMIT := 0.99
const STEAL_FADE_FRAMES := 44
const ONE_SHOTS: Array[StringName] = [&"blood_path_rush", &"powder_mark_set", &"powder_blast", &"shrapnel_scatter",
	&"shrapnel_sting", &"bleed_rend", &"bleed_rend_inherited", &"steady_ready", &"steady_shot", &"harvest_charge",
	&"harvest_swing"]
const REFERENCES: Array[StringName] = [&"sand_step", &"gun_shot", &"scythe_swing", &"whirlwind", &"shotgun_blast",
	&"shotgun_pump"]
# Each mix: [name, description, [[at seconds, sound id, pitch], ...]].
const MIXES := [
	["steady_hot", "Steady Hand: ready blip, consumed steady shot, ordinary shot, Hot Barrel alone (gun_shot at 0.78), steady + hot (ONE steady_shot at 0.78)",
		[[0.0, &"steady_ready", 1.0], [0.45, &"steady_shot", 1.0], [0.95, &"gun_shot", 1.0], [1.45, &"gun_shot", 0.78],
		[1.95, &"steady_shot", 0.78]]],
	["blood_dash_bleed", "Desert Reaper: swing + bleed application, Sand Step + Blood Path activation mid-dash, a second swing, an inherited spread seep (throttle-tested), the dash-ready blip",
		[[0.0, &"scythe_swing", 1.0], [0.01, &"bleed_rend", 1.0], [0.55, &"sand_step", 1.0], [0.62, &"blood_path_rush", 1.0],
		[1.2, &"scythe_swing", 1.0], [1.21, &"bleed_rend", 1.0], [1.26, &"bleed_rend_inherited", 1.0],
		[1.55, &"bleed_rend_inherited", 1.0], [2.1, &"sand_step_ready", 1.0]]],
	["harvest_swing", "Harvest Swing: an ordinary swing storing a charge, the consumed heavy swing, an empowered Whirlwind replaced by ONE heavy swing",
		[[0.0, &"scythe_swing", 1.0], [0.03, &"harvest_charge", 1.0], [0.7, &"harvest_swing", 1.0], [1.4, &"scythe_swing", 1.0],
		[1.43, &"harvest_charge", 1.0], [2.1, &"harvest_swing", 1.0]]],
	["shards_shotgun", "Scattergunner: shotgun blast, ONE scatter per trigger when the shards land, pump, shard stings (one throttled), a second trigger",
		[[0.0, &"shotgun_blast", 1.0], [0.16, &"shrapnel_scatter", 1.0], [0.35, &"shotgun_pump", 1.0], [0.55, &"shrapnel_sting", 1.0],
		[0.6, &"shrapnel_sting", 1.0], [0.9, &"shotgun_blast", 1.0], [1.06, &"shrapnel_scatter", 1.0], [1.3, &"shrapnel_sting", 1.0]]],
	["clustered_marks_blasts", "Gunslinger: rapid pistol, first marks (one throttled), a kill and clustered blasts (one throttled, one voice-limited)",
		[[0.0, &"gun_shot", 1.0], [0.03, &"powder_mark_set", 1.0], [0.25, &"gun_shot", 1.0], [0.5, &"gun_shot", 1.0],
		[0.53, &"powder_mark_set", 1.0], [0.56, &"powder_mark_set", 1.0], [0.75, &"gun_shot", 1.0], [1.0, &"gun_shot", 1.0],
		[1.03, &"walker_death", 1.0], [1.05, &"powder_blast", 1.0], [1.067, &"powder_blast", 1.0], [1.13, &"powder_blast", 1.0],
		[1.21, &"powder_blast", 1.0]]],
]

var failed := 0
var files := 0
var expected_files := 0


func _initialize() -> void:
	run.call_deferred()


func run() -> void:
	var bank = load(BANK_PATH)
	var synth = load(SYNTH_PATH)
	var constants: Dictionary = bank.get_script_constant_map()
	var sfx: Dictionary = constants.get("SFX", {})
	var folder := Paths.output_dir(SUBFOLDER)
	_write_gdignore(folder)
	var entries: Array = []
	expected_files = ONE_SHOTS.size() + REFERENCES.size() + MIXES.size()
	for id: StringName in ONE_SHOTS:
		entries.append(_export_single(bank, synth, sfx, folder, id, "one_shot"))
	for id: StringName in REFERENCES:
		entries.append(_export_single(bank, synth, sfx, folder, id, "reference"))
	for mix: Array in MIXES:
		entries.append(_export_mix(bank, synth, sfx, folder, mix))
	var manifest := {
		"generator": "tests/audio/character_skill_audio_audition.gd",
		"sample_rate": SAMPLE_RATE, "format": "16-bit PCM mono WAV",
		"notes": [
			"one_shot = an ISOLATED new cue at its configured mix gain (volume_db); reference = an existing cue at its gain; mix = a short deterministic representative gameplay moment.",
			"Mixes apply GameAudio's group min_interval / max_voices / steal rules offline; pitch jitter, the SFX bus level (default 0.8 linear) and the SFX bus limiter are NOT applied.",
			"Numeric checks (finite, peak, no clipping) are not a subjective listening approval.",
		],
		"files": entries,
	}
	var manifest_path := folder.path_join("manifest.json")
	var handle := FileAccess.open(manifest_path, FileAccess.WRITE)
	if handle == null:
		failed += 1
		print("FAIL: could not write ", manifest_path)
	else:
		handle.store_string(JSON.stringify(manifest, "  "))
		handle.close()
		print("MANIFEST ", manifest_path)
	if files < expected_files:
		failed += 1
		print("FAIL: only %d of %d files were written" % [files, expected_files])
	print("CHARACTER SKILL AUDIO AUDITION files=%d failed=%d" % [files, failed])
	quit(0 if failed == 0 and files == expected_files else 1)


# ---------------------------------------------------------------- render --

func _gain_db(sfx: Dictionary, id: StringName) -> float:
	var spec: Dictionary = sfx.get(id, {})
	return float(spec.get("volume_db", 0.0))


func _resample(source: PackedFloat32Array, pitch: float) -> PackedFloat32Array:
	# Linear-interpolated playback at pitch_scale (pitch < 1: slower, lower).
	if is_equal_approx(pitch, 1.0) or source.size() < 2:
		return PackedFloat32Array(source)
	var step := maxf(0.05, pitch)
	var count := int(floorf(float(source.size() - 1) / step)) + 1
	var result := PackedFloat32Array()
	result.resize(count)
	for index in range(count):
		var position := float(index) * step
		var left := int(floorf(position))
		var right := mini(left + 1, source.size() - 1)
		var fraction := position - float(left)
		result[index] = lerpf(source[left], source[right], fraction)
	return result


func _measure(samples: PackedFloat32Array) -> Dictionary:
	var peak := 0.0
	var finite := true
	for sample in samples:
		if not is_finite(sample):
			finite = false
			continue
		peak = maxf(peak, absf(sample))
	return {"peak": peak, "finite": finite}


func _write(synth: Variant, folder: String, file_name: String, samples: PackedFloat32Array) -> bool:
	var path := folder.path_join(file_name)
	var stream: AudioStreamWAV = synth.make_stream(synth.to_pcm16(samples), false)
	var error: Error = stream.save_to_wav(path)
	if error != OK or not FileAccess.file_exists(path):
		print("FAIL: could not write ", path, " (error ", error, ")")
		return false
	print("WROTE ", path, " seconds=%.3f frames=%d" % [float(samples.size()) / SAMPLE_RATE, samples.size()])
	return true


func _validate(file_name: String, samples: PackedFloat32Array, measured: Dictionary) -> bool:
	var peak := float(measured["peak"])
	if samples.is_empty() or not bool(measured["finite"]) or peak <= 0.0:
		print("FAIL: %s is empty, non-finite or silent" % file_name)
		return false
	if peak >= CLIP_LIMIT:
		print("FAIL: %s would clip (peak %.4f)" % [file_name, peak])
		return false
	return true


func _export_single(bank: Variant, synth: Variant, sfx: Dictionary, folder: String, id: StringName, kind: String) -> Dictionary:
	var file_name := "%s_%s.wav" % [kind, String(id)]
	var gain_db := _gain_db(sfx, id)
	var gain := db_to_linear(gain_db)
	var entry := {"file": file_name, "kind": kind, "sound_ids": [String(id)], "gains_db": {String(id): gain_db},
		"gains_linear": {String(id): gain}, "pitch": 1.0}
	if not bool(bank.has_sfx(id)):
		failed += 1
		print("FAIL: unknown sound ", id)
		entry["error"] = "unknown sound"
		return entry
	var samples: PackedFloat32Array = bank.render_sfx(id)
	for index in range(samples.size()):
		samples[index] *= gain
	var measured := _measure(samples)
	entry["frames"] = samples.size()
	entry["duration_s"] = float(samples.size()) / SAMPLE_RATE
	entry["peak"] = float(measured["peak"])
	entry["peak_dbfs"] = linear_to_db(maxf(float(measured["peak"]), 0.000001))
	if not _validate(file_name, samples, measured) or not _write(synth, folder, file_name, samples):
		failed += 1
		entry["error"] = "render or write failed"
		return entry
	files += 1
	return entry


func _export_mix(bank: Variant, synth: Variant, sfx: Dictionary, folder: String, mix: Array) -> Dictionary:
	var name := String(mix[0])
	var file_name := "mix_%s.wav" % name
	var requests: Array = mix[2]
	var entry := {"file": file_name, "kind": "mix", "description": String(mix[1])}
	# Offline copy of GameAudio's group rules, in request order.
	var voices: Array = []        # [group, start_frame, end_frame, index into scheduled]
	var last_start := {}          # group -> start frame
	var scheduled: Array = []     # [start_frame, samples, id, pitch, gain_db, result]
	var events: Array = []
	var ids := {}
	var gains_db := {}
	var gains_linear := {}
	for request: Array in requests:
		var at := float(request[0])
		var id := StringName(request[1])
		var pitch := float(request[2])
		var spec: Dictionary = sfx.get(id, {})
		var group := StringName(spec.get("group", id))
		var start := roundi(at * SAMPLE_RATE)
		var result := "started"
		var interval := roundi(float(spec.get("min_interval", 0.0)) * SAMPLE_RATE)
		var active: Array = []
		for voice: Array in voices:
			if StringName(voice[0]) == group and int(voice[2]) > start:
				active.append(voice)
		if spec.is_empty():
			result = "unknown"
		elif interval > 0 and last_start.has(group) and start - int(last_start[group]) < interval:
			result = "throttled"
		elif active.size() >= int(spec.get("max_voices", 4)):
			if bool(spec.get("steal", false)):
				var oldest: Array = active[0]
				for voice: Array in active:
					if int(voice[1]) < int(oldest[1]):
						oldest = voice
				oldest[2] = start
				(scheduled[int(oldest[3])] as Array)[5] = "cut by a newer voice of its group"
				result = "started (stole the oldest voice of its group)"
			else:
				result = "voice_limited"
		var gain_db := float(spec.get("volume_db", 0.0))
		events.append({"at": at, "id": String(id), "pitch": pitch, "gain_db": gain_db, "result": result})
		if not result.begins_with("started"):
			continue
		var rendered: PackedFloat32Array = _resample(bank.render_sfx(id), pitch)
		var gain := db_to_linear(gain_db)
		for index in range(rendered.size()):
			rendered[index] *= gain
		last_start[group] = start
		voices.append([group, start, start + rendered.size(), scheduled.size()])
		scheduled.append([start, rendered, id, pitch, gain_db, "played to the end"])
		ids[String(id)] = true
		gains_db[String(id)] = gain_db
		gains_linear[String(id)] = gain
	# Apply cut voices (a stolen voice ends at the newer start, with a short
	# fade so the audition shows the cut without adding an artificial click).
	var length := 0
	var cut_ends := {}
	for voice: Array in voices:
		cut_ends[int(voice[3])] = int(voice[2])
	for index in range(scheduled.size()):
		var item: Array = scheduled[index]
		var end_frame := mini(int(item[0]) + (item[1] as PackedFloat32Array).size(), int(cut_ends.get(index, 1 << 30)))
		length = maxi(length, end_frame)
	length += roundi(0.05 * SAMPLE_RATE)
	var mixed := PackedFloat32Array()
	mixed.resize(maxi(1, length))
	mixed.fill(0.0)
	for index in range(scheduled.size()):
		var item: Array = scheduled[index]
		var start_frame := int(item[0])
		var samples: PackedFloat32Array = item[1]
		var stop := mini(samples.size(), int(cut_ends.get(index, 1 << 30)) - start_frame)
		for offset in range(maxi(0, stop)):
			var fade := 1.0
			if stop < samples.size() and stop - offset <= STEAL_FADE_FRAMES:
				fade = float(stop - offset) / float(STEAL_FADE_FRAMES)
			mixed[start_frame + offset] += samples[offset] * fade
	var measured := _measure(mixed)
	var played_events: Array = []
	for index in range(scheduled.size()):
		var item: Array = scheduled[index]
		played_events.append({"at": float(item[0]) / SAMPLE_RATE, "id": String(item[2]), "pitch": float(item[3]),
			"gain_db": float(item[4]), "playback": String(item[5])})
	entry["sound_ids"] = ids.keys()
	entry["gains_db"] = gains_db
	entry["gains_linear"] = gains_linear
	entry["events"] = events
	entry["voices"] = played_events
	entry["frames"] = mixed.size()
	entry["duration_s"] = float(mixed.size()) / SAMPLE_RATE
	entry["peak"] = float(measured["peak"])
	entry["peak_dbfs"] = linear_to_db(maxf(float(measured["peak"]), 0.000001))
	var unknown := false
	for event: Dictionary in events:
		if String(event["result"]) == "unknown":
			unknown = true
	if unknown:
		failed += 1
		print("FAIL: %s requests an unknown sound" % file_name)
		entry["error"] = "unknown sound"
		return entry
	if not _validate(file_name, mixed, measured) or not _write(synth, folder, file_name, mixed):
		failed += 1
		entry["error"] = "render or write failed"
		return entry
	files += 1
	return entry


func _write_gdignore(folder: String) -> void:
	var marker := folder.path_join(".gdignore")
	if FileAccess.file_exists(marker):
		return
	var file := FileAccess.open(marker, FileAccess.WRITE)
	if file != null:
		file.store_string("")
		file.close()
