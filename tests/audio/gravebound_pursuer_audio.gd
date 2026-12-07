extends SceneTree

# ---------------------------------------------------------------------------
# GRAVEBOUND PURSUER AUDIO AUDITION: renders every new pursuer_* cue exactly
# as GameAudio caches it and exports 16-bit mono 22,050 Hz WAV files for
# LISTENING by the coordinator/user. It is a fixture, not an approval: the
# numeric checks (finite, non-silent, no clipping, normalized peak, shared
# boss voice groups and limits) never replace a subjective listening judgement.
# Versioned, never exported; writes only into the git-ignored
# tests/output/gravebound_pursuer_audio/ folder (or -- --out=<absolute folder>)
# and drops a .gdignore there.
#
# FILES
#   one_shot_<id>.wav   each pursuer_* cue alone at its mix gain (volume_db)
#   reference_<id>.wav  the existing boss cues it sits next to (the
#                       Abomination's warning/slam/death, the Saint's warning)
#   mix_<name>.wav      a short deterministic fight moment through an offline
#                       copy of GameAudio's per-group min_interval throttle
#                       (throttled requests are dropped; voice stealing is
#                       not simulated, so same-group voices may overlap)
#   manifest.json       every file, its ids, gains, duration and peak
#
# Run (from the project root, after a fresh import):
#   <godot_console.exe> --headless --path . --audio-driver Dummy \
#       --script res://tests/audio/gravebound_pursuer_audio.gd [-- --out=<absolute folder>]
# Prints "WROTE <path> ...", "MANIFEST <path>" and
# "GRAVEBOUND PURSUER AUDIO files=N failed=M checks=K"; exits 1 on any
# failure or when fewer than the expected files were written.
# ---------------------------------------------------------------------------

const Paths := preload("res://tests/support/test_paths.gd")
const BANK_PATH := "res://scripts/audio/sound_bank.gd"
const SYNTH_PATH := "res://scripts/audio/retro_synth.gd"
const SUBFOLDER := "gravebound_pursuer_audio"
const SAMPLE_RATE := 22050
const CLIP_LIMIT := 0.99
const BOSS_GROUPS: Array[StringName] = [&"boss_alert", &"boss_body", &"boss_tell", &"boss_attack", &"boss_pulse",
	&"boss_hit", &"boss_death"]
const ONE_SHOTS: Array[StringName] = [&"pursuer_warning", &"pursuer_emerge", &"pursuer_burrow", &"pursuer_cleave_tell",
	&"pursuer_cleave", &"pursuer_furrow_tell", &"pursuer_furrow_erupt", &"pursuer_ring_tell", &"pursuer_ring_erupt",
	&"pursuer_phase2", &"pursuer_death"]
const REFERENCES: Array[StringName] = [&"boss_warning", &"boss_slam", &"boss_death", &"saint_warning"]
# [name, description, [[at seconds, sound id], ...]]
const MIXES := [
	["arrival_cleave", "Arrival warning, emergence, a cleave windup and the blade sweep",
		[[0.0, &"pursuer_warning"], [2.4, &"pursuer_emerge"], [4.2, &"pursuer_cleave_tell"], [5.4, &"pursuer_cleave"]]],
	["furrow_stagger", "Furrow warning then five staggered eruptions 0.15 s apart (one throttled by the group rule)",
		[[0.0, &"pursuer_furrow_tell"], [1.3, &"pursuer_furrow_erupt"], [1.45, &"pursuer_furrow_erupt"],
		[1.5, &"pursuer_furrow_erupt"], [1.6, &"pursuer_furrow_erupt"], [1.75, &"pursuer_furrow_erupt"]]],
	["ring_phase2_death", "Ring warning, three ring beats, the phase-2 raise, then the death",
		[[0.0, &"pursuer_ring_tell"], [1.4, &"pursuer_ring_erupt"], [1.75, &"pursuer_ring_erupt"], [2.1, &"pursuer_ring_erupt"],
		[3.0, &"pursuer_phase2"], [4.5, &"pursuer_death"]]],
]

var failed := 0
var files := 0
var checks := 0


func _initialize() -> void:
	run.call_deferred()


func fail(message: String) -> void:
	failed += 1
	print("FAIL: ", message)


func run() -> void:
	var bank = load(BANK_PATH)
	var synth = load(SYNTH_PATH)
	var constants: Dictionary = bank.get_script_constant_map()
	var sfx: Dictionary = constants.get("SFX", {})
	var music_ok: bool = bool(bank.has_music(&"boss_battle"))
	checks += 1
	if not music_ok:
		fail("the reused boss music cue is missing")
	# Every pursuer_* cue is registered, uses a shared boss group and its
	# voice limits, and is a gameplay SFX (cut on pause/Restart/Title).
	var found := 0
	for id: Variant in sfx.keys():
		if String(id).begins_with("pursuer_"):
			found += 1
	checks += 1
	if found != ONE_SHOTS.size():
		fail("expected %d pursuer_* cues, found %d" % [ONE_SHOTS.size(), found])
	for id: StringName in ONE_SHOTS:
		var spec: Dictionary = sfx.get(id, {})
		checks += 1
		if spec.is_empty() or not BOSS_GROUPS.has(StringName(spec.get("group", &""))) or not bool(spec.get("gameplay", false)) \
				or int(spec.get("max_voices", 99)) > 2:
			fail("%s must use a shared boss group, a bounded voice count and be a gameplay cue" % id)
	for definition_path in ["res://data/bosses/gravebound_pursuer.tres", "res://data/enemies/gravebound_pursuer.tres"]:
		var resource: Resource = load(definition_path)
		for property in ["warning_sound", "emerge_sound", "burrow_sound", "death_sound"]:
			if property in resource:
				checks += 1
				var cue := StringName(resource.get(property))
				if cue != &"" and not bool(bank.has_sfx(cue)):
					fail("%s.%s names an unknown cue %s" % [definition_path, property, cue])
	var folder := Paths.output_dir(SUBFOLDER)
	_write_gdignore(folder)
	var entries: Array = []
	for id: StringName in ONE_SHOTS:
		entries.append(_export_single(bank, synth, sfx, folder, id, "one_shot"))
	for id: StringName in REFERENCES:
		entries.append(_export_single(bank, synth, sfx, folder, id, "reference"))
	for mix: Array in MIXES:
		entries.append(_export_mix(bank, synth, sfx, folder, mix))
	var manifest := {"generator": "tests/audio/gravebound_pursuer_audio.gd", "sample_rate": SAMPLE_RATE,
		"format": "16-bit PCM mono WAV", "notes": [
			"one_shot = an isolated new cue at its mix gain; reference = an existing boss cue; mix = a deterministic fight moment.",
			"Mixes apply GameAudio's group min_interval throttle offline (voices of one group may overlap here where the game would steal the older one); pitch jitter and the bus limiter are not applied.",
			"Numeric checks are not a subjective listening approval."],
		"files": entries}
	var manifest_path := folder.path_join("manifest.json")
	var handle := FileAccess.open(manifest_path, FileAccess.WRITE)
	if handle == null:
		fail("could not write " + manifest_path)
	else:
		handle.store_string(JSON.stringify(manifest, "  "))
		handle.close()
		print("MANIFEST ", manifest_path)
	var expected := ONE_SHOTS.size() + REFERENCES.size() + MIXES.size()
	if files < expected:
		fail("only %d of %d files were written" % [files, expected])
	print("GRAVEBOUND PURSUER AUDIO files=%d failed=%d checks=%d" % [files, failed, checks])
	quit(0 if failed == 0 and files == expected else 1)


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
		fail("could not write %s (error %d)" % [path, error])
		return false
	print("WROTE ", path, " seconds=%.3f frames=%d" % [float(samples.size()) / SAMPLE_RATE, samples.size()])
	return true


func _export_single(bank: Variant, synth: Variant, sfx: Dictionary, folder: String, id: StringName, kind: String) -> Dictionary:
	var file_name := "%s_%s.wav" % [kind, String(id)]
	var spec: Dictionary = sfx.get(id, {})
	var gain := db_to_linear(float(spec.get("volume_db", 0.0)))
	var entry := {"file": file_name, "kind": kind, "sound_ids": [String(id)], "gain_db": float(spec.get("volume_db", 0.0)),
		"group": String(spec.get("group", ""))}
	checks += 1
	if not bool(bank.has_sfx(id)):
		fail("unknown sound " + String(id))
		entry["error"] = "unknown sound"
		return entry
	var samples: PackedFloat32Array = bank.render_sfx(id)
	var raw := _measure(samples)
	checks += 1
	if float(raw["peak"]) > 0.8001 or float(raw["peak"]) <= 0.0 or not bool(raw["finite"]):
		fail("%s: raw render peak %.4f (expected (0, 0.8])" % [id, float(raw["peak"])])
	for index in range(samples.size()):
		samples[index] *= gain
	var measured := _measure(samples)
	entry["frames"] = samples.size()
	entry["duration_s"] = float(samples.size()) / SAMPLE_RATE
	entry["peak"] = float(measured["peak"])
	checks += 1
	if samples.is_empty() or float(measured["peak"]) >= CLIP_LIMIT or not _write(synth, folder, file_name, samples):
		fail("%s: render/write failed" % file_name)
		entry["error"] = "render or write failed"
		return entry
	files += 1
	return entry


func _export_mix(bank: Variant, synth: Variant, sfx: Dictionary, folder: String, mix: Array) -> Dictionary:
	var file_name := "mix_%s.wav" % String(mix[0])
	var entry := {"file": file_name, "kind": "mix", "description": String(mix[1])}
	var last_start := {}
	var events: Array = []
	var scheduled: Array = []
	var length := 0
	for request: Array in mix[2]:
		var id := StringName(request[1])
		var spec: Dictionary = sfx.get(id, {})
		var group := StringName(spec.get("group", id))
		var start := roundi(float(request[0]) * SAMPLE_RATE)
		var interval := roundi(float(spec.get("min_interval", 0.0)) * SAMPLE_RATE)
		var result := "started"
		if spec.is_empty():
			result = "unknown"
		elif interval > 0 and last_start.has(group) and start - int(last_start[group]) < interval:
			result = "throttled"
		events.append({"at": float(request[0]), "id": String(id), "result": result})
		if result != "started":
			continue
		last_start[group] = start
		var rendered: PackedFloat32Array = bank.render_sfx(id)
		var gain := db_to_linear(float(spec.get("volume_db", 0.0)))
		for index in range(rendered.size()):
			rendered[index] *= gain
		scheduled.append([start, rendered])
		length = maxi(length, start + rendered.size())
	var mixed := PackedFloat32Array()
	mixed.resize(maxi(1, length + roundi(0.05 * SAMPLE_RATE)))
	mixed.fill(0.0)
	for item: Array in scheduled:
		var samples: PackedFloat32Array = item[1]
		for offset in range(samples.size()):
			mixed[int(item[0]) + offset] += samples[offset]
	var measured := _measure(mixed)
	entry["events"] = events
	entry["frames"] = mixed.size()
	entry["peak"] = float(measured["peak"])
	checks += 1
	for event: Dictionary in events:
		if String(event["result"]) == "unknown":
			fail("%s requests an unknown sound" % file_name)
			entry["error"] = "unknown sound"
			return entry
	if float(measured["peak"]) >= CLIP_LIMIT or not bool(measured["finite"]) or not _write(synth, folder, file_name, mixed):
		fail("%s: clips or could not be written (peak %.3f)" % [file_name, float(measured["peak"])])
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
