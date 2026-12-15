extends SceneTree

# ---------------------------------------------------------------------------
# ABOMINATION PIXEL AUDIO (abomination pixel-art pass): the five re-layered Dune Abomination cues
# (boss_burrow, boss_charge, boss_emerge, abomination_quake_tell,
# abomination_quake_strike), their real routing through REAL boss transitions
# and the real HazardField, the real 16-voice pool and offline exports.
#
#   catalog  the five cues keep EVERY playback field they had before the re-layering
#            (only "layers" changed; 3..10 layers); the bank still has 133 SFX
#            and its global peaks; the callers are the real data / scripts
#   pcm      deterministic render, exact frame count, finite, peak exactly
#            SFX_PEAK without 16-bit clipping, silent first / last sample,
#            ONSET (first ms) and TAIL envelopes, small DC; window fit (tell
#            inside the 1.4 s first warning, strike shorter than the 0.5 s ring
#            stagger, burrow inside burrow_seconds, emerge inside emerge_seconds);
#            the legacy three accelerating drum pounds still stand out of the
#            rumble; character by MEANINGFUL measurements (energy spectra and
#            envelopes, never zero-crossings alone): the burrow SWELLS in and
#            DARKENS (suction: the late part has a lower centroid than the
#            early part), the emergence is brighter / coarser than the burrow,
#            the charge onset is sharp and bass-heavy, the strike is a short
#            sharp onset distinct from the slam / pulse envelopes.
#            Noise is NOT judged by an adjacent-sample jump cap.
#   arena    real stage-1 / stage-2 bosses: one boss_charge per real ATTACK,
#            one burrow / emerge per real relocation, one tell and exactly one
#            strike per ring of a real quake, no strike after a death in the
#            quake windup, none from a rejected piece; renderers request
#            nothing; a paused tree requests nothing; nothing after the result
#   pool     the 16-voice pool saturated by enemy / decorative / weapon voices:
#            the quake tell, the strike, the charge onset and the emergence
#            (priority 1) are each admitted and playing
#   export   one_shot_<id>.wav for the five cues at mix gain and two brief mixes
#            through an offline copy of GameAudio's group interval / voice rules
#            (raw peak and any applied gain reported). OFFLINE LIMITS: no pitch
#            jitter, no global pool, no bus limiter. The exported files still
#            need a human listening review; numbers are not a listening approval.
#
#   <godot_console.exe> --headless --path . --audio-driver Dummy --max-fps 60 \
#       --script res://tests/audio/abomination_pixel_audio.gd -- --out=<absolute folder OUTSIDE the project>
# (--max-fps 60 ONLY. Do NOT add --fixed-fps: it disables real-time
# synchronization, so GameAudio's wall-clock min_interval drops valid cues.)
# Prints "SECTION ...", "info:", "WROTE ..." and "ABOMINATION PIXEL AUDIO
# files=N CHECKS=N FAILURES=M sections=K/K"; exits 1 on failure (a missing or
# in-project --out fails the export section). All four persistence leases;
# settings / profile files compared by SHA-256; every SFX voice and the title
# music are stopped and the streams get time to release before quit().
# ---------------------------------------------------------------------------

const Fx := preload("res://scripts/presentation/abomination_pixel_fx.gd")
const QuakeView := preload("res://scripts/presentation/abomination_quake_view.gd")
const DamageSource := preload("res://scripts/combat/damage_source.gd")
const BANK_PATH := "res://scripts/audio/sound_bank.gd"
const SYNTH_PATH := "res://scripts/audio/retro_synth.gd"
const ARENA_SCENE := "res://scenes/run/arena.tscn"
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const ABOMINATION_BOSS := "res://data/bosses/dune_abomination.tres"
const ESCALATION_PATH := "res://data/bosses/dune_abomination_escalation.tres"
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
const SAMPLE_RATE := 22050
const SFX_PEAK := 0.8
const SFX_COUNT := 133
const TAIL_PAD := 200
const FIRST_MS_PEAK := 0.3
const OUTPUT_CEILING := 0.891
const ENVELOPE_WINDOW := 220
const QUAKE_ID := &"abomination_quake"
const TELL := &"abomination_quake_tell"
const STRIKE := &"abomination_quake_strike"
const ONE_SHOTS: Array[StringName] = [&"boss_burrow", &"boss_charge", &"boss_emerge", TELL, STRIKE]
# The playback fields these cues had BEFORE the pixel-art re-layering (only their layers changed).
const KEPT_FIELDS := {
	&"boss_burrow": {"volume_db": -11.0, "group": &"boss_body", "max_voices": 1, "min_interval": 0.5, "steal": true,
		"priority": 1, "gameplay": true},
	&"boss_charge": {"volume_db": -9.0, "pitch_jitter": 0.04, "group": &"boss_attack", "max_voices": 2, "min_interval": 0.1,
		"steal": true, "priority": 1, "gameplay": true},
	&"boss_emerge": {"volume_db": -8.0, "pitch_jitter": 0.03, "group": &"boss_body", "max_voices": 1, "min_interval": 0.5,
		"steal": true, "priority": 1, "gameplay": true},
	&"abomination_quake_tell": {"volume_db": -8.0, "group": &"boss_tell", "max_voices": 1, "min_interval": 0.3, "steal": true,
		"priority": 1, "gameplay": true},
	&"abomination_quake_strike": {"volume_db": -9.0, "pitch_jitter": 0.04, "group": &"boss_pulse", "max_voices": 1,
		"min_interval": 0.15, "steal": true, "priority": 1, "gameplay": true},
}
# BossState values of scripts/enemies/dune_abomination.gd.
const S_APPROACH := 1
const S_WINDUP := 2
const S_RECOVERY := 4
const S_BURROW := 5
const S_EMERGE := 0
# Pool fill (pitch 0.2 = five times longer, FILL_GAP apart): the specialist / Reaper
# pool fill (enemy voices, decorative layers, weapons; group limits respected).
const FILL: Array[StringName] = [&"tank_roar", &"scorpion_burrow", &"tank_death", &"powder_blast", &"vulture_dive",
	&"walker_death", &"ricochet", &"runner_death", &"steady_ready", &"crit_hit", &"jackal_lunge", &"gun_shot", &"gun_shot",
	&"gun_shot", &"powder_mark_set", &"bleed_rend"]
const FILL_GAP := 0.04
const ADMITTED := [[TELL, 0.0], [STRIKE, 0.02], [&"boss_charge", 0.02], [&"boss_emerge", 0.02]]
# Checks a passing run executes per section (counted from the source):
#   catalog 5 x 2 + 2; pcm 5 x 7 + 3 pounds + 6; arena 11; pool 2; export 1 + 5 + 2 x 3 + 1.
const SECTION_MINIMUMS := {"catalog": 12, "pcm": 44, "arena": 11, "pool": 2, "export": 13}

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


func physics(count: int) -> void:
	for index in range(maxi(count, 0)):
		await physics_frame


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
	var saved_mode: int = session.selected_mode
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
	session.selected_mode = saved_mode
	session.selected_map_id = &"desert_dunes"
	ga.stop_all_sfx()
	ga.stop_music(0.0)
	ga.reset_stats()
	gp.end_debug_lease()
	ga.debug_persistence_leases = maxi(0, int(ga.debug_persistence_leases) - 1)
	gl.end_debug_lease()
	gi.end_debug_lease()
	await create_timer(0.3, true, false, true).timeout
	for drain_step in range(5):
		OS.delay_msec(60)
		await process_frame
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
	print("ABOMINATION PIXEL AUDIO files=%d CHECKS=%d FAILURES=%d sections=%d/%d" % [files, checks, failures, complete,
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
	return int((ga.sfx_counts as Dictionary).get(id, 0))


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
		var valid := layers.size() >= 3 and layers.size() <= 10
		for layer: Dictionary in layers:
			if not ["pulse", "triangle", "noise"].has(String(layer.get("wave", "pulse"))) or float(layer.get("len", 0.0)) <= 0.0:
				valid = false
		check(valid, "%s: %d original synth layers (pulse / triangle / noise only, no sample asset)" % [id, layers.size()])
	var constants: Dictionary = bank.get_script_constant_map()
	check(sfx.size() == SFX_COUNT and float(constants.get("SFX_PEAK", 0.0)) == SFX_PEAK
		and float(constants.get("MUSIC_PEAK", 0.0)) == 0.6, "no cue added or removed (%d SFX) and the global peaks are unchanged" % sfx.size())
	# The real callers: data (charge attack cue, quake tell, strike) and the
	# BossDefinition defaults the Abomination keeps (burrow / emerge).
	var abomination := (load(ABOMINATION_BOSS) as BossDefinition).sanitized()
	var tune := (load(ESCALATION_PATH) as AbominationEscalation).sanitized()
	var charge_cue := &""
	for pattern in abomination.patterns:
		if int(pattern.kind) == BossAttackPattern.Kind.CHARGE:
			charge_cue = pattern.attack_sound
	check(charge_cue == &"boss_charge" and abomination.burrow_sound == &"boss_burrow" and abomination.emerge_sound == &"boss_emerge"
		and tune.quake_pattern.telegraph_sound == TELL and tune.quake_strike_sound == STRIKE and tune.quake_pattern.attack_sound == &"",
		"the five ids are exactly the real callers' cues (charge ATTACK, burrow, emerge, quake tell, ring strike)")


# -------------------------------------------------------------------- pcm --

func _spectrum(pcm: PackedFloat32Array) -> Dictionary:
	# One radix-2 FFT over the slice (zero-padded to a power of two): energy-
	# weighted spectral centroid (DC excluded), energy fractions above 2 kHz /
	# below 500 Hz.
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
				var twiddled_re := re[b] * wr - im[b] * wi
				var twiddled_im := re[b] * wi + im[b] * wr
				re[b] = re[a] - twiddled_re
				im[b] = im[a] - twiddled_im
				re[a] += twiddled_re
				im[a] += twiddled_im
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


func _slice(pcm: PackedFloat32Array, from_seconds: float, to_seconds: float) -> PackedFloat32Array:
	return pcm.slice(clampi(roundi(from_seconds * SAMPLE_RATE), 0, pcm.size()), clampi(roundi(to_seconds * SAMPLE_RATE), 0, pcm.size()))


func _rms(pcm: PackedFloat32Array, from: int, to: int) -> float:
	var energy := 0.0
	var count := 0
	for index in range(maxi(from, 0), mini(to, pcm.size())):
		energy += pcm[index] * pcm[index]
		count += 1
	return sqrt(energy / float(maxi(count, 1)))


func _rms_at(pcm: PackedFloat32Array, from_seconds: float, to_seconds: float) -> float:
	return _rms(pcm, roundi(from_seconds * SAMPLE_RATE), roundi(to_seconds * SAMPLE_RATE))


func _peak(pcm: PackedFloat32Array, from: int, to: int) -> float:
	var peak := 0.0
	for index in range(maxi(from, 0), mini(to, pcm.size())):
		peak = maxf(peak, absf(pcm[index]))
	return peak


func _envelope_correlation(a: PackedFloat32Array, b: PackedFloat32Array) -> float:
	# Pearson correlation of the 10 ms RMS envelopes (shorter one padded).
	var ea := PackedFloat32Array()
	var eb := PackedFloat32Array()
	for index in range(0, a.size(), ENVELOPE_WINDOW):
		ea.append(_rms(a, index, index + ENVELOPE_WINDOW))
	for index in range(0, b.size(), ENVELOPE_WINDOW):
		eb.append(_rms(b, index, index + ENVELOPE_WINDOW))
	var size := maxi(ea.size(), eb.size())
	var mean_a := 0.0
	var mean_b := 0.0
	for index in range(size):
		mean_a += ea[index] if index < ea.size() else 0.0
		mean_b += eb[index] if index < eb.size() else 0.0
	mean_a /= float(maxi(size, 1))
	mean_b /= float(maxi(size, 1))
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
		var fade := _rms(pcm, sound_end - 110, sound_end)
		check(tail_peak <= 0.000001 and fade <= 0.15 * SFX_PEAK,
			"%s: TAIL envelope, the last 5 ms of sound fade (rms %.4f) into a silent pad" % [id, fade])
		check(absf(total / float(maxi(pcm.size(), 1))) <= 0.1, "%s: no large DC offset" % id)
		var spectrum := _spectrum(pcm)
		print("info: pcm %s frames=%d seconds=%.3f first_ms=%.4f first20ms_peak=%.4f fade_rms=%.4f centroid=%.0f Hz above_2k=%.4f below_500=%.4f"
			% [id, pcm.size(), float(pcm.size()) / SAMPLE_RATE, first_ms, _peak(pcm, 0, 441), fade, float(spectrum["centroid"]),
			float(spectrum["above_2k"]), float(spectrum["below_500"])])
	var seconds_of := func(id: StringName) -> float: return float((rendered[id] as PackedFloat32Array).size()) / SAMPLE_RATE
	var abomination := (load(ABOMINATION_BOSS) as BossDefinition).sanitized()
	var tune := (load(ESCALATION_PATH) as AbominationEscalation).sanitized()
	check(float(seconds_of.call(TELL)) <= tune.quake_first_warning_seconds and float(seconds_of.call(TELL)) >= tune.quake_first_warning_seconds * 0.6
		and float(seconds_of.call(STRIKE)) < tune.quake_stagger_seconds - 0.05
		and float(seconds_of.call(&"boss_burrow")) <= abomination.burrow_seconds + 0.05
		and float(seconds_of.call(&"boss_emerge")) <= abomination.emerge_seconds,
		"window fit: tell inside the %.2f s warning, strike < the %.2f s stagger, burrow / emerge inside their real phases"
		% [tune.quake_first_warning_seconds, tune.quake_stagger_seconds])
	# The legacy rhythm the escalation audio fixture pins: three accelerating
	# pounds (0.0 / 0.5 / 0.85 s), each louder than both rumble gaps.
	var tell: PackedFloat32Array = rendered[TELL]
	var gap_level := maxf(_rms_at(tell, 0.30, 0.45), _rms_at(tell, 0.72, 0.80))
	for start: float in [0.02, 0.52, 0.87]:
		var pound := _rms_at(tell, start, start + 0.1)
		print("info: pcm tell pound@%.2f=%.4f gap=%.4f" % [start, pound, gap_level])
		check(pound > gap_level * 1.25, "the tell keeps its drum pound at %.2f s above the rumble (%.3f vs %.3f)" % [start, pound, gap_level])
	# SUCTION: the burrow swells in (its 0.15-0.35 s body is louder than its first
	# 40 ms) and darkens as its low-pass closes (late centroid < early centroid).
	var burrow: PackedFloat32Array = rendered[&"boss_burrow"]
	var early := _spectrum(_slice(burrow, 0.0, 0.25))
	var late := _spectrum(_slice(burrow, 0.3, 0.55))
	print("info: burrow swell %.4f -> %.4f, centroid %.0f -> %.0f Hz" % [_rms_at(burrow, 0.0, 0.04), _rms_at(burrow, 0.15, 0.35),
		float(early["centroid"]), float(late["centroid"])])
	check(_rms_at(burrow, 0.15, 0.35) > 1.5 * _rms_at(burrow, 0.0, 0.04) and float(late["centroid"]) < float(early["centroid"]),
		"the burrow is a suction: it swells in and darkens as it closes")
	var burrow_spectrum := _spectrum(burrow)
	var emerge_spectrum := _spectrum(rendered[&"boss_emerge"])
	check(float(emerge_spectrum["above_2k"]) > float(burrow_spectrum["above_2k"]) and float(emerge_spectrum["centroid"]) > float(burrow_spectrum["centroid"]),
		"the emergence is coarser / brighter than the burrow (whole-cue spectra: >2 kHz %.2f%% vs %.2f%%)"
		% [100.0 * float(emerge_spectrum["above_2k"]), 100.0 * float(burrow_spectrum["above_2k"])])
	var charge: PackedFloat32Array = rendered[&"boss_charge"]
	var charge_spectrum := _spectrum(charge)
	check(_peak(charge, 0, 441) >= 0.45 * SFX_PEAK and float(charge_spectrum["below_500"]) >= 0.35,
		"the charge onset is sharp (first 20 ms peak %.3f) and bass-heavy (below 500 Hz %.2f)" % [_peak(charge, 0, 441),
		float(charge_spectrum["below_500"])])
	var strike: PackedFloat32Array = rendered[STRIKE]
	var slam_correlation := _envelope_correlation(strike, bank.render_sfx(&"boss_slam"))
	var pulse_correlation := _envelope_correlation(strike, bank.render_sfx(&"boss_pulse"))
	print("info: strike envelope correlation vs boss_slam=%.3f vs boss_pulse=%.3f" % [slam_correlation, pulse_correlation])
	check(_peak(strike, 0, 441) >= 0.45 * SFX_PEAK and slam_correlation < 0.97 and pulse_correlation < 0.97,
		"the strike is a sharp onset whose envelope is not a copy of the slam / pulse")
	check(float(seconds_of.call(STRIKE)) < float(seconds_of.call(TELL)) * 0.5 and float(seconds_of.call(&"boss_charge")) <= 0.6,
		"strike and charge onset are short one-shots next to the sustained tell")


# ------------------------------------------------------------------ arena --

func _arena(seed_value: int) -> Node:
	paused = false
	gp.end_debug_lease()
	gp.begin_debug_lease()
	session.selected_character = 0
	session.selected_mode = 0
	session.selected_map_id = &"desert_dunes"
	var arena: Node = (load(ARENA_SCENE) as PackedScene).instantiate()
	arena.set("travel_fade_seconds", 0.0)
	for property: String in ["upgrade_seed", "loot_seed", "spawn_seed", "boss_seed", "oasis_seed", "area_seed", "mutation_seed"]:
		arena.set(property, seed_value)
	change_scene_to_node(arena)
	await frames(6)
	arena.director.spawning_enabled = false
	arena.run_state.immunity_remaining = 1.0e6
	arena.combat.clear_transient_actors(null)
	await physics(2)
	return arena


func _stage(arena: Node, stage: int) -> Node3D:
	# The schedule clock jumps to the regular slot; the real director spawns.
	var bosses: Node3D = arena.bosses
	var schedule: BossSchedule = bosses.schedule
	paused = true
	schedule.stage = stage - 1
	schedule.first_boss_defeated = stage > 1
	schedule.next_event_time = 300.0 * float(stage)
	arena.elapsed_time = 300.0 * float(stage) - 0.05
	arena.advance_frame(0.1)
	if not bosses.is_event_active():
		paused = false
		return null
	bosses.advance(10.0, arena.elapsed_time)
	await frames(1)
	paused = false
	var boss: Node3D = bosses.get_boss()
	if boss != null:
		await _until(boss, S_APPROACH, 400)
	return boss


func _until(boss: Node3D, wanted: int, max_ticks: int) -> bool:
	for index in range(max_ticks):
		if not is_instance_valid(boss):
			return false
		if int(boss.get("state")) == wanted:
			return true
		await physics_frame
	return is_instance_valid(boss) and int(boss.get("state")) == wanted


func _force(arena: Node, boss: Node3D, distance: float, quake: bool) -> bool:
	var hero: Node3D = arena.player
	hero.global_position = Vector3(boss.global_position.x + distance * 0.6, hero.global_position.y, boss.global_position.z + distance * 0.8)
	boss.set("screen_check_override", 1)
	boss.set("cooldown_remaining", 0.0)
	boss.set("visible_time", (boss.get("boss") as BossDefinition).min_visible_seconds)
	if quake:
		boss.set("quake_skips", 99)
	return await _until(boss, S_WINDUP, 240)


func _quake_nodes(arena: Node) -> Array[Node]:
	var result: Array[Node] = []
	for hazard: Node in arena.hazards.get_children():
		if not hazard.is_queued_for_deletion() and (hazard.get("definition") as HazardDefinition).id == QUAKE_ID:
			result.append(hazard)
	return result


func _test_arena() -> void:
	begin("arena")
	var arena: Node = await _arena(3131)
	var boss: Node3D = await _stage(arena, 1)
	check(boss != null and boss.get("pixel_fx") != null, "a real stage-1 boss with its pixel renderer")
	if boss == null:
		return
	quiet_audio()
	await _force(arena, boss, 12.0, false)
	await _until(boss, S_RECOVERY, 300)
	check(played(&"boss_roar") == 1 and played(&"boss_charge") == 1, "a real charge: ONE roar tell, ONE charge onset at ATTACK (%d / %d)"
		% [played(&"boss_roar"), played(&"boss_charge")])
	await physics(40)
	check(played(&"boss_charge") == 1, "travel marks, recovery and remnants add no cue")
	# The renderers never request audio, whatever they are asked to draw.
	quiet_audio()
	var fx := boss.get("pixel_fx") as Fx
	for index in range(30):
		fx.show_lane(boss.global_position, Vector3(0.2, 0.0, 1.0), 1.6, 15.2, 0.07)
		fx.set_lane_committed()
		fx.begin_travel(boss.global_position)
		fx.note_travel(boss.global_position, boss.global_position + Vector3(3.0, 0.0, 0.0))
		fx.begin_burrow()
		fx.begin_emerge()
	fx.advance(3.0)
	fx.clear()
	var tune := (load(ESCALATION_PATH) as AbominationEscalation).sanitized()
	for piece: HazardShape in tune.plan_quake(Vector2(boss.global_position.x + 40.0, boss.global_position.z), 0.4, Rect2()):
		var view := QuakeView.new()
		view.setup(piece)
		for phase in range(4):
			view.apply(phase, 0.2, 1.4, 0.3, phase == 2)
		view.free()
	check(int(ga.stats["played"]) == 0, "pixel lane, accents, chips, quake views and their clocks never request audio")
	# A real relocation: one burrow, one emergence.
	quiet_audio()
	var hero: Node3D = arena.player
	hero.global_position = boss.global_position + Vector3(-34.0, 0.0, -34.0)
	await _until(boss, S_BURROW, 400)
	await _until(boss, S_EMERGE, 700)
	await physics(20)
	check(played(&"boss_burrow") == 1 and played(&"boss_emerge") == 1, "a real relocation: ONE burrow, ONE emergence (%d / %d)"
		% [played(&"boss_burrow"), played(&"boss_emerge")])
	# Pause: nothing requested while paused.
	await _until(boss, S_APPROACH, 200)
	await _force(arena, boss, 12.0, false)
	quiet_audio()
	paused = true
	await frames(30)
	check(int(ga.stats["played"]) == 0, "a paused run requests no boss cue")
	paused = false
	await _until(boss, S_RECOVERY, 300)
	check(played(&"boss_charge") == 1 and played(&"boss_roar") == 0, "resume continues the real chain once (no repeated tell)")
	# Stage 2: a real Grave Quake. The previous arena (its player, boss, field
	# and renderer) is freed by the scene change: rebind every arena reference.
	arena = await _arena(3132)
	hero = arena.player
	fx = null
	boss = await _stage(arena, 2)
	check(boss != null and bool(boss.call("is_escalated")), "a real escalated stage-2 boss")
	if boss == null:
		return
	quiet_audio()
	await _force(arena, boss, 8.0, true)
	await _until(boss, S_RECOVERY, 400)
	check(played(TELL) == 1 and played(STRIKE) == 3 and int(arena.hazards.get("stale_activation_skips")) == 0,
		"a real quake: ONE tell, exactly ONE strike per ring (%d)" % played(STRIKE))
	# Death in the quake windup: the director evicts the pieces, no strike.
	await _until(boss, S_APPROACH, 300)
	await _force(arena, boss, 8.0, true)
	quiet_audio()
	boss.call("take_attributed_hit", float(boss.get("health")) + 1.0, DamageSource.PROJECTILE)
	await physics(150)
	var live := 0
	for hazard in _quake_nodes(arena):
		if bool(hazard.call("is_live")):
			live += 1
	check(played(STRIKE) == 0 and live == 0, "a death in the quake windup evicts every piece: no strike follows")
	# A rejected piece plays nothing; the result silences the boss chain.
	var field: Node3D = arena.hazards
	var recipe := HazardDefinition.new()
	recipe.id = QUAKE_ID
	recipe.activation_sound = STRIKE
	var piece_shape: HazardShape = tune.plan_quake(Vector2(hero.global_position.x, hero.global_position.z), 0.0, Rect2())[0]
	field.set("accepting", false)
	field.call("request_hazard", recipe, piece_shape.anchor3(), 0, piece_shape)
	field.set("accepting", true)
	await physics(150)
	arena.finish_run(false, &"hit")
	await frames(6)
	quiet_audio()
	await create_timer(0.6, true, false, true).timeout
	var after := 0
	for id: StringName in ONE_SHOTS:
		after += played(id)
	check(after == 0, "a rejected piece and the run result request no Abomination cue")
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
		"quake tell, strike, charge onset and emergence are each admitted and playing under that load (%d)" % admitted)
	quiet_audio()


# ---------------------------------------------------------------- exports --

func _out_folder() -> String:
	# --out is REQUIRED and must be an absolute folder OUTSIDE the project.
	var folder := ""
	for argument in OS.get_cmdline_user_args():
		if argument.begins_with("--out="):
			folder = argument.trim_prefix("--out=")
	var project := ProjectSettings.globalize_path("res://").simplify_path()
	var absolute := folder.is_absolute_path() and not folder.begins_with("res://") and not folder.begins_with("user://")
	var outside := absolute and not folder.simplify_path().to_lower().begins_with(project.to_lower())
	check(outside, "--out=%s is an absolute folder outside the project (%s)" % [folder, project])
	if not outside:
		return ""
	DirAccess.make_dir_recursive_absolute(folder)
	return folder


func _export(sfx: Dictionary) -> void:
	begin("export")
	var folder := _out_folder()
	if folder.is_empty():
		return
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
	# The charge under weapon fire with a poison onset: roar tell, the real
	# 1.0 s windup, the onset; pistol every 0.25 s, shotgun every 0.7 s.
	var mix_a: Array = []
	for index in range(10):
		mix_a.append([0.05 + 0.25 * float(index), &"gun_shot"])
	for index in range(3):
		mix_a.append([0.3 + 0.7 * float(index), &"shotgun_blast"])
	mix_a.append_array([[0.0, &"boss_roar"], [1.0, &"boss_charge"], [0.6, &"puddle_hiss"], [1.6, &"puddle_bubble"]])
	entries.append(_export_mix(sfx, folder, "charge_under_fire",
		"Boss roar tell, the charge onset after the real 1.0 s windup, Pistol every 0.25 s, Shotgun every 0.7 s, a poison onset and one bubble",
		mix_a, {&"boss_roar": 1, &"boss_charge": 1}))
	# The Grave Quake beside lava and poison under scythe swings: tell, the
	# three real ring beats (1.4 / 1.9 / 2.4 s), a duplicate ring request, a
	# slam's pulse and a poison bubble.
	var mix_b: Array = []
	for index in range(5):
		mix_b.append([0.1 + 0.55 * float(index), &"scythe_swing"])
	mix_b.append_array([[0.0, TELL], [1.4, STRIKE], [1.4, STRIKE], [1.9, STRIKE], [2.4, STRIKE], [0.9, &"boss_pulse"],
		[1.2, &"puddle_hiss"], [2.0, &"puddle_bubble"]])
	entries.append(_export_mix(sfx, folder, "quake_lava_poison_scythe",
		"Quake tell and its three ring strikes (a same-frame twin is throttled), a lava pulse, poison onset / bubble and scythe swings every 0.55 s",
		mix_b, {TELL: 1, STRIKE: 3}))
	var path := folder.path_join("manifest.json")
	var handle := FileAccess.open(path, FileAccess.WRITE)
	check(handle != null, "manifest written")
	if handle != null:
		handle.store_string(JSON.stringify({"generator": "tests/audio/abomination_pixel_audio.gd", "sample_rate": SAMPLE_RATE,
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
	check(all_started, "%s: every Abomination cue starts as often as its real events %s (got %s)" % [file_name, str(want), str(counts)])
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
