extends SceneTree

# ---------------------------------------------------------------------------
# ABOMINATION ESCALATION AUDIO AUDITION: renders the two new Grave Quake cues
# exactly as GameAudio caches them (SoundBank.render_sfx) and exports 16-bit
# mono 22,050 Hz WAV files for LISTENING by the coordinator/user, next to the
# existing boss cues they must stay distinct from. It is a fixture, not an
# approval: the numeric PCM checks (finite, non-silent, no clipping, the
# normalized peak, three audible drum pounds in the tell, envelope distance
# from the slam / Pursuer ring cues, shared boss voice groups and the routing
# limits against the sanitized escalation data) never replace a subjective
# listening judgement. Versioned, never exported; writes only into the
# git-ignored tests/output/abomination_escalation_audio/ folder (or
# -- --out=<absolute folder>) and drops a .gdignore there.
#
# FILES
#   one_shot_<id>.wav   each new cue alone at its mix gain (volume_db)
#   reference_<id>.wav  the existing boss cues it sits next to
#   mix_<name>.wav      deterministic fight moments through an offline copy of
#                       GameAudio's per-group min_interval throttle
#   manifest.json       every file, its ids, gains, duration, peak and events
#
# Run (from the project root, after a fresh import):
#   <godot_console.exe> --headless --path . --audio-driver Dummy \
#       --script res://tests/audio/abomination_escalation_audio.gd -- --out=<absolute folder>
# Prints "WROTE <path> ...", "MANIFEST <path>", "info: pcm ..." lines and
# "ABOMINATION ESCALATION AUDIO files=N failed=M checks=K"; exits 1 on any
# failure or when fewer than the expected files were written.
# ---------------------------------------------------------------------------

const Paths := preload("res://tests/support/test_paths.gd")
const BANK_PATH := "res://scripts/audio/sound_bank.gd"
const SYNTH_PATH := "res://scripts/audio/retro_synth.gd"
const ESCALATION_PATH := "res://data/bosses/dune_abomination_escalation.tres"
const SUBFOLDER := "abomination_escalation_audio"
const SAMPLE_RATE := 22050
const CLIP_LIMIT := 0.99
# ~10 ms of samples per envelope window.
const ENVELOPE_WINDOW := 220
const BOSS_GROUPS: Array[StringName] = [&"boss_alert", &"boss_body", &"boss_tell", &"boss_attack", &"boss_pulse",
	&"boss_hit", &"boss_death"]
const TELL := &"abomination_quake_tell"
const STRIKE := &"abomination_quake_strike"
const ONE_SHOTS: Array[StringName] = [TELL, STRIKE]
const REFERENCES: Array[StringName] = [&"boss_slam_windup", &"boss_slam", &"boss_roar", &"boss_pulse",
	&"pursuer_ring_tell", &"pursuer_ring_erupt"]
# [name, description, [[at seconds, sound id], ...]]
const MIXES := [
	["quake_full", "Grave Quake: the tell, then one strike per ring beat (1.4 / 1.9 / 2.4 s)",
		[[0.0, TELL], [1.4, STRIKE], [1.9, STRIKE], [2.4, STRIKE]]],
	["quake_after_slam", "A Plague Slam (windup + impact), then a Grave Quake: the two moves side by side",
		[[0.0, &"boss_slam_windup"], [1.1, &"boss_slam"], [1.15, &"boss_pulse"], [4.0, TELL], [5.4, STRIKE],
		[5.9, STRIKE], [6.4, STRIKE]]],
	["duplicate_strike", "Both arcs of one ring requesting a strike in the same frame: the group throttle drops the twin",
		[[0.0, TELL], [1.4, STRIKE], [1.4, STRIKE], [1.9, STRIKE]]],
	["quake_vs_pursuer_ring", "The Pursuer's Burial Ring next to the Grave Quake (they never share a fight)",
		[[0.0, &"pursuer_ring_tell"], [1.4, &"pursuer_ring_erupt"], [1.75, &"pursuer_ring_erupt"], [2.1, &"pursuer_ring_erupt"],
		[4.0, TELL], [5.4, STRIKE], [5.9, STRIKE], [6.4, STRIKE]]],
]

var failed := 0
var files := 0
var checks := 0


func _initialize() -> void:
	run.call_deferred()


func fail(message: String) -> void:
	failed += 1
	print("FAIL: ", message)


func check(value: bool, message: String) -> void:
	checks += 1
	if not value:
		fail(message)


func run() -> void:
	var bank = load(BANK_PATH)
	var synth = load(SYNTH_PATH)
	var constants: Dictionary = bank.get_script_constant_map()
	var sfx: Dictionary = constants.get("SFX", {})
	_check_routing(bank, sfx)
	_check_pcm(bank)
	var folder := Paths.output_dir(SUBFOLDER)
	_write_gdignore(folder)
	var entries: Array = []
	for id: StringName in ONE_SHOTS:
		entries.append(_export_single(bank, synth, sfx, folder, id, "one_shot"))
	for id: StringName in REFERENCES:
		entries.append(_export_single(bank, synth, sfx, folder, id, "reference"))
	for mix: Array in MIXES:
		entries.append(_export_mix(bank, synth, sfx, folder, mix))
	var manifest := {"generator": "tests/audio/abomination_escalation_audio.gd", "sample_rate": SAMPLE_RATE,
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
	print("ABOMINATION ESCALATION AUDIO files=%d failed=%d checks=%d" % [files, failed, checks])
	quit(0 if failed == 0 and files == expected else 1)


# ---------------------------------------------------------------- routing --

func _check_routing(bank: Variant, sfx: Dictionary) -> void:
	# Bounded event routing: both cues registered, gameplay cues in SHARED boss
	# groups with one voice; the strike throttle is shorter than the ring
	# stagger (every beat plays) and long enough to merge a same-frame twin.
	for id: StringName in ONE_SHOTS:
		var spec: Dictionary = sfx.get(id, {})
		check(not spec.is_empty() and bool(bank.has_sfx(id)), "%s is registered" % id)
		check(BOSS_GROUPS.has(StringName(spec.get("group", &""))) and int(spec.get("max_voices", 99)) == 1
			and bool(spec.get("gameplay", false)) and int(spec.get("priority", 0)) == 1,
			"%s: shared boss group, one voice, gameplay, priority 1" % id)
	check(StringName((sfx.get(TELL, {}) as Dictionary).get("group", &"")) == &"boss_tell", "the tell shares boss_tell")
	check(StringName((sfx.get(STRIKE, {}) as Dictionary).get("group", &"")) == &"boss_pulse", "the strike shares boss_pulse")
	var escalation_source: Resource = load(ESCALATION_PATH)
	check(escalation_source != null and escalation_source.has_method("sanitized"), "the escalation data loads")
	if escalation_source == null:
		return
	var tune: Resource = escalation_source.call("sanitized")
	var pattern: BossAttackPattern = tune.get("quake_pattern")
	check(pattern != null and pattern.telegraph_sound == TELL, "the quake pattern's tell is %s" % TELL)
	check(pattern != null and pattern.attack_sound == &"", "the quake pattern has NO attack cue (the rings speak, no double hit)")
	check(StringName(tune.get("quake_strike_sound")) == STRIKE, "the strike cue is the data's quake_strike_sound")
	var strike_interval := float((sfx.get(STRIKE, {}) as Dictionary).get("min_interval", 0.0))
	var stagger := float(tune.get("quake_stagger_seconds"))
	check(strike_interval >= 0.05 and strike_interval < stagger - 0.1,
		"strike throttle %.2f s < ring stagger %.2f s (three beats play, twins merge)" % [strike_interval, stagger])
	var tell_seconds := float((bank.render_sfx(TELL) as PackedFloat32Array).size()) / SAMPLE_RATE
	var warning := float(tune.get("quake_first_warning_seconds"))
	check(tell_seconds <= warning + 0.05 and tell_seconds >= warning * 0.6,
		"the tell (%.2f s) fills the %.2f s warning and ends by the first burst" % [tell_seconds, warning])


# -------------------------------------------------------------------- pcm --

func _check_pcm(bank: Variant) -> void:
	var tell: PackedFloat32Array = bank.render_sfx(TELL)
	var strike: PackedFloat32Array = bank.render_sfx(STRIKE)
	for item: Array in [[TELL, tell], [STRIKE, strike]]:
		var samples: PackedFloat32Array = item[1]
		var measured := _measure(samples)
		print("info: pcm %s frames=%d peak=%.4f rms=%.4f" % [String(item[0]), samples.size(), float(measured["peak"]),
			float(measured["rms"])])
		check(not samples.is_empty() and bool(measured["finite"]), "%s renders finite PCM" % item[0])
		check(float(measured["peak"]) > 0.3 and float(measured["peak"]) <= 0.8001, "%s is normalized to the bank peak" % item[0])
		check(float(measured["rms"]) > 0.03, "%s is clearly audible (rms %.3f)" % [item[0], float(measured["rms"])])
	# The three authored drum pounds (0.0 / 0.5 / 0.85 s) stand out of the
	# rumble between them: each pound window is louder than both gaps.
	var envelope := _envelope(tell)
	var gap_level := maxf(_window_mean(envelope, 0.30, 0.45), _window_mean(envelope, 0.72, 0.80))
	for start: float in [0.02, 0.52, 0.87]:
		var pound := _window_mean(envelope, start, start + 0.1)
		print("info: pcm %s pound@%.2f=%.4f gap=%.4f" % [String(TELL), start, pound, gap_level])
		check(pound > gap_level * 1.25, "the tell's drum pound at %.2f s stands out of the rumble (%.3f vs %.3f)"
			% [start, pound, gap_level])
	check(strike.size() < tell.size() and float(strike.size()) / SAMPLE_RATE <= 0.45,
		"a strike is short (%.2f s): three beats 0.5 s apart stay separate" % (float(strike.size()) / SAMPLE_RATE))
	for reference: StringName in [&"boss_slam_windup", &"pursuer_ring_tell"]:
		var correlation := _envelope_correlation(tell, bank.render_sfx(reference))
		print("info: pcm envelope correlation %s vs %s = %.3f" % [String(TELL), String(reference), correlation])
		check(correlation < 0.9, "the tell's envelope is distinct from %s (%.3f)" % [reference, correlation])
	for reference: StringName in [&"boss_slam", &"pursuer_ring_erupt", &"boss_pulse"]:
		var correlation := _envelope_correlation(strike, bank.render_sfx(reference))
		print("info: pcm envelope correlation %s vs %s = %.3f" % [String(STRIKE), String(reference), correlation])
		check(correlation < 0.97, "the strike's envelope is not a copy of %s (%.3f)" % [reference, correlation])
	var rerender: PackedFloat32Array = bank.render_sfx(TELL)
	check(rerender == tell, "the render is deterministic (identical PCM twice)")


func _measure(samples: PackedFloat32Array) -> Dictionary:
	var peak := 0.0
	var energy := 0.0
	var finite := true
	for sample in samples:
		if not is_finite(sample):
			finite = false
			continue
		peak = maxf(peak, absf(sample))
		energy += sample * sample
	var rms := sqrt(energy / float(maxi(samples.size(), 1)))
	return {"peak": peak, "finite": finite, "rms": rms}


func _envelope(samples: PackedFloat32Array) -> PackedFloat32Array:
	# ENVELOPE_WINDOW-sample (~10 ms) RMS windows.
	var result := PackedFloat32Array()
	var index := 0
	while index < samples.size():
		var energy := 0.0
		var count := 0
		for offset in range(ENVELOPE_WINDOW):
			if index + offset >= samples.size():
				break
			energy += samples[index + offset] * samples[index + offset]
			count += 1
		result.append(sqrt(energy / float(maxi(count, 1))))
		index += ENVELOPE_WINDOW
	return result


func _window_mean(envelope: PackedFloat32Array, from_seconds: float, to_seconds: float) -> float:
	var seconds_per_window := float(ENVELOPE_WINDOW) / float(SAMPLE_RATE)
	var first := clampi(int(from_seconds / seconds_per_window), 0, maxi(envelope.size() - 1, 0))
	var last := clampi(int(to_seconds / seconds_per_window), first, maxi(envelope.size() - 1, 0))
	var total := 0.0
	for index in range(first, last + 1):
		total += envelope[index]
	return total / float(last - first + 1)


func _envelope_correlation(a: PackedFloat32Array, b: PackedFloat32Array) -> float:
	# Pearson correlation of the 10 ms envelopes over the longer length
	# (the shorter one padded with silence): 1.0 = the same loudness shape.
	var ea := _envelope(a)
	var eb := _envelope(b)
	var size := maxi(ea.size(), eb.size())
	if size < 2:
		return 1.0
	var mean_a := 0.0
	var mean_b := 0.0
	for index in range(size):
		mean_a += ea[index] if index < ea.size() else 0.0
		mean_b += eb[index] if index < eb.size() else 0.0
	mean_a /= float(size)
	mean_b /= float(size)
	var covariance := 0.0
	var var_a := 0.0
	var var_b := 0.0
	for index in range(size):
		var da := (ea[index] if index < ea.size() else 0.0) - mean_a
		var db := (eb[index] if index < eb.size() else 0.0) - mean_b
		covariance += da * db
		var_a += da * da
		var_b += db * db
	if var_a <= 0.0 or var_b <= 0.0:
		return 1.0
	return covariance / sqrt(var_a * var_b)


# ---------------------------------------------------------------- exports --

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
	var throttled := 0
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
			throttled += 1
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
	# Routing expectations per mix (offline copy of the group throttle).
	if String(mix[0]) == "duplicate_strike":
		check(throttled == 1, "duplicate_strike: the same-frame twin strike is throttled (%d)" % throttled)
	elif String(mix[0]) == "quake_full":
		check(throttled == 0, "quake_full: every ring beat plays (%d throttled)" % throttled)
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
