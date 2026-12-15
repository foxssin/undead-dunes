extends SceneTree

# ---------------------------------------------------------------------------
# ENEMY SPECIALISTS PIXEL AUDIO (specialist pixel-art pass): the ten retuned Jackal / Carrion
# Vulture / Burrowing Scorpion synth cues, their real routing through REAL
# accepted enemy transitions, the real 16-voice pool and offline exports.
#
#   catalog  the ten cues keep EVERY playback field they had before the re-layering
#            (only layers changed); 2..6 layers, every t = 0 layer ramps
#            >= 4 ms, every noise layer low-pass filtered; the bank still has
#            133 SFX entries and its global peaks
#   pcm      deterministic render, exact frame count, finite, peak exactly
#            SFX_PEAK without 16-bit clipping, silent first / last sample,
#            ONSET envelope (first millisecond) and TAIL envelope (last 5 ms of
#            sound fade into a silent pad), small DC; each warning fits its
#            real reaction window; character: lunge shorter with a sharper
#            onset than the growl, impact drier / earlier than the airy dive,
#            burrow darker than the coarse emergence (whole-cue FFT: lower
#            spectral centroid AND less energy above 2 kHz, zero-crossing rate
#            agreeing), rattle and sting short.
#            Noise is NOT judged by an adjacent-sample jump cap.
#   arena    real spawned enemies, real phases: one cue per real transition
#            (growl/lunge, warning/dive/impact, burrow/warning/emerge/rattle/
#            sting); a staggered charge has no lunge; the forced safety exit
#            plays no rattle/sting; death in the windup plays no sting; the
#            pixel renderer requests nothing; a paused tree requests nothing
#            and resume delivers no stale cue; nothing after the run result
#   pool     the 16-voice pool saturated by enemy and decorative voices: the
#            three warnings and the rattle (priority 1) are admitted
#   export   one_shot_<id>.wav for the ten cues at mix gain and two brief mixes
#            through an offline copy of GameAudio's group interval / voice
#            rules: jackal + vulture under pistol / shotgun fire with a lava
#            slam, scorpion ambush under scythe swings with a poison onset.
#            OFFLINE LIMITS: no pitch jitter, no global pool, no bus limiter (a
#            mix above -1 dBFS is scaled and the gain recorded). Numbers are
#            not a listening approval; nobody has listened to these files.
#
#   <godot_console.exe> --headless --path . --audio-driver Dummy --max-fps 60 \
#       --script res://tests/audio/enemy_specialists_pixel_audio.gd [-- --out=<absolute folder>]
# (--max-fps 60 keeps GameAudio's wall-clock min_interval in step with the
# physics ticks.) Prints "SECTION ...", "info:", "WROTE ..." and
# "ENEMY SPECIALISTS PIXEL AUDIO files=N CHECKS=N FAILURES=M sections=K/K";
# exits 1 on failure. All four persistence leases; settings/profile files
# compared by SHA-256; every SFX voice and the title music are stopped.
# ---------------------------------------------------------------------------

const Paths := preload("res://tests/support/test_paths.gd")
const Art := preload("res://scripts/presentation/enemy_specialist_pixel_art.gd")
const Fx := preload("res://scripts/presentation/enemy_specialist_pixel_fx.gd")
const BANK_PATH := "res://scripts/audio/sound_bank.gd"
const SYNTH_PATH := "res://scripts/audio/retro_synth.gd"
const ARENA_SCENE := "res://scenes/run/arena.tscn"
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const JACKAL := "res://data/enemies/jackal.tres"
const VULTURE := "res://data/enemies/carrion_vulture.tres"
const SCORPION := "res://data/enemies/burrowing_scorpion.tres"
const SUBFOLDER := "enemy_specialists_pixel_audio"
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
const SAMPLE_RATE := 22050
const SFX_PEAK := 0.8
const SFX_COUNT := 133
const TAIL_PAD := 200
const FIRST_MS_PEAK := 0.25
const OUTPUT_CEILING := 0.891
const STEP := 1.0 / 60.0
const ONE_SHOTS: Array[StringName] = [&"jackal_growl", &"jackal_lunge", &"vulture_warning", &"vulture_dive",
	&"vulture_impact", &"scorpion_burrow", &"scorpion_warning", &"scorpion_emerge", &"scorpion_rattle", &"scorpion_sting"]
# The playback fields these cues had BEFORE the pixel-art re-layering (only their layers changed).
const KEPT_FIELDS := {
	&"jackal_growl": {"volume_db": -11.0, "pitch_jitter": 0.04, "group": &"jackal_tell", "max_voices": 2,
		"min_interval": 0.12, "steal": false, "priority": 1, "gameplay": true},
	&"jackal_lunge": {"volume_db": -12.0, "pitch_jitter": 0.06, "group": &"jackal_lunge", "max_voices": 2,
		"min_interval": 0.08, "steal": false, "priority": 0, "gameplay": true},
	&"vulture_warning": {"volume_db": -11.0, "pitch_jitter": 0.03, "group": &"specialist_tell", "max_voices": 2,
		"min_interval": 0.15, "steal": false, "priority": 1, "gameplay": true},
	&"vulture_dive": {"volume_db": -12.0, "pitch_jitter": 0.05, "group": &"specialist_attack", "max_voices": 2,
		"min_interval": 0.08, "steal": false, "priority": 0, "gameplay": true},
	&"vulture_impact": {"volume_db": -10.0, "pitch_jitter": 0.05, "group": &"specialist_attack", "max_voices": 2,
		"min_interval": 0.08, "steal": false, "priority": 0, "gameplay": true},
	&"scorpion_burrow": {"volume_db": -12.0, "pitch_jitter": 0.04, "group": &"specialist_attack", "max_voices": 2,
		"min_interval": 0.1, "steal": false, "priority": 0, "gameplay": true},
	&"scorpion_warning": {"volume_db": -11.0, "pitch_jitter": 0.03, "group": &"specialist_tell", "max_voices": 2,
		"min_interval": 0.15, "steal": false, "priority": 1, "gameplay": true},
	&"scorpion_emerge": {"volume_db": -12.0, "pitch_jitter": 0.04, "group": &"specialist_attack", "max_voices": 2,
		"min_interval": 0.1, "steal": false, "priority": 0, "gameplay": true},
	&"scorpion_rattle": {"volume_db": -13.0, "pitch_jitter": 0.05, "group": &"specialist_tell", "max_voices": 2,
		"min_interval": 0.15, "steal": false, "priority": 1, "gameplay": true},
	&"scorpion_sting": {"volume_db": -10.0, "pitch_jitter": 0.05, "group": &"specialist_attack", "max_voices": 2,
		"min_interval": 0.08, "steal": false, "priority": 0, "gameplay": true},
}
# Pool fill (pitch 0.2 = five times longer, FILL_GAP apart): the Reaper pool
# fill (enemy voices, decorative layers, weapons; every group limit respected).
const FILL: Array[StringName] = [&"tank_roar", &"scorpion_burrow", &"tank_death", &"powder_blast", &"vulture_dive",
	&"walker_death", &"ricochet", &"runner_death", &"steady_ready", &"crit_hit", &"jackal_lunge", &"gun_shot", &"gun_shot",
	&"gun_shot", &"powder_mark_set", &"bleed_rend"]
const FILL_GAP := 0.04
# [cue, seconds to wait before it]: the two specialist_tell warnings honour
# their shared group interval (0.15 s) and its two voices.
const ADMITTED := [[&"jackal_growl", 0.0], [&"vulture_warning", 0.02], [&"scorpion_warning", 0.17]]
# Checks per section (counted from the source; no padding):
#   catalog 10 x 2 + 1; pcm 10 x 8 + 7; arena 12; pool 2; export 10 + 2 x 3 + 1.
const SECTION_MINIMUMS := {"catalog": 21, "pcm": 87, "arena": 12, "pool": 2, "export": 17}

var checks := 0
var failures := 0
var files := 0
var section := ""
var section_counts := {}
var bank: GDScript
var synth: GDScript
var ga: Node
var gi: Node
var gl: Node
var gp: Node
var session: Node


func check(value: bool, label: String) -> void:
	checks += 1
	section_counts[section] = int(section_counts.get(section, 0)) + 1
	if not value:
		failures += 1
		print("FAIL: [", section, "] ", label)


func begin(section_name: String) -> void:
	section = section_name
	section_counts[section_name] = int(section_counts.get(section_name, 0))
	print("SECTION ", section_name)


func frames(count: int) -> void:
	for index in range(count):
		await process_frame


func _initialize() -> void:
	_run_suite.call_deferred()


func _run_suite() -> void:
	ga = root.get_node("GameAudio")
	gi = root.get_node("GameInput")
	gl = root.get_node("GameLocale")
	gp = root.get_node("GameProgress")
	session = root.get_node("RunSession")
	var stamps := _file_stamps()
	var saved_character: int = session.selected_character
	gi.begin_debug_lease()
	gl.begin_debug_lease()
	ga.debug_persistence_leases += 1
	gp.begin_debug_lease()
	gl.set_locale_now("en")
	bank = load(BANK_PATH)
	synth = load(SYNTH_PATH)
	var sfx: Dictionary = bank.get_script_constant_map().get("SFX", {})
	_test_catalog(sfx)
	_test_pcm(sfx)
	await _test_arena()
	await _test_pool()
	_export(sfx)
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(6)
	session.selected_character = saved_character
	# Stop every voice AND the looping title music through GameAudio's own API,
	# then give the audio thread time to release the playbacks before quit().
	ga.stop_all_sfx()
	ga.stop_music(0.0)
	ga.reset_stats()
	gp.end_debug_lease()
	ga.debug_persistence_leases = maxi(0, int(ga.debug_persistence_leases) - 1)
	gl.end_debug_lease()
	gi.end_debug_lease()
	await create_timer(0.3, true, false, true).timeout
	await frames(2)
	section = "teardown"
	check(not bool(ga.is_music_playing()) and String(ga.get_current_music_cue()).is_empty() and int(ga.get_active_voice_count()) == 0,
		"teardown: no music cue and no SFX voice is left playing before quit")
	check(_file_stamps() == stamps, "the real input/locale/audio/progress files are byte-identical (SHA-256)")
	var complete := 0
	for section_name: String in SECTION_MINIMUMS:
		var count := int(section_counts.get(section_name, 0))
		print("SECTION %s checks=%d" % [section_name, count])
		if count < int(SECTION_MINIMUMS[section_name]):
			failures += 1
			print("FAIL: SECTION INCOMPLETE %s (%d < %d)" % [section_name, count, int(SECTION_MINIMUMS[section_name])])
		else:
			complete += 1
	print("ENEMY SPECIALISTS PIXEL AUDIO files=%d CHECKS=%d FAILURES=%d sections=%d/%d" % [files, checks, failures, complete,
		SECTION_MINIMUMS.size()])
	quit(0 if failures == 0 and files == ONE_SHOTS.size() + 2 and complete == SECTION_MINIMUMS.size() else 1)


func _file_stamps() -> Dictionary:
	var result := {}
	for path: String in PERSISTED:
		result[path] = FileAccess.get_sha256(path) if FileAccess.file_exists(path) else "missing"
	return result


func quiet_audio() -> void:
	ga.stop_all_sfx()
	ga.reset_stats()


func played(id: StringName) -> int:
	return int(ga.sfx_counts.get(id, 0))


# ---------------------------------------------------------------- catalog --

func _test_catalog(sfx: Dictionary) -> void:
	begin("catalog")
	for id: StringName in ONE_SHOTS:
		var spec: Dictionary = sfx.get(id, {})
		var kept: Dictionary = KEPT_FIELDS[id]
		var changed := PackedStringArray()
		for key: String in kept:
			if not spec.has(key) or spec[key] != kept[key]:
				changed.append(key)
		for key: Variant in spec.keys():
			if String(key) != "layers" and not kept.has(String(key)):
				changed.append("+" + String(key))
		check(changed.is_empty(), "%s keeps every playback field (changed: %s)" % [id, ", ".join(changed)])
		var layers: Array = spec.get("layers", [])
		var soft := true
		var filtered := true
		for layer: Dictionary in layers:
			if float(layer.get("at", 0.0)) <= 0.0 and float(layer.get("attack", 0.003)) < 0.004:
				soft = false
			if String(layer.get("wave", "pulse")) == "noise" and not layer.has("lp0"):
				filtered = false
		check(layers.size() >= 2 and layers.size() <= 6 and soft and filtered,
			"%s: %d layers, every t = 0 layer ramps >= 4 ms, every noise layer is low-pass filtered" % [id, layers.size()])
	var constants: Dictionary = bank.get_script_constant_map()
	check(sfx.size() == SFX_COUNT and float(constants.get("SFX_PEAK", 0.0)) == SFX_PEAK
		and float(constants.get("MUSIC_PEAK", 0.0)) == 0.6,
		"no cue added or removed (%d SFX) and the global peaks are unchanged" % sfx.size())


# -------------------------------------------------------------------- pcm --

func _zero_crossings(pcm: PackedFloat32Array) -> float:
	# Sign changes per second over the audible part (a brightness proxy).
	var crossings := 0
	var audible := 0
	var previous := 0.0
	for sample in pcm:
		if absf(sample) < 0.02:
			continue
		audible += 1
		if previous != 0.0 and signf(sample) != signf(previous):
			crossings += 1
		previous = sample
	return float(crossings) * SAMPLE_RATE / float(maxi(audible, 1))


func _spectrum(pcm: PackedFloat32Array) -> Dictionary:
	# One radix-2 FFT over the whole one-shot (zero-padded to a power of two):
	# energy-weighted spectral centroid (DC excluded) and the energy fractions
	# above 2 kHz / below 500 Hz.
	var n := 1
	while n < pcm.size():
		n <<= 1
	var re := PackedFloat64Array()
	var im := PackedFloat64Array()
	re.resize(n)
	im.resize(n)
	re.fill(0.0)
	im.fill(0.0)
	for index in range(pcm.size()):
		re[index] = pcm[index]
	var j := 0
	for i in range(1, n):
		var bit := n >> 1
		while (j & bit) != 0:
			j ^= bit
			bit >>= 1
		j ^= bit
		if i < j:
			var swap_re := re[i]
			re[i] = re[j]
			re[j] = swap_re
			var swap_im := im[i]
			im[i] = im[j]
			im[j] = swap_im
	var span := 2
	while span <= n:
		var half := span >> 1
		var angle := -TAU / float(span)
		for k in range(half):
			var wr := cos(angle * float(k))
			var wi := sin(angle * float(k))
			for start in range(0, n, span):
				var a := start + k
				var b := a + half
				var twiddle_re := re[b] * wr - im[b] * wi
				var ti := re[b] * wi + im[b] * wr
				re[b] = re[a] - twiddle_re
				im[b] = im[a] - ti
				re[a] += twiddle_re
				im[a] += ti
		span <<= 1
	var total := 0.0
	var weighted := 0.0
	var high := 0.0
	var low := 0.0
	for k in range(1, (n >> 1) + 1):
		var power := re[k] * re[k] + im[k] * im[k]
		var hz := float(k) * SAMPLE_RATE / float(n)
		total += power
		weighted += power * hz
		if hz > 2000.0:
			high += power
		if hz < 500.0:
			low += power
	total = maxf(total, 1.0e-12)
	return {"centroid": weighted / total, "above_2k": high / total, "below_500": low / total}


func _rms(pcm: PackedFloat32Array, from: int, to: int, gain: float) -> float:
	var energy := 0.0
	var count := 0
	for index in range(maxi(from, 0), mini(to, pcm.size())):
		energy += pcm[index] * pcm[index] * gain * gain
		count += 1
	return sqrt(energy / float(maxi(count, 1)))


func _peak(pcm: PackedFloat32Array, from: int, to: int) -> float:
	var peak := 0.0
	for index in range(maxi(from, 0), mini(to, pcm.size())):
		peak = maxf(peak, absf(pcm[index]))
	return peak


func _test_pcm(sfx: Dictionary) -> void:
	begin("pcm")
	var rendered := {}
	for id: StringName in ONE_SHOTS:
		var spec: Dictionary = sfx.get(id, {})
		var length := 0.0
		for layer: Dictionary in spec.get("layers", []):
			length = maxf(length, float(layer.get("at", 0.0)) + float(layer.get("len", 0.1)))
		var expected := maxi(1, ceili((length + 0.01) * SAMPLE_RATE))
		var pcm: PackedFloat32Array = bank.render_sfx(id)
		rendered[id] = pcm
		check(pcm == bank.render_sfx(id) and pcm.size() == expected, "%s: deterministic, %d frames (expected %d)" % [id, pcm.size(), expected])
		var finite := true
		var peak := 0.0
		var total := 0.0
		for sample in pcm:
			if not is_finite(sample):
				finite = false
				continue
			peak = maxf(peak, absf(sample))
			total += sample
		check(finite and absf(peak - SFX_PEAK) <= 0.0001, "%s: finite, normalized to SFX_PEAK (%.5f)" % [id, peak])
		var pcm16: PackedByteArray = synth.to_pcm16(pcm)
		var max_s16 := 0
		for offset in range(0, pcm16.size(), 2):
			max_s16 = maxi(max_s16, absi(pcm16.decode_s16(offset)))
		check(max_s16 < 32767, "%s: no 16-bit clipping (max %d)" % [id, max_s16])
		check(absf(pcm[0]) <= 0.0000001 and absf(pcm[pcm.size() - 1]) <= 0.0000001, "%s: silent first and last sample" % id)
		var first_ms := _peak(pcm, 0, 22)
		check(first_ms <= FIRST_MS_PEAK, "%s: ONSET envelope, the first millisecond ramps in (peak %.4f)" % [id, first_ms])
		var tail_peak := _peak(pcm, pcm.size() - TAIL_PAD, pcm.size())
		var sound_end := pcm.size() - 220
		var fade := _rms(pcm, sound_end - 110, sound_end, 1.0)
		check(tail_peak <= 0.000001 and fade <= 0.15 * SFX_PEAK,
			"%s: TAIL envelope, the last 5 ms of sound fade (rms %.4f) into a silent pad" % [id, fade])
		check(absf(total / float(maxi(pcm.size(), 1))) <= 0.1, "%s: no large DC offset" % id)
		var seconds := float(pcm.size()) / SAMPLE_RATE
		check(seconds <= 0.9, "%s: a short one-shot (%.3f s)" % [id, seconds])
		print("info: pcm %s frames=%d seconds=%.3f zcr=%.0f/s first_ms=%.4f first20ms_peak=%.4f fade_rms=%.4f" % [id, pcm.size(),
			seconds, _zero_crossings(pcm), first_ms, _peak(pcm, 0, 441), fade])
	var seconds_of := func(id: StringName) -> float: return float((rendered[id] as PackedFloat32Array).size()) / SAMPLE_RATE
	var jackal: EnemyDefinition = load(JACKAL)
	var vulture: EnemyDefinition = load(VULTURE)
	var scorpion: EnemyDefinition = load(SCORPION)
	var telegraph := jackal.charge_attack.sanitized().telegraph_seconds
	var dive_window := vulture.special_attack.sanitized().warning_seconds
	var ambush_window := scorpion.special_attack.sanitized().warning_seconds
	check(float(seconds_of.call(&"jackal_growl")) <= telegraph and float(seconds_of.call(&"vulture_warning")) <= dive_window
		and float(seconds_of.call(&"scorpion_warning")) <= ambush_window,
		"each warning ends inside its real reaction window (%.2f / %.2f / %.2f s)" % [telegraph, dive_window, ambush_window])
	var window := roundi(0.02 * SAMPLE_RATE)
	check(float(seconds_of.call(&"jackal_lunge")) < float(seconds_of.call(&"jackal_growl")) * 0.5
		and _peak(rendered[&"jackal_lunge"], 0, window) > _peak(rendered[&"jackal_growl"], 0, window),
		"the lunge is a short, sharp onset against the longer growl preparation")
	check(_peak(rendered[&"vulture_impact"], 0, window) > _peak(rendered[&"vulture_dive"], 0, window)
		and float(seconds_of.call(&"vulture_impact")) <= 0.25,
		"the dry impact hits earlier and shorter than the soft-attack airy dive")
	check(float(seconds_of.call(&"vulture_warning")) >= float(seconds_of.call(&"vulture_dive")) + 0.3,
		"the dive warning is a sustained tell, clearly longer than the dive rush")
	# DARKNESS: judged on the whole one-shot's energy spectrum (one zero-padded
	# FFT, the same descriptor as the independent exported-WAV probe): a lower
	# spectral centroid AND a smaller share of energy above 2 kHz; the
	# zero-crossing rate (a level-thresholded proxy that ignores energy) must
	# agree. Technical descriptors only; no listening verdict.
	var burrow_spectrum := _spectrum(rendered[&"scorpion_burrow"])
	var emerge_spectrum := _spectrum(rendered[&"scorpion_emerge"])
	var burrow_zcr := _zero_crossings(rendered[&"scorpion_burrow"])
	var emerge_zcr := _zero_crossings(rendered[&"scorpion_emerge"])
	print("info: spectrum scorpion_burrow centroid=%.0f Hz above_2k=%.4f below_500=%.4f | scorpion_emerge centroid=%.0f Hz above_2k=%.4f below_500=%.4f"
		% [float(burrow_spectrum["centroid"]), float(burrow_spectrum["above_2k"]), float(burrow_spectrum["below_500"]),
		float(emerge_spectrum["centroid"]), float(emerge_spectrum["above_2k"]), float(emerge_spectrum["below_500"])])
	check(float(burrow_spectrum["centroid"]) < float(emerge_spectrum["centroid"])
		and float(burrow_spectrum["above_2k"]) < float(emerge_spectrum["above_2k"]) and burrow_zcr < emerge_zcr,
		"the burrow is darker than the coarse emergence (centroid %.0f vs %.0f Hz, >2 kHz %.2f%% vs %.2f%%, %.0f vs %.0f crossings/s)"
		% [float(burrow_spectrum["centroid"]), float(emerge_spectrum["centroid"]), 100.0 * float(burrow_spectrum["above_2k"]),
		100.0 * float(emerge_spectrum["above_2k"]), burrow_zcr, emerge_zcr])
	check(float(seconds_of.call(&"scorpion_rattle")) <= 0.3 and float(seconds_of.call(&"scorpion_sting")) <= 0.21,
		"the chitin rattle and the sting are short")
	var middle := _rms(rendered[&"scorpion_warning"], roundi(0.3 * SAMPLE_RATE), roundi(0.6 * SAMPLE_RATE), 1.0)
	check(middle >= 0.1 * SFX_PEAK, "the rumble tell sustains through its middle (rms %.3f)" % middle)


# ------------------------------------------------------------------ arena --

func _arena() -> Node:
	paused = false
	gp.end_debug_lease()
	gp.begin_debug_lease()
	session.selected_character = 0
	session.selected_mode = 0
	session.selected_map_id = &"desert_dunes"
	var arena: Node = (load(ARENA_SCENE) as PackedScene).instantiate()
	arena.set("travel_fade_seconds", 0.0)
	arena.set("spawn_seed", 6161)
	change_scene_to_node(arena)
	await frames(5)
	arena.director.spawning_enabled = false
	arena.run_state.immunity_remaining = 1.0e6
	arena.combat.clear_transient_actors(null)
	return arena


func _spawn(arena: Node, path: String, offset: Vector3) -> Node3D:
	var enemy: Node3D = arena.director.spawn_definition(load(path) as EnemyDefinition, {}, arena.player.global_position + offset)
	if enemy != null:
		enemy.set("screen_check_override", 1)
	return enemy


func _state(enemy: Node) -> String:
	if enemy.has_method("get_specialist_state_name"):
		return String(enemy.call("get_specialist_state_name"))
	var table: Dictionary = enemy.get_script().get_script_constant_map()["JackalState"]
	for key: Variant in table:
		if int(table[key]) == int(enemy.get("state")):
			return String(key)
	return "?"


func _until(enemy: Node, wanted: String, seconds: float) -> bool:
	# Real arena physics (every system runs); bounded by physics ticks.
	for index in range(int(ceilf(seconds / STEP))):
		if not is_instance_valid(enemy):
			return false
		if _state(enemy) == wanted:
			return true
		await physics_frame
	return is_instance_valid(enemy) and _state(enemy) == wanted


func _ticks(count: int) -> void:
	for index in range(count):
		await physics_frame


func _test_arena() -> void:
	begin("arena")
	var arena: Node = await _arena()
	quiet_audio()
	var jackal := _spawn(arena, JACKAL, Vector3(5.1, 0.0, 2.3))
	jackal.set("cooldown_remaining", 0.0)
	jackal.set("circle_duration", 0.0)
	await _until(jackal, "RECOVER", 8.0)
	check(played(&"jackal_growl") == 1 and played(&"jackal_lunge") == 1, "a real Jackal attack: ONE growl, ONE lunge (%d / %d)"
		% [played(&"jackal_growl"), played(&"jackal_lunge")])
	await _ticks(60)
	check(played(&"jackal_growl") == 1 and played(&"jackal_lunge") == 1, "recovery and remnants add no cue")
	jackal.queue_free()
	await frames(2)
	quiet_audio()
	var staggered := _spawn(arena, JACKAL, Vector3(-4.6, 0.0, 3.1))
	staggered.set("cooldown_remaining", 0.0)
	staggered.set("circle_duration", 0.0)
	await _until(staggered, "TELEGRAPH", 6.0)
	staggered.call("apply_knockback", Vector3(1.0, 0.0, 0.0), 12.0)
	await _ticks(60)
	check(played(&"jackal_growl") == 1 and played(&"jackal_lunge") == 0, "a staggered telegraph plays no lunge")
	staggered.queue_free()
	await frames(2)
	quiet_audio()
	var vulture := _spawn(arena, VULTURE, Vector3(0.0, 0.0, -9.0))
	await _until(vulture, "CIRCLE", 4.0)
	vulture.call("debug_ready_attack")
	await _until(vulture, "ASCEND", 8.0)
	check(played(&"vulture_warning") == 1 and played(&"vulture_dive") == 1 and played(&"vulture_impact") == 1,
		"a real dive: warning -> dive -> impact, one each")
	# The renderer never requests audio, whatever it is asked to draw.
	quiet_audio()
	var fx := vulture.get("pixel_fx") as Fx
	for index in range(30):
		fx.spawn_effect(Art.Effect.BURST, vulture.global_position)
		fx.show_circle(vulture.global_position, 1.6, 0.06)
		fx.strike_circle()
		fx.settle_circle()
	fx.advance(2.0)
	fx.clear()
	check(int(ga.stats["played"]) == 0, "pixel accents, ground slots and their clock never request audio")
	# Pause: a live warning, the tree paused, nothing requested; resume
	# delivers the remaining chain once (no stale duplicate).
	vulture.call("debug_ready_attack")
	await _until(vulture, "WARNING", 6.0)
	quiet_audio()
	paused = true
	await frames(20)
	check(int(ga.stats["played"]) == 0, "a paused run requests no specialist cue")
	paused = false
	await _until(vulture, "RECOVER", 4.0)
	check(played(&"vulture_warning") == 0 and played(&"vulture_dive") == 1 and played(&"vulture_impact") == 1,
		"resume continues the real chain once: no repeated warning, one dive, one impact")
	vulture.queue_free()
	await frames(2)
	quiet_audio()
	var scorpion := _spawn(arena, SCORPION, Vector3(0.0, 0.0, -7.0))
	scorpion.call("debug_ready_attack")
	await _until(scorpion, "RECOVER", 8.0)
	var chain := [played(&"scorpion_burrow"), played(&"scorpion_warning"), played(&"scorpion_emerge"), played(&"scorpion_rattle"),
		played(&"scorpion_sting")]
	check(chain == [1, 1, 1, 1, 1], "a real ambush: burrow, warning, emerge, rattle, sting once each %s" % str(chain))
	scorpion.queue_free()
	await frames(2)
	quiet_audio()
	var forced := _spawn(arena, SCORPION, Vector3(7.0, 0.0, 0.0))
	forced.call("debug_ready_attack")
	await _until(forced, "TUNNEL", 4.0)
	forced.set("hidden_time", float((forced.get("burrow") as BurrowAttack).max_hidden_seconds) + 0.01)
	await _until(forced, "SURFACE", 4.0)
	check(played(&"scorpion_emerge") == 1 and played(&"scorpion_rattle") == 0 and played(&"scorpion_sting") == 0,
		"the forced safety exit surfaces audibly but plays no rattle and no sting")
	forced.queue_free()
	await frames(2)
	quiet_audio()
	var dying := _spawn(arena, SCORPION, Vector3(-7.0, 0.0, 0.0))
	dying.call("debug_ready_attack")
	await _until(dying, "WINDUP", 8.0)
	dying.call("take_hit", 1.0e6)
	await _ticks(60)
	check(played(&"scorpion_rattle") == 1 and played(&"scorpion_sting") == 0, "a death in the windup plays no sting")
	# Result: no specialist cue afterwards.
	var late := _spawn(arena, VULTURE, Vector3(0.0, 0.0, 9.0))
	await _until(late, "CIRCLE", 4.0)
	late.call("debug_ready_attack")
	await _until(late, "WARNING", 4.0)
	arena.finish_run(false, &"hit")
	await frames(6)
	quiet_audio()
	await create_timer(0.6, true, false, true).timeout
	var after := 0
	for id: StringName in ONE_SHOTS:
		after += played(id)
	check(after == 0, "after the run result no specialist cue is requested")
	check(int(ga.get_active_voice_count(&"specialist_attack")) == 0 and int(ga.get_active_voice_count(&"jackal_lunge")) == 0,
		"no specialist attack voice survives the result")
	paused = false


# ------------------------------------------------------------------- pool --

func _test_pool() -> void:
	begin("pool")
	quiet_audio()
	for id: StringName in FILL:
		if not bool(ga.play_sfx(id, 0.2)):
			print("info: pool fill refused ", id)
		await create_timer(FILL_GAP, true, false, true).timeout
	var full := int(ga.get_active_voice_count())
	print("info: pool fill voices=%d playing=%s" % [full, str(ga.get_playing_sfx())])
	check(full == 16, "the 16-voice pool is saturated by enemy, decorative and weapon voices (%d)" % full)
	await create_timer(0.1, true, false, true).timeout
	var admitted := 0
	var stolen_before := int(ga.stats["stolen"])
	for entry: Array in ADMITTED:
		if float(entry[1]) > 0.0:
			await create_timer(float(entry[1]), true, false, true).timeout
		var id := StringName(entry[0])
		if bool(ga.play_sfx(id)) and (ga.get_playing_sfx() as Array).has(id):
			admitted += 1
	print("info: pool admissions=%d stolen=%d voices=%d" % [admitted, int(ga.stats["stolen"]) - stolen_before,
		int(ga.get_active_voice_count())])
	check(admitted == ADMITTED.size() and int(ga.get_active_voice_count()) <= 16,
		"jackal_growl, vulture_warning and scorpion_warning are each admitted and playing under that load (%d)" % admitted)
	quiet_audio()


# ---------------------------------------------------------------- exports --

func _export(sfx: Dictionary) -> void:
	begin("export")
	var folder := Paths.output_dir(SUBFOLDER)
	var marker := folder.path_join(".gdignore")
	if not FileAccess.file_exists(marker):
		var marker_file := FileAccess.open(marker, FileAccess.WRITE)
		if marker_file != null:
			marker_file.close()
	var entries: Array = []
	for id: StringName in ONE_SHOTS:
		var spec: Dictionary = sfx[id]
		var samples: PackedFloat32Array = bank.render_sfx(id)
		var gain := db_to_linear(float(spec.get("volume_db", 0.0)))
		for index in range(samples.size()):
			samples[index] *= gain
		var file_name := "one_shot_%s.wav" % String(id)
		if _write(folder, file_name, samples):
			entries.append({"file": file_name, "sound_ids": [String(id)], "gain_db": float(spec.get("volume_db", 0.0)),
				"group": String(spec.get("group", "")), "seconds": float(samples.size()) / SAMPLE_RATE})
	# Jackal + Vulture under Pistol / Shotgun fire with a lava slam: the real
	# telegraph -> charge spacing (0.7 s) and warning -> dive -> impact spacing.
	var mix_a: Array = []
	for index in range(12):
		mix_a.append([0.05 + 0.25 * float(index), &"gun_shot"])
	for index in range(4):
		mix_a.append([0.4 + 0.7 * float(index), &"shotgun_blast"])
	mix_a.append_array([[0.3, &"jackal_growl"], [1.0, &"jackal_lunge"], [0.55, &"vulture_warning"], [1.65, &"vulture_dive"],
		[2.05, &"vulture_impact"], [1.2, &"boss_slam"]])
	entries.append(_export_mix(sfx, folder, "jackal_vulture_under_fire",
		"Pistol every 0.25 s and Shotgun every 0.7 s; a Jackal growl and its lunge 0.7 s later; a Vulture warning, its dive 1.1 s later and the impact; a lava slam onset",
		mix_a, {&"jackal_growl": 1, &"jackal_lunge": 1, &"vulture_warning": 1, &"vulture_dive": 1, &"vulture_impact": 1}))
	# Scorpion ambush under Scythe swings with a poison onset: the real phase
	# spacing (burrow 0.5 + tunnel ~1 s, warning 1.0, emerge 0.4, windup 0.45).
	var mix_b: Array = []
	for index in range(6):
		mix_b.append([0.05 + 0.55 * float(index), &"scythe_swing"])
	mix_b.append_array([[0.1, &"scorpion_burrow"], [1.6, &"scorpion_warning"], [2.6, &"scorpion_emerge"],
		[3.0, &"scorpion_rattle"], [3.45, &"scorpion_sting"], [1.9, &"puddle_hiss"], [2.4, &"puddle_bubble"]])
	entries.append(_export_mix(sfx, folder, "scorpion_ambush_reaper",
		"Scythe swings every 0.55 s; a Scorpion burrow, its rumble warning, emergence, rattle and sting at the real phase spacing; a poison puddle onset and one bubble",
		mix_b, {&"scorpion_burrow": 1, &"scorpion_warning": 1, &"scorpion_emerge": 1, &"scorpion_rattle": 1, &"scorpion_sting": 1}))
	var path := folder.path_join("manifest.json")
	var handle := FileAccess.open(path, FileAccess.WRITE)
	check(handle != null, "manifest written")
	if handle != null:
		handle.store_string(JSON.stringify({"generator": "tests/audio/enemy_specialists_pixel_audio.gd", "sample_rate": SAMPLE_RATE,
			"format": "16-bit PCM mono WAV", "notes": [
				"one_shot = an isolated cue at its mix gain (volume_db).",
				"Mixes: an offline copy of GameAudio's per-group min_interval and max_voices (steal = cut the group's oldest voice, else drop).",
				"Not modelled offline: pitch jitter, the 16-voice global pool and its priorities, the SFX bus hard limiter; a mix above -1 dBFS is scaled and the gain recorded. The real pool is exercised in the pool section.",
				"Numeric checks are not a listening approval; nobody has listened to these files in this package."],
			"files": entries}, "  "))
		handle.close()
		print("MANIFEST ", path)


func _export_mix(sfx: Dictionary, folder: String, mix_name: String, description: String, requests: Array,
		want: Dictionary) -> Dictionary:
	requests.sort_custom(func(a: Array, b: Array) -> bool: return float(a[0]) < float(b[0]))
	var file_name := "mix_%s.wav" % mix_name
	var events: Array = []
	var last_start := {}
	var voices := {}
	var scheduled: Array = []
	var counts := {}
	var length := 0
	for request: Array in requests:
		var id := StringName(request[1])
		var spec: Dictionary = sfx.get(id, {})
		var group := StringName(spec.get("group", id))
		var start := roundi(float(request[0]) * SAMPLE_RATE)
		var result := "started"
		var active: Array = []
		for voice: Array in voices.get(group, []):
			if int(voice[1]) > start:
				active.append(voice)
		if spec.is_empty():
			result = "unknown"
		elif float(spec.get("min_interval", 0.0)) > 0.0 and last_start.has(group) \
				and start - int(last_start[group]) < roundi(float(spec.get("min_interval", 0.0)) * SAMPLE_RATE):
			result = "throttled"
		elif active.size() >= int(spec.get("max_voices", 4)):
			if bool(spec.get("steal", false)):
				var oldest: Array = active[0]
				for voice: Array in active:
					if int(voice[0]) < int(oldest[0]):
						oldest = voice
				(scheduled[int(oldest[2])] as Array)[2] = start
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
		var begin_at := int(item[0])
		var stop := mini(int(item[2]), begin_at + samples.size())
		for index in range(stop - begin_at):
			mixed[begin_at + index] += samples[index]
	var raw_peak := 0.0
	var finite := true
	for sample in mixed:
		if not is_finite(sample):
			finite = false
			continue
		raw_peak = maxf(raw_peak, absf(sample))
	var applied_db := 0.0
	if raw_peak > OUTPUT_CEILING:
		var scale_value := OUTPUT_CEILING / raw_peak
		applied_db = linear_to_db(scale_value)
		for index in range(mixed.size()):
			mixed[index] *= scale_value
	print("info: mix %s raw_peak=%.3f applied_gain_db=%.2f starts=%s" % [mix_name, raw_peak, applied_db, str(counts)])
	check(finite and raw_peak > 0.0, "%s: finite, audible" % file_name)
	var all_started := true
	for id: Variant in want:
		all_started = all_started and int(counts.get(id, 0)) == int(want[id])
	check(all_started, "%s: every specialist cue starts once at its real spacing %s (got %s)" % [file_name, str(want), str(counts)])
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
