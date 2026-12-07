extends SceneTree

# ---------------------------------------------------------------------------
# ULTIMATE PLAYTEST AUDITION: exports the Ultimate cues of the 2026-12-07
# rework as native 16-bit mono 22,050 Hz WAV files for LISTENING by the
# coordinator/user. A fixture, not an approval: the numeric checks here
# (finite, non-silent, no clipping) never replace a subjective judgement.
# Versioned, never exported; it writes only into the git-ignored
# tests/output/ultimate_playtest_audio/ folder (or -- --out=<absolute
# folder>) and drops a .gdignore there. Same rendering and offline
# group-rule mixing as tests/audio/character_skill_audio_audition.gd: every
# sound is rendered by SoundBank/RetroSynth exactly as GameAudio caches it,
# scaled by its configured volume_db; mixes apply GameAudio's min_interval /
# max_voices / steal rules (pitch jitter, the SFX bus level and its limiter
# are not applied).
#
# FILES
#   one_shot_<id>.wav   the Dragon Breath ammunition report, the death
#                       burst, the ignition crackle and the six cast cues
#   reference_<id>.wav  the normal shotgun blast and pump it replaces/meets
#   mix_<name>.wav      representative moments: a normal trigger vs a Dragon
#                       Breath trigger, a Dragon Breath window (cast, three
#                       triggers with pump, crackles, death bursts, the normal
#                       report back after the window), a rapid-fire voice
#                       test, and the Sun Lance / Gravity Core / Crossfire
#                       casts over weapon fire
#   manifest.json       per file: ids, gains, duration, peak/dBFS and, for
#                       mixes, every event with its group-rule result
#
# Run (from the project root, after a fresh import):
#   <godot_console.exe> --headless --path . --audio-driver Dummy \
#       --script res://tests/audio/ultimate_playtest_audition.gd [-- --out=<absolute folder>]
# Prints "WROTE <path> ...", "MANIFEST <path>" and
# "ULTIMATE PLAYTEST AUDITION files=N failed=M"; exits 1 on any failure.
# ---------------------------------------------------------------------------

const Paths := preload("res://tests/support/test_paths.gd")
const BANK_PATH := "res://scripts/audio/sound_bank.gd"
const SYNTH_PATH := "res://scripts/audio/retro_synth.gd"
const SUBFOLDER := "ultimate_playtest_audio"
const SAMPLE_RATE := 22050
const CLIP_LIMIT := 0.99
const STEAL_FADE_FRAMES := 44
const ONE_SHOTS: Array[StringName] = [&"ultimate_dragon_shot", &"ultimate_burn_burst", &"ultimate_burn",
	&"ultimate_dragon_breath", &"ultimate_sun_lance", &"ultimate_gravity_core", &"ultimate_crossfire",
	&"ultimate_titan_scythe", &"ultimate_last_harvest"]
const REFERENCES: Array[StringName] = [&"shotgun_blast", &"shotgun_pump"]
# Each mix: [name, description, [[at seconds, sound id, pitch], ...]].
const MIXES := [
	["normal_vs_dragon_trigger", "One ordinary shotgun trigger + pump, then one Dragon Breath trigger + pump (the report REPLACES the blast)",
		[[0.0, &"shotgun_blast", 1.0], [0.38, &"shotgun_pump", 1.0], [1.2, &"ultimate_dragon_shot", 1.0],
		[1.58, &"shotgun_pump", 1.0]]],
	["dragon_window", "Dragon Breath cast, three triggers at the base cadence with pumps, ignition crackles (one throttled), two death bursts (one throttled), the window ends and the next trigger is the normal blast again",
		[[0.0, &"ultimate_dragon_breath", 1.0], [0.7, &"ultimate_dragon_shot", 1.0], [0.74, &"ultimate_burn", 1.0],
		[0.8, &"ultimate_burn", 1.0], [1.08, &"shotgun_pump", 1.0], [1.55, &"ultimate_dragon_shot", 1.0],
		[1.6, &"ultimate_burn_burst", 1.0], [1.7, &"ultimate_burn_burst", 1.0], [1.93, &"shotgun_pump", 1.0],
		[2.4, &"ultimate_dragon_shot", 1.0], [2.45, &"ultimate_burn", 1.0], [2.78, &"shotgun_pump", 1.0],
		[3.4, &"shotgun_blast", 1.0], [3.78, &"shotgun_pump", 1.0]]],
	["dragon_rapid_voices", "Six Dragon Breath reports 0.05 s apart: the shotgun group keeps at most two voices (older ones are cut)",
		[[0.0, &"ultimate_dragon_shot", 1.0], [0.05, &"ultimate_dragon_shot", 1.0], [0.1, &"ultimate_dragon_shot", 1.0],
		[0.15, &"ultimate_dragon_shot", 1.0], [0.2, &"ultimate_dragon_shot", 1.0], [0.25, &"ultimate_dragon_shot", 1.0]]],
	["hot_barrel_dragon", "A Hot Barrel trigger inside the window keeps its lower pitch on the ONE incendiary report",
		[[0.0, &"ultimate_dragon_shot", 1.0], [0.9, &"ultimate_dragon_shot", 0.78]]],
	["casts_over_fire", "Sun Lance cast over pistol fire, Gravity Core cast, Crossfire cast over shotgun fire",
		[[0.0, &"gun_shot", 1.0], [0.1, &"ultimate_sun_lance", 1.0], [0.35, &"gun_shot", 1.0], [0.7, &"gun_shot", 1.0],
		[1.4, &"ultimate_gravity_core", 1.0], [2.4, &"ultimate_crossfire", 1.0], [2.45, &"shotgun_blast", 1.0],
		[2.83, &"shotgun_pump", 1.0]]],
]

var failed := 0
var files := 0
var expected_files := 0


func _initialize() -> void:
	run.call_deferred()


func run() -> void:
	var bank: Variant = load(BANK_PATH)
	var synth: Variant = load(SYNTH_PATH)
	var constants: Dictionary = (bank as Script).get_script_constant_map()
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
		"generator": "tests/audio/ultimate_playtest_audition.gd",
		"sample_rate": SAMPLE_RATE, "format": "16-bit PCM mono WAV",
		"notes": [
			"one_shot = an ISOLATED cue at its configured mix gain (volume_db); reference = an existing cue at its gain; mix = a deterministic representative moment.",
			"Mixes apply GameAudio's group min_interval / max_voices / steal rules offline; pitch jitter, the SFX bus level and the SFX bus limiter are NOT applied.",
			"ultimate_dragon_shot REPLACES shotgun_blast for every trigger in the Dragon Breath window (Player SHOT STYLE); it is never layered.",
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
	print("ULTIMATE PLAYTEST AUDITION files=%d failed=%d" % [files, failed])
	quit(0 if failed == 0 and files == expected_files else 1)


func _gain_db(sfx: Dictionary, id: StringName) -> float:
	var spec: Dictionary = sfx.get(id, {})
	return float(spec.get("volume_db", 0.0))


func _resample(source: PackedFloat32Array, pitch: float) -> PackedFloat32Array:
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
		result[index] = lerpf(source[left], source[right], position - float(left))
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
	var mix_name := String(mix[0])
	var file_name := "mix_%s.wav" % mix_name
	var requests: Array = mix[2]
	var entry := {"file": file_name, "kind": "mix", "description": String(mix[1])}
	var voices: Array = []        # [group, start_frame, end_frame, index into scheduled]
	var last_start := {}          # group -> start frame
	var scheduled: Array = []     # [start_frame, samples, id, pitch, gain_db, result]
	var events: Array = []
	var ids := {}
	var gains_db := {}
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
	var played: Array = []
	for index in range(scheduled.size()):
		var item: Array = scheduled[index]
		played.append({"at": float(item[0]) / SAMPLE_RATE, "id": String(item[2]), "pitch": float(item[3]),
			"gain_db": float(item[4]), "playback": String(item[5])})
	entry["sound_ids"] = ids.keys()
	entry["gains_db"] = gains_db
	entry["events"] = events
	entry["voices"] = played
	entry["frames"] = mixed.size()
	entry["duration_s"] = float(mixed.size()) / SAMPLE_RATE
	entry["peak"] = float(measured["peak"])
	entry["peak_dbfs"] = linear_to_db(maxf(float(measured["peak"]), 0.000001))
	for event: Dictionary in events:
		if String(event["result"]) == "unknown":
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
