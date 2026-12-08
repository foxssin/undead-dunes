extends SceneTree

# ---------------------------------------------------------------------------
# LAVA COLUMNS + POISON BUBBLES audio: numeric PCM checks of the reworked
# synth cues and audition WAVs for the coordinator/user. A numeric pass is NOT
# a listening approval.
#
#   routing   the six cues keep their groups, voices, throttles, priorities
#             and stealing (puddle_bubble is decorative: steal_pool false);
#             the shipped data still routes them: the boss plays boss_slam_
#             windup / boss_slam, the boss_slam HAZARD has no cue (no double
#             hit), each boss_pulse hazard requests boss_pulse, the Bloated
#             puddle hisses / bubbles every 1.6 s within 14 m
#   pcm       finite, normalized peak, audible RMS, length bounds (the windup
#             ends before the 1.1 s eruption, the pulse is far shorter than
#             the slam), the slam starts on its crack, the windup rises, the
#             pulse carries less sub-bass than the slam, the bubble's two
#             bloops sit at HazardPixelView.FEATURED_POP_SECONDS, renders are
#             deterministic, render time is reported
#   throttle  the REAL GameAudio.play_sfx(): six same-frame boss_pulse
#             requests start ONE voice, a second puddle_bubble inside 0.8 s
#             is refused (return value false = no featured pop either)
#   export    one_shot_<id>.wav per cue at its mix gain, and two mixes through
#             an offline copy of GameAudio's per-group throttle/voice limits:
#               mix_slam_centre_and_pulses   windup, eruption, six pulses
#               mix_six_puddles_under_shots  six Bloated deaths, hisses, the
#                                            1.6 s ambient bubble, gun shots
#             manifest.json lists files, gains, peaks and every request with
#             its result. OFFLINE LIMITS: no pitch jitter, no 16-voice global
#             pool, no bus limiter (a mix whose sum would exceed -1 dBFS is
#             scaled down and the applied gain is recorded).
#
#   <godot_console.exe> --headless --path . --audio-driver Dummy \
#       --script res://tests/audio/lava_poison_pixel_audio.gd [-- --out=<absolute folder>]
# Writes into tests/output/lava_poison_pixel_audio/ (git-ignored, gets a
# .gdignore) unless --out is given. Prints "WROTE ...", "info: ..." and
# "LAVA POISON PIXEL AUDIO files=N CHECKS=K FAILURES=M"; exits 1 on any failure.
# ---------------------------------------------------------------------------

const Paths := preload("res://tests/support/test_paths.gd")
const BANK_PATH := "res://scripts/audio/sound_bank.gd"
const SYNTH_PATH := "res://scripts/audio/retro_synth.gd"
const VIEW_PATH := "res://scripts/hazards/hazard_pixel_view.gd"
const FIELD_PATH := "res://scripts/hazards/hazard_field.gd"
const SLAM_PATH := "res://data/hazards/boss_slam.tres"
const PULSE_PATH := "res://data/hazards/boss_pulse.tres"
const BOSS_PATH := "res://data/bosses/dune_abomination.tres"
const BLOATED_PATH := "res://data/enemies/bloated.tres"
const SUBFOLDER := "lava_poison_pixel_audio"
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
const SAMPLE_RATE := 22050
const WINDOW := 220
const OUTPUT_CEILING := 0.891
# id -> [group, max_voices, min_interval, steal, priority] (the shipped routing,
# unchanged by this pass).
const ROUTING := {
	&"boss_slam_windup": [&"boss_tell", 1, 0.3, true, 1],
	&"boss_slam": [&"boss_attack", 2, 0.1, true, 1],
	&"boss_pulse": [&"boss_pulse", 1, 0.15, false, 1],
	&"puddle_hiss": [&"hazard", 2, 0.15, false, 0],
	&"puddle_bubble": [&"hazard_ambient", 1, 0.8, false, 0],
	&"bloated_death": [&"enemy_death", 3, 0.03, false, 0],
}
const MIXES := [
	["slam_centre_and_pulses", "Plague Slam: windup, centre eruption at 1.1 s, six pulse discs at 1.7 s (one voice)",
		[[0.0, &"boss_slam_windup"], [1.1, &"boss_slam"], [1.7, &"boss_pulse"], [1.7, &"boss_pulse"], [1.7, &"boss_pulse"],
		[1.7, &"boss_pulse"], [1.7, &"boss_pulse"], [1.7, &"boss_pulse"]]],
	["six_puddles_under_shots", "Six Bloated deaths, their puddles turning active 0.6 s later, the field's 1.6 s ambient bubble, pistol fire every 0.2 s",
		[]],
]

var checks := 0
var failures := 0
var files := 0
var section := ""
var bank: GDScript
var synth: GDScript
var ga: Node


func check(value: bool, label: String) -> void:
	checks += 1
	if not value:
		failures += 1
		print("FAIL: [", section, "] ", label)


func _initialize() -> void:
	_run_suite.call_deferred()


func _run_suite() -> void:
	ga = root.get_node("GameAudio")
	var gi: Node = root.get_node("GameInput")
	var gl: Node = root.get_node("GameLocale")
	var gp: Node = root.get_node("GameProgress")
	var stamps := _file_stamps()
	gi.begin_debug_lease()
	gl.begin_debug_lease()
	ga.debug_persistence_leases += 1
	gp.begin_debug_lease()
	bank = load(BANK_PATH)
	synth = load(SYNTH_PATH)
	var sfx: Dictionary = bank.get_script_constant_map().get("SFX", {})
	_test_routing(sfx)
	_test_pcm()
	_test_throttle()
	_export(sfx)
	ga.stop_all_sfx()
	ga.reset_stats()
	gp.end_debug_lease()
	ga.debug_persistence_leases = maxi(0, int(ga.debug_persistence_leases) - 1)
	gl.end_debug_lease()
	gi.end_debug_lease()
	await create_timer(0.25, true, false, true).timeout
	section = "teardown"
	check(_file_stamps() == stamps, "the real input/locale/audio/progress files are byte-identical (SHA-256)")
	print("LAVA POISON PIXEL AUDIO files=%d CHECKS=%d FAILURES=%d" % [files, checks, failures])
	quit(0 if failures == 0 and files == ROUTING.size() + MIXES.size() else 1)


func _file_stamps() -> Dictionary:
	var result := {}
	for path: String in PERSISTED:
		result[path] = FileAccess.get_sha256(path) if FileAccess.file_exists(path) else "missing"
	return result


# ---------------------------------------------------------------- routing --

func _test_routing(sfx: Dictionary) -> void:
	section = "routing"
	for id: StringName in ROUTING:
		var spec: Dictionary = sfx.get(id, {})
		var want: Array = ROUTING[id]
		check(not spec.is_empty() and StringName(spec.get("group", &"")) == StringName(want[0])
			and int(spec.get("max_voices", -1)) == int(want[1]) and is_equal_approx(float(spec.get("min_interval", -1.0)), float(want[2]))
			and bool(spec.get("steal", false)) == bool(want[3]) and int(spec.get("priority", -1)) == int(want[4])
			and bool(spec.get("gameplay", false)), "%s keeps its group / voices / throttle / stealing / priority" % id)
		var layers: Array = spec.get("layers", [])
		var kinds := {}
		for layer: Dictionary in layers:
			kinds[String(layer.get("wave", "pulse"))] = true
		check(layers.size() >= 2 and layers.size() <= 8 and kinds.has("noise"), "%s: 2..8 original synth layers with noise" % id)
	check(not bool((sfx[&"puddle_bubble"] as Dictionary).get("steal_pool", true)),
		"puddle_bubble is decorative: it never steals a busy voice")
	for id: StringName in [&"boss_slam_windup", &"boss_slam", &"boss_pulse", &"puddle_hiss"]:
		check(bool((sfx[id] as Dictionary).get("steal_pool", true)), "%s keeps normal pool behaviour" % id)
	var slam := load(SLAM_PATH) as HazardDefinition
	var pulse := load(PULSE_PATH) as HazardDefinition
	check(slam.activation_sound == &"" and slam.ambient_sound == &"", "the boss_slam hazard has NO cue (the boss owns boss_slam)")
	check(pulse.activation_sound == &"boss_pulse" and pulse.ambient_sound == &"", "each pulse hazard requests boss_pulse (grouped)")
	var slam_pattern: BossAttackPattern = null
	for pattern: BossAttackPattern in (load(BOSS_PATH) as BossDefinition).patterns:
		if pattern.id == &"boss_slam":
			slam_pattern = pattern.sanitized()
	check(slam_pattern != null and slam_pattern.telegraph_sound == &"boss_slam_windup" and slam_pattern.attack_sound == &"boss_slam"
		and slam_pattern.pulse_count == 6, "the Plague Slam pattern: windup + ONE slam cue, six pulses")
	var bloated := load(BLOATED_PATH) as EnemyDefinition
	var puddle := bloated.death_hazard.sanitized()
	check(bloated.death_sound == &"bloated_death" and puddle.activation_sound == &"puddle_hiss"
		and puddle.ambient_sound == &"puddle_bubble" and is_equal_approx(puddle.ambient_interval, 1.6),
		"the Bloated puddle: death burst, hiss on activation, bubble every 1.6 s")
	var field_constants := (load(FIELD_PATH) as GDScript).get_script_constant_map()
	check(is_equal_approx(float(field_constants.get("AMBIENT_RANGE", 0.0)), 14.0), "the ambient range stays 14 m")


# -------------------------------------------------------------------- pcm --

func _test_pcm() -> void:
	section = "pcm"
	var renders := {}
	var started := Time.get_ticks_usec()
	for id: StringName in ROUTING:
		renders[id] = bank.render_sfx(id)
	print("info: render time of the six cues %.1f ms" % (float(Time.get_ticks_usec() - started) / 1000.0))
	var total := 0
	for id: StringName in ROUTING:
		var samples: PackedFloat32Array = renders[id]
		var measured := _measure(samples)
		total += samples.size()
		print("info: pcm %s seconds=%.3f peak=%.4f rms=%.4f" % [String(id), float(samples.size()) / SAMPLE_RATE,
			float(measured["peak"]), float(measured["rms"])])
		check(not samples.is_empty() and bool(measured["finite"]), "%s renders finite PCM" % id)
		check(float(measured["peak"]) > 0.3 and float(measured["peak"]) <= 0.8001, "%s is normalized to the bank peak" % id)
		check(float(measured["rms"]) > 0.02, "%s is audible (rms %.3f)" % [id, float(measured["rms"])])
	check(float(total) / SAMPLE_RATE < 4.0, "bounded startup work: %.2f s of PCM for the six cues" % (float(total) / SAMPLE_RATE))
	var windup: PackedFloat32Array = renders[&"boss_slam_windup"]
	var slam: PackedFloat32Array = renders[&"boss_slam"]
	var pulse: PackedFloat32Array = renders[&"boss_pulse"]
	var hiss: PackedFloat32Array = renders[&"puddle_hiss"]
	var bubble: PackedFloat32Array = renders[&"puddle_bubble"]
	var warning := (load(SLAM_PATH) as HazardDefinition).warning_seconds
	var windup_seconds := float(windup.size()) / SAMPLE_RATE
	check(windup_seconds <= warning - 0.05 and windup_seconds >= warning * 0.6,
		"the windup (%.2f s) fills the %.2f s warning and ends before the eruption" % [windup_seconds, warning])
	var windup_env := _envelope(windup)
	check(_window_mean(windup_env, windup_seconds - 0.35, windup_seconds - 0.05) > _window_mean(windup_env, 0.0, 0.3) * 1.5,
		"the windup rumble rises towards the eruption")
	check(float(slam.size()) / SAMPLE_RATE <= 1.2, "the slam eruption is at most 1.2 s")
	var slam_env := _envelope(slam)
	check(_window_mean(slam_env, 0.0, 0.03) > 0.1, "the slam starts ON its crust crack (no slow fade-in)")
	check(float(pulse.size()) <= float(slam.size()) * 0.45 and float(pulse.size()) / SAMPLE_RATE <= 0.4,
		"a pulse is far shorter than the slam (%.2f s)" % (float(pulse.size()) / SAMPLE_RATE))
	var slam_low := _low_share(slam)
	var pulse_low := _low_share(pulse)
	print("info: pcm sub-150 Hz energy share slam=%.3f pulse=%.3f" % [slam_low, pulse_low])
	check(pulse_low < slam_low * 0.8, "the pulse is lighter: less sub-bass than the slam (no six-fold bass)")
	check(float(hiss.size()) / SAMPLE_RATE <= 0.6 and float(bubble.size()) / SAMPLE_RATE <= 0.4, "hiss and bubble are short")
	var pops: Array = (load(VIEW_PATH) as GDScript).get_script_constant_map().get("FEATURED_POP_SECONDS", [])
	var bubble_env := _envelope(bubble)
	var gap := _window_mean(bubble_env, 0.095, 0.145)
	var aligned := pops.size() == 2
	for at: Variant in pops:
		var level := _window_mean(bubble_env, float(at), float(at) + 0.05)
		print("info: pcm puddle_bubble bloop@%.2f=%.4f gap=%.4f" % [float(at), level, gap])
		aligned = aligned and level > gap * 1.3
	check(aligned, "the two bloops sit at the visual pop offsets %s" % str(pops))
	check(bank.render_sfx(&"boss_slam") == slam, "the render is deterministic")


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
	return {"peak": peak, "finite": finite, "rms": sqrt(energy / float(maxi(samples.size(), 1)))}


func _envelope(samples: PackedFloat32Array) -> PackedFloat32Array:
	var result := PackedFloat32Array()
	var index := 0
	while index < samples.size():
		var energy := 0.0
		var count := 0
		for offset in range(WINDOW):
			if index + offset >= samples.size():
				break
			energy += samples[index + offset] * samples[index + offset]
			count += 1
		result.append(sqrt(energy / float(maxi(count, 1))))
		index += WINDOW
	return result


func _window_mean(envelope: PackedFloat32Array, from_seconds: float, to_seconds: float) -> float:
	var per_window := float(WINDOW) / float(SAMPLE_RATE)
	var first := clampi(int(from_seconds / per_window), 0, maxi(envelope.size() - 1, 0))
	var last := clampi(int(to_seconds / per_window), first, maxi(envelope.size() - 1, 0))
	var total := 0.0
	for index in range(first, last + 1):
		total += envelope[index]
	return total / float(last - first + 1)


func _low_share(samples: PackedFloat32Array) -> float:
	# Energy below ~150 Hz (one-pole low-pass) relative to the whole cue.
	var alpha := 1.0 - exp(-TAU * 150.0 / float(SAMPLE_RATE))
	var low := 0.0
	var low_energy := 0.0
	var energy := 0.0
	for sample in samples:
		low += alpha * (sample - low)
		low_energy += low * low
		energy += sample * sample
	return low_energy / maxf(energy, 0.000001)


# --------------------------------------------------------------- throttle --

func _test_throttle() -> void:
	section = "throttle"
	ga.stop_all_sfx()
	ga.reset_stats()
	var started := 0
	for index in range(6):
		if bool(ga.play_sfx(&"boss_pulse")):
			started += 1
	check(started == 1 and int(ga.stats["throttled"]) == 5, "six same-frame pulses start ONE real voice (%d)" % started)
	var first := bool(ga.play_sfx(&"puddle_bubble"))
	var second := bool(ga.play_sfx(&"puddle_bubble"))
	check(first and not second, "a second ambient bubble inside 0.8 s is refused (play_sfx false -> no featured pop)")
	check(int(ga.sfx_counts.get(&"puddle_bubble", 0)) == 1, "exactly one bubble voice started")
	ga.stop_all_sfx()
	ga.reset_stats()


# ---------------------------------------------------------------- exports --

func _export(sfx: Dictionary) -> void:
	section = "export"
	var folder := Paths.output_dir(SUBFOLDER)
	var marker := folder.path_join(".gdignore")
	if not FileAccess.file_exists(marker):
		var marker_file := FileAccess.open(marker, FileAccess.WRITE)
		if marker_file != null:
			marker_file.close()
	var entries: Array = []
	for id: StringName in ROUTING:
		var spec: Dictionary = sfx[id]
		var samples: PackedFloat32Array = bank.render_sfx(id)
		var gain := db_to_linear(float(spec.get("volume_db", 0.0)))
		for index in range(samples.size()):
			samples[index] *= gain
		var file_name := "one_shot_%s.wav" % String(id)
		if _write(folder, file_name, samples):
			entries.append({"file": file_name, "sound_ids": [String(id)], "gain_db": float(spec.get("volume_db", 0.0)),
				"group": String(spec.get("group", "")), "seconds": float(samples.size()) / SAMPLE_RATE,
				"peak": float(_measure(samples)["peak"])})
	for mix: Array in MIXES:
		var requests: Array = mix[2]
		if String(mix[0]) == "six_puddles_under_shots":
			requests = _puddle_requests()
		entries.append(_export_mix(sfx, folder, String(mix[0]), String(mix[1]), requests))
	var path := folder.path_join("manifest.json")
	var handle := FileAccess.open(path, FileAccess.WRITE)
	check(handle != null, "manifest written")
	if handle != null:
		handle.store_string(JSON.stringify({"generator": "tests/audio/lava_poison_pixel_audio.gd", "sample_rate": SAMPLE_RATE,
			"format": "16-bit PCM mono WAV", "notes": [
				"one_shot = an isolated cue at its mix gain (volume_db).",
				"Mixes apply an offline copy of GameAudio's per-group min_interval throttle and max_voices (steal = cut the oldest voice of the group, else drop). Not modelled: pitch jitter, the 16-voice global pool, the SFX bus hard limiter; a mix that would exceed -1 dBFS is scaled and the gain is recorded.",
				"Numeric checks are not a subjective listening approval."],
			"files": entries}, "  "))
		handle.close()
		print("MANIFEST ", path)


func _puddle_requests() -> Array:
	# Six deaths (enemy_death group), each puddle ACTIVE 0.6 s later
	# (puddle_hiss), the field-wide ambient bubble every 1.6 s from the first
	# activation, and pistol shots every 0.2 s for the whole 5 s.
	var result: Array = []
	var deaths := [0.0, 0.12, 0.3, 0.45, 0.6, 0.8]
	for at: float in deaths:
		result.append([at, &"bloated_death"])
		result.append([at + 0.6, &"puddle_hiss"])
	var ambient := 0.6
	while ambient < 5.0:
		result.append([ambient, &"puddle_bubble"])
		ambient += 1.6
	var shot := 0.05
	while shot < 5.0:
		result.append([shot, &"gun_shot"])
		shot += 0.2
	result.sort_custom(func(a: Array, b: Array) -> bool: return float(a[0]) < float(b[0]))
	return result


func _export_mix(sfx: Dictionary, folder: String, mix_name: String, description: String, requests: Array) -> Dictionary:
	var file_name := "mix_%s.wav" % mix_name
	var events: Array = []
	var last_start := {}
	var voices := {}  # group -> Array of [start, end, index into scheduled]
	var scheduled: Array = []  # [start, samples, cut_at]
	var length := 0
	var counts := {}
	for request: Array in requests:
		var id := StringName(request[1])
		var spec: Dictionary = sfx.get(id, {})
		var group := StringName(spec.get("group", id))
		var start := roundi(float(request[0]) * SAMPLE_RATE)
		var interval := roundi(float(spec.get("min_interval", 0.0)) * SAMPLE_RATE)
		var result := "started"
		var active: Array = []
		for voice: Array in voices.get(group, []):
			if int(voice[1]) > start:
				active.append(voice)
		if spec.is_empty():
			result = "unknown"
		elif interval > 0 and last_start.has(group) and start - int(last_start[group]) < interval:
			result = "throttled"
		elif active.size() >= int(spec.get("max_voices", 4)):
			if bool(spec.get("steal", false)):
				var oldest: Array = active[0]
				for voice: Array in active:
					if int(voice[0]) < int(oldest[0]):
						oldest = voice
				# Steal: the group's oldest voice is cut where the new one starts.
				var cut: Array = scheduled[int(oldest[2])]
				cut[2] = start
				oldest[1] = start
				result = "stole"
			else:
				result = "voice_limited"
		events.append({"at": snappedf(float(request[0]), 0.001), "id": String(id), "result": result})
		if result != "started" and result != "stole":
			continue
		counts[id] = int(counts.get(id, 0)) + 1
		last_start[group] = start
		var rendered: PackedFloat32Array = bank.render_sfx(id)
		var gain := db_to_linear(float(spec.get("volume_db", 0.0)))
		for index in range(rendered.size()):
			rendered[index] *= gain
		scheduled.append([start, rendered, start + rendered.size()])
		var list: Array = voices.get(group, [])
		list.append([start, start + rendered.size(), scheduled.size() - 1])
		voices[group] = list
		length = maxi(length, start + rendered.size())
	var mixed := PackedFloat32Array()
	mixed.resize(maxi(1, length + roundi(0.05 * SAMPLE_RATE)))
	mixed.fill(0.0)
	for item: Array in scheduled:
		var samples: PackedFloat32Array = item[1]
		var start := int(item[0])
		var stop := mini(int(item[2]), start + samples.size())
		for index in range(stop - start):
			mixed[start + index] += samples[index]
	var measured := _measure(mixed)
	var raw_peak := float(measured["peak"])
	var applied_db := 0.0
	if raw_peak > OUTPUT_CEILING:
		var scale := OUTPUT_CEILING / raw_peak
		applied_db = linear_to_db(scale)
		for index in range(mixed.size()):
			mixed[index] *= scale
	print("info: mix %s raw_peak=%.3f applied_gain_db=%.2f starts=%s" % [mix_name, raw_peak, applied_db, str(counts)])
	check(bool(measured["finite"]), "%s: finite" % file_name)
	if mix_name == "slam_centre_and_pulses":
		check(int(counts.get(&"boss_pulse", 0)) == 1 and int(counts.get(&"boss_slam", 0)) == 1,
			"%s: six pulse requests merge into ONE voice, one slam" % file_name)
	else:
		check(int(counts.get(&"puddle_bubble", 0)) == 3, "%s: the ambient bubble keeps its 1.6 s cadence (%d)" % [file_name,
			int(counts.get(&"puddle_bubble", 0))])
		check(int(counts.get(&"puddle_hiss", 0)) >= 2 and int(counts.get(&"puddle_hiss", 0)) <= 6,
			"%s: hisses limited by their group (%d of 6)" % [file_name, int(counts.get(&"puddle_hiss", 0))])
	var entry := {"file": file_name, "kind": "mix", "description": description, "events": events, "raw_peak": raw_peak,
		"applied_gain_db": applied_db, "seconds": float(mixed.size()) / SAMPLE_RATE}
	if not _write(folder, file_name, mixed):
		entry["error"] = "write failed"
	return entry


func _write(folder: String, file_name: String, samples: PackedFloat32Array) -> bool:
	var path := folder.path_join(file_name)
	var stream: AudioStreamWAV = synth.make_stream(synth.to_pcm16(samples), false)
	var error: Error = stream.save_to_wav(path)
	var ok := error == OK and FileAccess.file_exists(path)
	check(ok, "wrote %s" % file_name)
	if ok:
		files += 1
		print("WROTE ", path, " seconds=%.3f" % (float(samples.size()) / SAMPLE_RATE))
	return ok
