extends SceneTree

# ---------------------------------------------------------------------------
# PURSUER PIXEL AUDIO (Pursuer pixel-art pass): the ten re-layered Gravebound Pursuer cues
# (pursuer_warning, pursuer_emerge, pursuer_burrow, pursuer_cleave_tell,
# pursuer_cleave, pursuer_furrow_tell, pursuer_furrow_erupt,
# pursuer_ring_tell, pursuer_ring_erupt, pursuer_phase2), their real routing
# through a REAL director hunter, its real transitions and the real
# HazardField, the real 16-voice pool and offline exports.
#
#   catalog  the ten cues keep EVERY playback field (only "layers" changed;
#            3..12 pulse / triangle / noise layers); pursuer_death is a
#            byte-equivalent dictionary; the bank still has 133 SFX and its
#            global peaks
#   pcm      deterministic render (seeded noise), exact frame count, finite,
#            peak exactly SFX_PEAK without 16-bit clipping, silent first / last
#            sample, ONSET (first ms) and TAIL envelopes, small DC; window fit
#            (each tell inside its real warning, the furrow eruption inside the
#            0.15 s stagger, the ring eruption inside the 0.35 s ring beat,
#            burrow / emerge / raise inside their phases); the character by
#            energy spectra, envelopes and narrow-band (Goertzel) partials:
#            two funeral tolls D3 then A2 (arrival), rising tolls A3 C4 E4
#            (ring tell), a crackle that brightens (furrow tell), a two-step
#            rib rise (ring eruption), a sharp cut heavier than the Saint's
#            airy lunge (cleave), sand grains leading the emergence and a
#            darkening burrow
#   arena    the REAL callers (data / recipes / phase-2 constant); a REAL
#            director hunter: one warning + one emergence; per cleave one tell
#            and ONE cut at its field activation; per furrow one tell and one
#            eruption per staggered segment; per ring one tell and ONE grouped
#            eruption per ring beat (six activations, three beats); one raise
#            at phase 2; the phase-2 combo plays ONE fresh furrow tell; nothing
#            while paused; a death in the cleave WARNING plays no cut and only
#            the untouched death cue; one burrow, the director's one
#            relocation warning and one emergence per real relocation; nothing
#            after the result
#   pool     the 16-voice pool saturated by enemy / decorative / weapon voices:
#            the cut, the ring eruption, the emergence, the arrival warning and
#            the cleave tell, then the furrow tell, are each admitted and playing
#   export   one_shot_<id>.wav for the ten cues at mix gain and two short
#            encounter mixes through an offline copy of GameAudio's group
#            interval / voice rules: the UNSCALED sum (no post-gain; a raw
#            peak above -1 dBFS fails), event times derived from the effective
#            runtime timings and bound to the cue starts the arena run measured;
#            manifest.json beside them. OFFLINE LIMITS: no pitch jitter, no
#            global pool, no bus limiter. The exported files still need a human
#            listening review; numbers are not a listening approval.
#
# STAGING: tests/support/pursuer_fixture.gd (real director hunter slot,
# debug_next_pattern at legal ranges, screen gate forced, cooldown zeroed,
# phase 2 by one real attributed hit); immune player, spawning off.
#
#   <godot_console.exe> --headless --path . --audio-driver Dummy --max-fps 60 \
#       --script res://tests/audio/pursuer_pixel_audio.gd -- --out=<absolute folder OUTSIDE the project>
# (--max-fps 60 ONLY. Do NOT add --fixed-fps: it disables real-time
# synchronization, so GameAudio's wall-clock min_interval drops valid cues.)
# Prints "SECTION ...", "info:", "WROTE ..." and "PURSUER PIXEL AUDIO files=N
# CHECKS=N FAILURES=M sections=K/K"; exits 1 on failure (a missing or
# in-project --out fails the export section). All four persistence leases;
# settings / profile files compared by SHA-256; every SFX voice and the music
# are stopped and the streams get time to release before quit(). No arena
# node is kept across scenes; a dead boss is never touched after its death
# frame (is_instance_valid guards).
# ---------------------------------------------------------------------------

const Fixture := preload("res://tests/support/pursuer_fixture.gd")
const DamageSource := preload("res://scripts/combat/damage_source.gd")
const BANK_PATH := "res://scripts/audio/sound_bank.gd"
const SYNTH_PATH := "res://scripts/audio/retro_synth.gd"
const ARENA_SCENE := "res://scenes/run/arena.tscn"
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const PURSUER_BOSS := "res://data/bosses/gravebound_pursuer.tres"
const PURSUER_ENEMY := "res://data/enemies/gravebound_pursuer.tres"
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
const SAMPLE_RATE := 22050
const SFX_PEAK := 0.8
const SFX_COUNT := 133
const PAD_SECONDS := 0.01
const TAIL_PAD := 200
const FIRST_MS_PEAK := 0.3
const OUTPUT_CEILING := 0.891
const ONE_SHOTS: Array[StringName] = [&"pursuer_warning", &"pursuer_emerge", &"pursuer_burrow", &"pursuer_cleave_tell",
	&"pursuer_cleave", &"pursuer_furrow_tell", &"pursuer_furrow_erupt", &"pursuer_ring_tell", &"pursuer_ring_erupt",
	&"pursuer_phase2"]
# Every Pursuer id the arena section watches (the ten + the untouched death).
const WATCHED: Array[StringName] = [&"pursuer_warning", &"pursuer_emerge", &"pursuer_burrow", &"pursuer_cleave_tell",
	&"pursuer_cleave", &"pursuer_furrow_tell", &"pursuer_furrow_erupt", &"pursuer_ring_tell", &"pursuer_ring_erupt",
	&"pursuer_phase2", &"pursuer_death"]
# The playback fields of these cues (the pixel-art re-layering changed only their layers).
const KEPT_FIELDS := {
	&"pursuer_warning": {"volume_db": -9.0, "group": &"boss_alert", "max_voices": 1, "min_interval": 1.0, "steal": false,
		"priority": 2, "gameplay": true},
	&"pursuer_emerge": {"volume_db": -8.0, "pitch_jitter": 0.03, "group": &"boss_body", "max_voices": 1, "min_interval": 0.5,
		"steal": true, "priority": 1, "gameplay": true},
	&"pursuer_burrow": {"volume_db": -10.0, "group": &"boss_body", "max_voices": 1, "min_interval": 0.5, "steal": true,
		"priority": 1, "gameplay": true},
	&"pursuer_cleave_tell": {"volume_db": -9.0, "pitch_jitter": 0.02, "group": &"boss_tell", "max_voices": 1, "min_interval": 0.3,
		"steal": true, "priority": 1, "gameplay": true},
	&"pursuer_cleave": {"volume_db": -8.0, "pitch_jitter": 0.04, "group": &"boss_attack", "max_voices": 2, "min_interval": 0.1,
		"steal": true, "priority": 1, "gameplay": true},
	&"pursuer_furrow_tell": {"volume_db": -10.0, "group": &"boss_tell", "max_voices": 1, "min_interval": 0.3, "steal": true,
		"priority": 1, "gameplay": true},
	&"pursuer_furrow_erupt": {"volume_db": -11.0, "pitch_jitter": 0.08, "group": &"boss_pulse", "max_voices": 1,
		"min_interval": 0.12, "steal": true, "priority": 1, "gameplay": true},
	&"pursuer_ring_tell": {"volume_db": -10.0, "group": &"boss_tell", "max_voices": 1, "min_interval": 0.3, "steal": true,
		"priority": 1, "gameplay": true},
	&"pursuer_ring_erupt": {"volume_db": -10.0, "pitch_jitter": 0.05, "group": &"boss_pulse", "max_voices": 1,
		"min_interval": 0.15, "steal": true, "priority": 1, "gameplay": true},
	&"pursuer_phase2": {"volume_db": -8.0, "group": &"boss_alert", "max_voices": 1, "min_interval": 1.0, "steal": true,
		"priority": 2, "gameplay": true},
}
# pursuer_death exactly as shipped before the pixel-art re-layering (byte-equivalent).
const UNTOUCHED := {
	&"pursuer_death": {
		"volume_db": -6.0, "group": &"boss_death", "max_voices": 1, "min_interval": 0.5,
		"steal": true, "priority": 2, "gameplay": true,
		"layers": [
			{"wave": "pulse", "duty": 0.25, "f0": 700.0, "f1": 380.0, "len": 0.35, "vol": 0.25, "decay": 6.0, "attack": 0.001},
			{"wave": "noise", "f0": 22050.0, "lp0": 3500.0, "lp1": 160.0, "len": 1.9, "vol": 0.55, "attack": 0.02, "release": 0.7, "seed": 0x5A11},
			{"wave": "pulse", "duty": 0.5, "f0": 90.0, "f1": 30.0, "at": 0.2, "len": 1.4, "vol": 0.35, "vib_rate": 6.0, "vib_depth": 0.05, "attack": 0.05, "release": 0.5},
			{"wave": "triangle", "note": 38, "at": 1.1, "len": 1.4, "vol": 0.5, "decay": 1.2, "release": 0.6},
		],
	},
}
const S_APPROACH := Fixture.S_APPROACH
const S_WINDUP := Fixture.S_WINDUP
const S_RECOVERY := Fixture.S_RECOVERY
const S_BURROW := Fixture.S_BURROW
const S_EMERGE := Fixture.S_EMERGE
const S_DEATH := Fixture.S_DEATH
const FILL: Array[StringName] = [&"tank_roar", &"scorpion_burrow", &"tank_death", &"powder_blast", &"vulture_dive",
	&"walker_death", &"ricochet", &"runner_death", &"steady_ready", &"crit_hit", &"jackal_lunge", &"gun_shot", &"gun_shot",
	&"gun_shot", &"powder_mark_set", &"bleed_rend"]
const FILL_GAP := 0.04
# Different groups, 20 ms apart; the furrow tell after the boss_tell interval.
const ADMITTED := [[&"pursuer_cleave", 0.0], [&"pursuer_ring_erupt", 0.02], [&"pursuer_emerge", 0.02],
	[&"pursuer_warning", 0.02], [&"pursuer_cleave_tell", 0.02], [&"pursuer_furrow_tell", 0.35]]
const PURSUER_SCRIPT := "res://scripts/enemies/gravebound_pursuer.gd"
const PURSUER_TUNING := "res://data/bosses/gravebound_pursuer_tuning.tres"
# Mix-timeline binding: every mix gap may differ from the gap measured on the
# real arena run by at most this many physics ticks (tick-quantised field /
# director updates). Stale nominal values (0.25 s cut, 0.9 s + 0.7 s
# relocation) miss by far more.
const BIND_TICKS := 5
# Checks a passing run executes per section (counted from the source):
#   catalog 10 x 2 + 2; pcm 10 x 7 + 7; arena 14; pool 2;
#   export 1 + 3 (timeline: data == live, combo bound, ring / relocation bound) + 10 + 2 x 4 + 1.
const SECTION_MINIMUMS := {"catalog": 22, "pcm": 77, "arena": 14, "pool": 2, "export": 23}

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
# Effective timings read from the REAL arena boss (its sanitized tuning, its
# recipes, its BossDefinition) and the physics frames at which the arena run's
# Pursuer cues actually started (per scenario: id -> {first, last, count}).
var live_timeline := {}
var stamps := {"combo": {}, "ring": {}, "relocation": {}}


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
	var settings_stamps := _file_stamps()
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
	check(_file_stamps() == settings_stamps, "the real input/locale/audio/progress files are byte-identical (SHA-256)")
	var complete := 0
	for section_name: String in SECTION_MINIMUMS:
		var count := int(section_counts.get(section_name, 0))
		print("SECTION %s checks=%d" % [section_name, count])
		if count < int(SECTION_MINIMUMS[section_name]):
			failures += 1
			print("FAIL: SECTION INCOMPLETE %s (%d < %d)" % [section_name, count, int(SECTION_MINIMUMS[section_name])])
		else:
			complete += 1
	print("PURSUER PIXEL AUDIO files=%d CHECKS=%d FAILURES=%d sections=%d/%d" % [files, checks, failures, complete,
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


func played_all() -> Dictionary:
	var result := {}
	for id: StringName in WATCHED:
		result[id] = played(id)
	return result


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
		var valid := layers.size() >= 3 and layers.size() <= 12
		for layer: Dictionary in layers:
			if not ["pulse", "triangle", "noise"].has(String(layer.get("wave", "pulse"))) or float(layer.get("len", 0.0)) <= 0.0:
				valid = false
		check(valid, "%s: %d original synth layers (pulse / triangle / noise only, no sample asset)" % [id, layers.size()])
	var untouched := true
	for id: StringName in UNTOUCHED:
		untouched = untouched and sfx.get(id, {}) == UNTOUCHED[id]
	check(untouched, "pursuer_death is a byte-equivalent dictionary (untouched)")
	var constants: Dictionary = bank.get_script_constant_map()
	check(sfx.size() == SFX_COUNT and float(constants.get("SFX_PEAK", 0.0)) == SFX_PEAK
		and float(constants.get("MUSIC_PEAK", 0.0)) == 0.6, "no cue added or removed (%d SFX) and the global peaks are unchanged" % sfx.size())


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


func _partial(pcm: PackedFloat32Array, hz: float) -> float:
	# Goertzel power at `hz` (Hann window), normalised by the slice energy: the
	# share of a NARROW partial (a bell toll) in the slice.
	var count := pcm.size()
	if count < 8:
		return 0.0
	var coefficient := 2.0 * cos(TAU * hz / SAMPLE_RATE)
	var s1 := 0.0
	var s2 := 0.0
	var energy := 0.0
	for index in range(count):
		var windowed := pcm[index] * (0.5 - 0.5 * cos(TAU * float(index) / float(count - 1)))
		energy += windowed * windowed
		var s0 := windowed + coefficient * s1 - s2
		s2 = s1
		s1 = s0
	var power := s1 * s1 + s2 * s2 - coefficient * s1 * s2
	return power / maxf(energy * float(count) * 0.5, 1.0e-12)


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


func _test_pcm(sfx: Dictionary) -> void:
	begin("pcm")
	var rendered := {}
	for id: StringName in ONE_SHOTS:
		var spec: Dictionary = sfx.get(id, {})
		var length := 0.0
		for layer: Dictionary in spec.get("layers", []):
			length = maxf(length, float(layer.get("at", 0.0)) + float(layer.get("len", 0.1)))
		var expected := maxi(1, ceili((length + PAD_SECONDS) * SAMPLE_RATE))
		var pcm: PackedFloat32Array = bank.render_sfx(id)
		rendered[id] = pcm
		check(pcm == bank.render_sfx(id) and pcm.size() == expected, "%s: deterministic (seeded), %d frames (expected %d)" % [id, pcm.size(), expected])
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
		check(pcm.size() > 0 and absf(pcm[0]) <= 0.0000001 and absf(pcm[pcm.size() - 1]) <= 0.0000001, "%s: silent first and last sample" % id)
		var first_ms := _peak(pcm, 0, 22)
		check(first_ms <= FIRST_MS_PEAK, "%s: ONSET envelope, the first millisecond ramps in (peak %.4f)" % [id, first_ms])
		var tail_peak := _peak(pcm, pcm.size() - TAIL_PAD, pcm.size())
		var sound_end := pcm.size() - 220
		var fade := _rms(pcm, sound_end - 110, sound_end)
		check(tail_peak <= 0.000001 and fade <= 0.15 * SFX_PEAK,
			"%s: TAIL envelope, the last 5 ms of sound fade (rms %.4f) into a silent pad" % [id, fade])
		check(absf(total / float(maxi(pcm.size(), 1))) <= 0.1, "%s: no large DC offset" % id)
		var spectrum := _spectrum(pcm)
		print("info: pcm %s frames=%d sound_s=%.3f first_ms=%.4f first20ms_peak=%.4f fade_rms=%.4f centroid=%.0f Hz above_2k=%.4f below_500=%.4f"
			% [id, pcm.size(), float(pcm.size()) / SAMPLE_RATE - PAD_SECONDS, first_ms, _peak(pcm, 0, 441), fade,
			float(spectrum["centroid"]), float(spectrum["above_2k"]), float(spectrum["below_500"])])
	# WINDOW FIT on the SOUNDING length (frames minus the silent 10 ms pad).
	var sound_of := func(id: StringName) -> float:
		return float((rendered[id] as PackedFloat32Array).size()) / SAMPLE_RATE - PAD_SECONDS
	var boss := (load(PURSUER_BOSS) as BossDefinition).sanitized()
	var tune := (load("res://data/bosses/gravebound_pursuer_tuning.tres") as PursuerTuning).sanitized()
	var fits := {
		&"pursuer_cleave_tell": tune.cleave_windup_seconds, &"pursuer_cleave": tune.cleave_active_seconds + 0.1,
		&"pursuer_furrow_tell": tune.furrow_warning_seconds, &"pursuer_furrow_erupt": tune.furrow_stagger_seconds,
		&"pursuer_ring_tell": tune.ring_warning_seconds, &"pursuer_ring_erupt": tune.ring_stagger_seconds,
		&"pursuer_burrow": boss.burrow_seconds, &"pursuer_emerge": boss.emerge_seconds,
		&"pursuer_warning": boss.arrival_warning_seconds, &"pursuer_phase2": tune.phase2_raise_seconds}
	var misfits := PackedStringArray()
	for id: StringName in fits:
		if float(sound_of.call(id)) > float(fits[id]) + 0.0001:
			misfits.append("%s %.3f > %.3f" % [id, float(sound_of.call(id)), float(fits[id])])
	check(misfits.is_empty(), "window fit: every tell ends inside its real warning, the furrow eruption inside the %.2f s stagger, the ring eruption inside the %.2f s ring beat, burrow / emerge / raise inside their phases (%s)"
		% [tune.furrow_stagger_seconds, tune.ring_stagger_seconds, ", ".join(misfits)])
	# ARRIVAL: two slow funeral tolls, D3 (146.83 Hz) then A2 (110 Hz).
	var warning: PackedFloat32Array = rendered[&"pursuer_warning"]
	var first_toll := _slice(warning, 0.05, 0.95)
	var second_toll := _slice(warning, 1.05, 1.95)
	var d3_first := _partial(first_toll, 146.83)
	var a2_first := _partial(first_toll, 110.0)
	var d3_second := _partial(second_toll, 146.83)
	var a2_second := _partial(second_toll, 110.0)
	print("info: warning tolls D3/A2 first %.4f/%.4f second %.4f/%.4f" % [d3_first, a2_first, d3_second, a2_second])
	check(d3_first > 2.0 * a2_first and a2_second > 2.0 * d3_second,
		"the arrival keeps its two funeral tolls: D3 dominant in the first, A2 in the second")
	# RING TELL: three knock-toll pairs whose tolls rise A3 C4 E4.
	var ring_tell: PackedFloat32Array = rendered[&"pursuer_ring_tell"]
	var tolls := [[0.1, 0.34, 220.0, 261.63], [0.45, 0.69, 261.63, 329.63], [0.8, 1.04, 329.63, 220.0]]
	var rising := true
	var toll_info := PackedStringArray()
	for entry: Array in tolls:
		var window := _slice(ring_tell, float(entry[0]), float(entry[1]))
		var own := _partial(window, float(entry[2]))
		var other := _partial(window, float(entry[3]))
		toll_info.append("%.0f Hz %.4f vs %.0f Hz %.4f" % [float(entry[2]), own, float(entry[3]), other])
		rising = rising and own > 2.0 * other
	print("info: ring tell tolls %s" % "; ".join(toll_info))
	check(rising, "the ring tell's three tolls rise A3 -> C4 -> E4, each dominant in its own 0.35 s beat")
	# FURROW TELL: the ground crackle brightens as it runs away (LFSR clocks
	# 1.5 -> 5.4 kHz): the last grain carries far more energy above 2 kHz.
	var furrow_tell: PackedFloat32Array = rendered[&"pursuer_furrow_tell"]
	var first_grain := _spectrum(_slice(furrow_tell, 0.08, 0.13))
	var last_grain := _spectrum(_slice(furrow_tell, 1.12, 1.17))
	print("info: furrow tell grain above_2k first %.4f last %.4f" % [float(first_grain["above_2k"]), float(last_grain["above_2k"])])
	check(float(last_grain["above_2k"]) > 2.0 * float(first_grain["above_2k"]),
		"the furrow tell is an ASCENDING crackle: the last grain is clearly brighter than the first")
	# RING ERUPTION: a light clack, then one 12 fps frame later the heavy rise.
	var ring_erupt: PackedFloat32Array = rendered[&"pursuer_ring_erupt"]
	var light := _rms_at(ring_erupt, 0.0, 0.07)
	var heavy := _rms_at(ring_erupt, 0.083, 0.15)
	print("info: ring eruption light rms %.4f heavy rms %.4f ratio %.3f" % [light, heavy, heavy / maxf(light, 1.0e-12)])
	check(light >= 0.05 and heavy > 1.3 * light, "the ring eruption rises in two steps like the drawings (light clack, then the heavy rise)")
	# CLEAVE: a sharp cut, heavier (more low energy) than the Saint's airy lunge.
	var cleave: PackedFloat32Array = rendered[&"pursuer_cleave"]
	var cleave_spectrum := _spectrum(cleave)
	var lunge_spectrum := _spectrum(bank.render_sfx(&"saint_lunge"))
	print("info: cleave first20ms_peak=%.4f below_500 %.3f vs saint_lunge %.3f" % [_peak(cleave, 0, 441),
		float(cleave_spectrum["below_500"]), float(lunge_spectrum["below_500"])])
	check(_peak(cleave, 0, 441) >= 0.45 * SFX_PEAK and float(cleave_spectrum["below_500"]) > float(lunge_spectrum["below_500"]),
		"the cleave is a sharp, short HEAVY cut: fast onset and more low energy than the Saint's airy lunge")
	# RELOCATION material: sand grains lead the emergence; the burrow darkens.
	var emerge: PackedFloat32Array = rendered[&"pursuer_emerge"]
	var grains := _spectrum(_slice(emerge, 0.0, 0.08))
	var heave := _spectrum(_slice(emerge, 0.3, 0.6))
	var burrow: PackedFloat32Array = rendered[&"pursuer_burrow"]
	var early := _spectrum(_slice(burrow, 0.05, 0.3))
	var late := _spectrum(_slice(burrow, 0.5, 0.75))
	print("info: emerge grains above_2k %.3f vs heave %.3f; burrow centroid %.0f -> %.0f Hz" % [float(grains["above_2k"]),
		float(heave["above_2k"]), float(early["centroid"]), float(late["centroid"])])
	check(float(grains["above_2k"]) > float(heave["above_2k"]) and float(late["centroid"]) < float(early["centroid"]),
		"restrained grave sand: grains lead the emergence; the burrow darkens as it sinks")


# ------------------------------------------------------------------ arena --

func _arena(seed_value: int) -> Node:
	paused = false
	gp.end_debug_lease()
	gp.begin_debug_lease()
	session.selected_character = 0
	session.selected_mode = 0
	session.selected_map_id = &"desert_dunes"
	session.set_ultimate(0, &"")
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


func _delta(before: Dictionary) -> Dictionary:
	var result := {}
	for id: StringName in WATCHED:
		var moved := played(id) - int(before.get(id, 0))
		if moved != 0:
			result[id] = moved
	return result


func _activations(field: Node) -> int:
	return int(field.get("activation_cues"))


func _wait_activations(field: Node, target: int, max_ticks: int) -> void:
	for tick in range(max_ticks):
		if _activations(field) >= target:
			return
		await physics_frame


func _stamp(before: Dictionary, into: Dictionary) -> void:
	# Read-only: the current physics frame of every watched cue's first and
	# latest start since `before`.
	var frame := Engine.get_physics_frames()
	for id: StringName in WATCHED:
		var moved := played(id) - int(before.get(id, 0))
		if moved <= 0:
			continue
		var entry: Dictionary = into.get(id, {})
		if not entry.has("first"):
			entry["first"] = frame
		if int(entry.get("count", 0)) != moved:
			entry["last"] = frame
			entry["count"] = moved
		into[id] = entry


func _wait_activations_stamped(field: Node, target: int, max_ticks: int, before: Dictionary, into: Dictionary) -> void:
	# _wait_activations plus _stamp on every tick (same wait, same exit).
	for tick in range(max_ticks):
		_stamp(before, into)
		if _activations(field) >= target:
			return
		await physics_frame
	_stamp(before, into)


func _wait_state_stamped(actor: Node3D, wanted: int, max_ticks: int, before: Dictionary, into: Dictionary) -> bool:
	# Fixture.wait_state plus _stamp on every tick (same wait, same result).
	for index in range(max_ticks):
		_stamp(before, into)
		if not is_instance_valid(actor):
			return false
		if int(actor.get("state")) == wanted:
			return true
		await physics_frame
	_stamp(before, into)
	return is_instance_valid(actor) and int(actor.get("state")) == wanted


func _test_arena() -> void:
	begin("arena")
	quiet_audio()
	var arena: Node = await _arena(4501)
	quiet_audio()
	var boss: Node3D = await Fixture.spawn(self, arena)
	if boss == null:
		check(false, "a real director hunter for the arena section")
		return
	# The real callers: boss data (tells / relocation), the recipes the boss
	# built from its tuning (activation cues), the enemy's death cue and the
	# phase-2 constant.
	var definition := boss.get("boss") as BossDefinition
	var enemy_data := load(PURSUER_ENEMY) as EnemyDefinition
	var tells := {}
	var no_attack_sound := true
	for pattern in definition.patterns:
		tells[pattern.id] = pattern.telegraph_sound
		no_attack_sound = no_attack_sound and pattern.attack_sound == &""
	var recipes_ok := true
	for entry: Array in [[&"cleave_hazard", &"pursuer_cleave"], [&"furrow_hazard", &"pursuer_furrow_erupt"],
			[&"ring_hazard", &"pursuer_ring_erupt"]]:
		var recipe := boss.get(String(entry[0])) as HazardDefinition
		recipes_ok = recipes_ok and recipe != null and recipe.activation_sound == StringName(entry[1]) and recipe.ambient_sound == &""
	live_timeline = _timeline(boss.get("tune") as PursuerTuning, boss.get("cleave_hazard") as HazardDefinition,
		boss.get("furrow_hazard") as HazardDefinition, boss.get("ring_hazard") as HazardDefinition, definition)
	var phase2_constant: Variant = (boss.get_script() as Script).get_script_constant_map().get("PHASE2_SOUND", &"")
	check(tells.get(Fixture.CLEAVE, &"") == &"pursuer_cleave_tell" and tells.get(Fixture.FURROW, &"") == &"pursuer_furrow_tell"
		and tells.get(Fixture.RING, &"") == &"pursuer_ring_tell" and no_attack_sound and recipes_ok
		and definition.warning_sound == &"pursuer_warning" and definition.emerge_sound == &"pursuer_emerge"
		and definition.burrow_sound == &"pursuer_burrow" and enemy_data.death_sound == &"pursuer_death"
		and StringName(phase2_constant) == &"pursuer_phase2",
		"the ten ids are exactly the real callers' cues (warning, emerge, burrow, three tells, three field activations, the phase-2 raise)")
	check(played(&"pursuer_warning") == 1 and played(&"pursuer_emerge") == 1 and _delta({}).size() == 2,
		"a real director hunter: ONE arrival warning and ONE emergence, nothing else (%s)" % str(_delta({})))
	var field: Node = arena.hazards
	# CLEAVE: the tell at WINDUP entry, ONE cut at the field activation.
	var before := played_all()
	var activations := _activations(field)
	var stale := int(field.get("stale_activation_skips"))
	var started := await Fixture.force(self, arena, boss, Fixture.CLEAVE, Fixture.CLEAVE_RANGE, Fixture.CLEAVE_BEARING)
	check(started and _delta(before) == {&"pursuer_cleave_tell": 1}, "cleave WINDUP entry: exactly one cleave tell (%s)" % str(_delta(before)))
	await _wait_activations(field, activations + 1, 200)
	await Fixture.wait_state(self, boss, S_RECOVERY, 200)
	await physics(30)
	check(_activations(field) - activations == 1 and int(field.get("stale_activation_skips")) == stale
		and _delta(before) == {&"pursuer_cleave_tell": 1, &"pursuer_cleave": 1},
		"one sector activation: exactly one cut; ATTACK / RECOVERY add nothing (%s)" % str(_delta(before)))
	# FURROW: one tell, one eruption per staggered segment (0.15 s apart, the
	# boss_pulse group's 0.12 s interval keeps every beat).
	await Fixture.wait_state(self, boss, S_APPROACH, 600)
	before = played_all()
	activations = _activations(field)
	var tune: PursuerTuning = boss.get("tune")
	started = await Fixture.force(self, arena, boss, Fixture.FURROW, Fixture.FURROW_RANGE, Fixture.FURROW_BEARING)
	await _wait_activations(field, activations + tune.furrow_segments, 300)
	await physics(6)
	check(started and _activations(field) - activations == tune.furrow_segments
		and _delta(before) == {&"pursuer_furrow_tell": 1, &"pursuer_furrow_erupt": tune.furrow_segments},
		"a furrow: one tell and one eruption per staggered segment (%d activations) (%s)" % [_activations(field) - activations,
		str(_delta(before))])
	# RING: one tell, ONE grouped eruption per ring beat (the twin arcs of a
	# ring activate on the same tick and merge in the group interval).
	await Fixture.wait_state(self, boss, S_APPROACH, 600)
	before = played_all()
	activations = _activations(field)
	started = await Fixture.force(self, arena, boss, Fixture.RING, Fixture.RING_RANGE, Fixture.RING_BEARING)
	await _wait_activations_stamped(field, activations + tune.ring_pieces(), 300, before, stamps["ring"])
	await physics(6)
	check(started and _activations(field) - activations == tune.ring_pieces()
		and _delta(before) == {&"pursuer_ring_tell": 1, &"pursuer_ring_erupt": tune.ring_radii.size()},
		"a ring: one tell and ONE eruption per ring beat for %d arcs (%s)" % [tune.ring_pieces(), str(_delta(before))])
	# Paused: nothing advances, nothing plays.
	await Fixture.wait_state(self, boss, S_APPROACH, 600)
	before = played_all()
	Fixture.prepare(arena, boss, Fixture.CLEAVE, Fixture.CLEAVE_RANGE, Fixture.CLEAVE_BEARING)
	paused = true
	await frames(30)
	check(_delta(before).is_empty() and int(boss.get("state")) == S_APPROACH, "a paused tree requests no Pursuer cue")
	paused = false
	# The prepared cleave runs to its end before the phase-2 checks.
	await Fixture.wait_state(self, boss, S_WINDUP, 240)
	await Fixture.wait_state(self, boss, S_RECOVERY, 300)
	await Fixture.wait_state(self, boss, S_APPROACH, 600)
	# PHASE 2: one real attributed hit; the boss's next tick raises the blade.
	before = played_all()
	Fixture.enter_phase2(boss)
	await physics(3)
	check(bool(boss.call("is_phase2")) and _delta(before) == {&"pursuer_phase2": 1},
		"phase 2: exactly one raise cue on the real switch (%s)" % str(_delta(before)))
	# COMBO: cleave, then ONE fresh furrow warning with its own tell.
	before = played_all()
	activations = _activations(field)
	started = await Fixture.force(self, arena, boss, Fixture.CLEAVE, Fixture.CLEAVE_RANGE, Fixture.CLEAVE_BEARING)
	for tick in range(900):
		_stamp(before, stamps["combo"])
		if int(boss.get("combos_started")) >= 1 and int(boss.get("state")) == S_RECOVERY \
				and _activations(field) - activations >= 1 + tune.furrow_segments:
			break
		await physics_frame
	await physics(6)
	check(started and int(boss.get("combos_started")) == 1 and _activations(field) - activations == 1 + tune.furrow_segments
		and _delta(before) == {&"pursuer_cleave_tell": 1, &"pursuer_cleave": 1, &"pursuer_furrow_tell": 1,
		&"pursuer_furrow_erupt": tune.furrow_segments},
		"the phase-2 combo: one cleave tell and cut, then ONE fresh furrow tell and its eruptions (%s)" % str(_delta(before)))
	# DEATH in the cleave WARNING: no cut, no combo tell; only the death cue.
	await Fixture.wait_state(self, boss, S_APPROACH, 600)
	started = await Fixture.force(self, arena, boss, Fixture.CLEAVE, Fixture.CLEAVE_RANGE, Fixture.CLEAVE_BEARING)
	await physics(10)
	before = played_all()
	activations = _activations(field)
	# The lethal hit sets DEATH synchronously and emits `defeated`; the corpse
	# may be freed later. Capture state and signal at once, then never touch a
	# possibly freed node again.
	var defeated_emits := [0]
	boss.connect(&"defeated", func(_enemy: Node) -> void: defeated_emits[0] = int(defeated_emits[0]) + 1)
	var killed := bool(boss.call("take_attributed_hit", float(boss.get("health")) + 1.0, DamageSource.PROJECTILE))
	var death_state := int(boss.get("state"))
	var signalled := int(defeated_emits[0])
	boss = null
	await physics(120)
	print("info: warning death killed=%s state=%d defeated=%d activations=%d delta=%s" % [str(killed), death_state, signalled,
		_activations(field) - activations, str(_delta(before))])
	check(started and killed and death_state == S_DEATH and signalled == 1 and _activations(field) == activations
		and _delta(before) == {&"pursuer_death": 1},
		"a death in the cleave WARNING: no cut, no combo tell, no activation; only the untouched death cue (%s)" % str(_delta(before)))
	# RELOCATION: a fresh hunter leashed by its own relocate timer.
	var second: Node = await _arena(4502)
	quiet_audio()
	var other: Node3D = await Fixture.spawn(self, second)
	check(other != null, "a second real director hunter for the relocation")
	if other == null:
		return
	before = played_all()
	var other_definition := other.get("boss") as BossDefinition
	var burrowed := false
	for tick in range(roundi(other_definition.relocate_seconds * 60.0) + 240):
		_stamp(before, stamps["relocation"])
		Fixture.place_player(second, other, other_definition.relocate_distance + 6.0, 90.0)
		if int(other.get("state")) == S_BURROW:
			burrowed = true
			break
		await physics_frame
	check(burrowed and _delta(before) == {&"pursuer_burrow": 1}, "the real BURROW: exactly one burrow cue (%s)" % str(_delta(before)))
	var emerged := await _wait_state_stamped(other, S_EMERGE, 600, before, stamps["relocation"])
	await physics(2)
	# The director's relocation warning replays the boss's warning_sound once
	# (existing BossDirector behaviour), then emerge_at plays one emergence.
	check(emerged and _delta(before) == {&"pursuer_burrow": 1, &"pursuer_warning": 1, &"pursuer_emerge": 1},
		"the relocation: one burrow, the director's one relocation warning and exactly one emergence (%s)" % str(_delta(before)))
	# Result: nothing after it.
	await Fixture.wait_state(self, other, S_APPROACH, 300)
	second.finish_run(false, &"hit")
	await frames(4)
	before = played_all()
	await frames(60)
	check(_delta(before).is_empty(), "nothing plays after the run result (%s)" % str(_delta(before)))
	paused = false
	quiet_audio()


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
		else:
			print("info: pool refused ", id)
	print("info: pool admissions=%d stolen=%d voices=%d" % [admitted, int(ga.stats["stolen"]) - stolen_before,
		int(ga.get_active_voice_count())])
	check(admitted == ADMITTED.size() and int(ga.get_active_voice_count()) <= 16,
		"cut, ring eruption, emergence, warning and cleave tell, then the furrow tell, are each admitted and playing under that load (%d)" % admitted)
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


func _piece_warning(recipe: HazardDefinition, extra: float) -> float:
	# InfectiousPuddle.configure: the sanitized recipe's warning plus the
	# piece's sanitized (bounded) extra_warning.
	var shape := HazardShape.lane(Vector2.ZERO, 0.0, 1.0, 0.5)
	shape.extra_warning = extra
	return recipe.sanitized().warning_seconds + shape.sanitized().extra_warning


func _timeline(tune: PursuerTuning, cleave: HazardDefinition, furrow: HazardDefinition, ring: HazardDefinition,
		definition: BossDefinition) -> Dictionary:
	# Effective offsets as the runtime applies them (see _export).
	if tune == null or cleave == null or furrow == null or ring == null or definition == null:
		return {}
	var sane := definition.sanitized()
	var furrow_erupt: Array = []
	for index in range(tune.furrow_segments):
		furrow_erupt.append(_piece_warning(furrow, tune.furrow_stagger_seconds * float(index)))
	var ring_beats: Array = []
	for index in range(tune.ring_radii.size()):
		ring_beats.append(_piece_warning(ring, tune.ring_stagger_seconds * float(index)))
	return {"cleave_windup": _piece_warning(cleave, 0.0), "cleave_active": cleave.sanitized().active_seconds,
		"cleave_hold": tune.cleave_active_seconds, "furrow_erupt": furrow_erupt, "furrow_stagger": tune.furrow_stagger_seconds,
		"ring_beats": ring_beats, "ring_arcs_per_beat": tune.ring_gaps_per_ring, "ring_active": ring.sanitized().active_seconds,
		"ring_fade": ring.sanitized().fade_seconds, "burrow": sane.burrow_seconds, "relocate_warning": sane.relocate_warning_seconds}


func _data_timeline() -> Dictionary:
	# The same timeline from the shipped data alone: the sanitized tuning, the
	# recipes built by the boss script's own _make_hazard, the sanitized boss.
	var tune := (load(PURSUER_TUNING) as PursuerTuning).sanitized()
	var pursuer_script: GDScript = load(PURSUER_SCRIPT)
	var cleave := pursuer_script._make_hazard(&"pursuer_cleave", Color.WHITE, tune.cleave_windup_seconds,
		tune.cleave_active_seconds, &"pursuer_cleave") as HazardDefinition
	var furrow := pursuer_script._make_hazard(&"pursuer_furrow", Color.WHITE, tune.furrow_warning_seconds,
		tune.furrow_active_seconds, &"pursuer_furrow_erupt") as HazardDefinition
	var ring := pursuer_script._make_hazard(&"pursuer_ring", Color.WHITE, tune.ring_warning_seconds,
		tune.ring_active_seconds, &"pursuer_ring_erupt") as HazardDefinition
	return _timeline(tune, cleave, furrow, ring, load(PURSUER_BOSS) as BossDefinition)


func _gap(into: Dictionary, from_id: StringName, from_key: String, to_id: StringName, to_key: String, ticks: float) -> float:
	# Seconds between two stamped real cue starts; -1 if either never started.
	if not into.has(from_id) or not into.has(to_id):
		return -1.0
	return float(int((into[to_id] as Dictionary)[to_key]) - int((into[from_id] as Dictionary)[from_key])) / ticks


func _bind(mix_name: String, pairs: Array) -> void:
	# Every [label, mix gap, measured gap] must agree within BIND_TICKS.
	var tolerance := float(BIND_TICKS) / float(Engine.physics_ticks_per_second)
	var off := PackedStringArray()
	var info := PackedStringArray()
	for pair: Array in pairs:
		var mix_gap := float(pair[1])
		var real := float(pair[2])
		info.append("%s mix %.3f real %.3f" % [String(pair[0]), mix_gap, real])
		if real < 0.0 or absf(mix_gap - real) > tolerance + 0.0001:
			off.append(String(pair[0]))
	print("info: timeline %s %s" % [mix_name, "; ".join(info)])
	check(off.is_empty(), "timeline %s: every mix gap matches the real arena cue starts within %d physics ticks (off: %s)"
		% [mix_name, BIND_TICKS, ", ".join(off)])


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
	# EVENT TIMES come from the EFFECTIVE runtime timings (never nominal
	# comments): the boss's sanitized tuning, its recipes as InfectiousPuddle
	# sanitizes them (HazardDefinition active floor 0.5 s; per-piece
	# extra_warning through HazardShape.sanitized) and the sanitized
	# BossDefinition the director uses for the relocation warning. The data
	# timeline must equal the one read from the live arena boss, and every mix
	# gap must match the gap measured between the real cue starts in the arena
	# section.
	var timeline := _data_timeline()
	check(not live_timeline.is_empty() and timeline == live_timeline,
		"timeline: the data-derived effective timings equal the live arena boss's (%s vs %s)" % [str(timeline), str(live_timeline)])
	if timeline.is_empty():
		return
	var ticks := float(Engine.physics_ticks_per_second)
	# A phase-2 Grave Cleave chaining its Death Furrow under weapon fire: the
	# cleave tell, the cut when the sector activates, the FRESH furrow tell
	# once the cleave piece is resolved (HazardField.has_unresolved_kind: its
	# sanitized active time is over, never before the boss's own hold), one
	# eruption per staggered segment; Pistol every 0.25 s, Shotgun every 0.7 s.
	var cleave_windup := float(timeline["cleave_windup"])
	var cut_at := cleave_windup
	var fresh_tell_at := cut_at + maxf(float(timeline["cleave_active"]), float(timeline["cleave_hold"]))
	var furrow_offsets: Array = timeline["furrow_erupt"]
	var mix_a: Array = [[0.0, &"pursuer_cleave_tell"], [cut_at, &"pursuer_cleave"], [fresh_tell_at, &"pursuer_furrow_tell"]]
	for offset: Variant in furrow_offsets:
		mix_a.append([fresh_tell_at + float(offset), &"pursuer_furrow_erupt"])
	var end_a := fresh_tell_at + float(furrow_offsets[furrow_offsets.size() - 1]) + 0.3
	for index in range(ceili((end_a - 0.05) / 0.25)):
		mix_a.append([0.05 + 0.25 * float(index), &"gun_shot"])
	for index in range(ceili((end_a - 0.3) / 0.7)):
		mix_a.append([0.3 + 0.7 * float(index), &"shotgun_blast"])
	var combo := stamps["combo"] as Dictionary
	_bind("cleave_furrow_combo_under_fire", [
		["cleave tell -> cut", cut_at, _gap(combo, &"pursuer_cleave_tell", "first", &"pursuer_cleave", "first", ticks)],
		["cut -> fresh furrow tell", fresh_tell_at - cut_at, _gap(combo, &"pursuer_cleave", "first", &"pursuer_furrow_tell", "first", ticks)],
		["furrow tell -> first eruption", float(furrow_offsets[0]),
			_gap(combo, &"pursuer_furrow_tell", "first", &"pursuer_furrow_erupt", "first", ticks)],
		["first -> last eruption", float(furrow_offsets[furrow_offsets.size() - 1]) - float(furrow_offsets[0]),
			_gap(combo, &"pursuer_furrow_erupt", "first", &"pursuer_furrow_erupt", "last", ticks)]])
	entries.append(_export_mix(sfx, folder, "cleave_furrow_combo_under_fire",
		"Phase-2 combo (effective runtime timings): cleave tell at 0, the cut at %.2f s (windup), the fresh furrow tell at %.2f s (the cleave piece's sanitized %.2f s active time resolved), %d eruptions from %.2f s, %.2f s apart; Pistol every 0.25 s, Shotgun every 0.7 s"
			% [cut_at, fresh_tell_at, float(timeline["cleave_active"]), furrow_offsets.size(), fresh_tell_at + float(furrow_offsets[0]),
			float(timeline["furrow_stagger"])],
		mix_a, {&"pursuer_cleave_tell": 1, &"pursuer_cleave": 1, &"pursuer_furrow_tell": 1,
			&"pursuer_furrow_erupt": furrow_offsets.size()}))
	# A Burial Ring beside poison under scythe swings, then a relocation: the
	# ring tell, every ring's arcs activating on the same tick (one eruption
	# per beat), a Bloated death / hiss / bubble; then (representative staging:
	# once the last ring piece has faded) the burrow, the director's relocation
	# warning when the burrow ends (HIDDEN) and the emergence when that warning
	# (the sanitized relocate_warning_seconds) runs out.
	var beats: Array = timeline["ring_beats"]
	var mix_b: Array = [[0.0, &"pursuer_ring_tell"], [0.3, &"bloated_death"], [0.9, &"puddle_hiss"], [1.6, &"puddle_bubble"]]
	for beat: Variant in beats:
		for arc_index in range(int(timeline["ring_arcs_per_beat"])):
			mix_b.append([float(beat), &"pursuer_ring_erupt"])
	var burrow_at := float(beats[beats.size() - 1]) + float(timeline["ring_active"]) + float(timeline["ring_fade"])
	var relocation_warning_at := burrow_at + float(timeline["burrow"])
	var emerge_at := relocation_warning_at + float(timeline["relocate_warning"])
	mix_b.append_array([[burrow_at, &"pursuer_burrow"], [relocation_warning_at, &"pursuer_warning"], [emerge_at, &"pursuer_emerge"]])
	for index in range(ceili((emerge_at - 0.1) / 0.55) + 1):
		mix_b.append([0.1 + 0.55 * float(index), &"scythe_swing"])
	var ring := stamps["ring"] as Dictionary
	var relocation := stamps["relocation"] as Dictionary
	_bind("ring_poison_relocation", [
		["ring tell -> first beat", float(beats[0]), _gap(ring, &"pursuer_ring_tell", "first", &"pursuer_ring_erupt", "first", ticks)],
		["first -> last beat", float(beats[beats.size() - 1]) - float(beats[0]),
			_gap(ring, &"pursuer_ring_erupt", "first", &"pursuer_ring_erupt", "last", ticks)],
		["burrow -> relocation warning", relocation_warning_at - burrow_at,
			_gap(relocation, &"pursuer_burrow", "first", &"pursuer_warning", "first", ticks)],
		["relocation warning -> emergence", emerge_at - relocation_warning_at,
			_gap(relocation, &"pursuer_warning", "first", &"pursuer_emerge", "first", ticks)]])
	entries.append(_export_mix(sfx, folder, "ring_poison_relocation",
		"Ring tell at 0, %d arcs per beat activating on the same tick at %s s (one eruption per beat), Bloated death / hiss / bubble, scythe swings every 0.55 s; burrow at %.2f s (representative: after the last ring piece faded), the director's relocation warning at %.2f s (burrow_seconds %.2f), emergence at %.2f s (relocate_warning_seconds %.2f)"
			% [int(timeline["ring_arcs_per_beat"]), ", ".join(PackedStringArray(beats.map(func(t: Variant) -> String: return "%.2f" % float(t)))),
			burrow_at, relocation_warning_at, float(timeline["burrow"]), emerge_at, float(timeline["relocate_warning"])],
		mix_b, {&"pursuer_ring_tell": 1, &"pursuer_ring_erupt": beats.size(), &"pursuer_burrow": 1, &"pursuer_warning": 1,
			&"pursuer_emerge": 1}))
	var path := folder.path_join("manifest.json")
	var handle := FileAccess.open(path, FileAccess.WRITE)
	check(handle != null, "manifest written")
	if handle != null:
		handle.store_string(JSON.stringify({"generator": "tests/audio/pursuer_pixel_audio.gd", "sample_rate": SAMPLE_RATE,
			"format": "16-bit PCM mono WAV", "notes": [
				"one_shot = an isolated cue at its mix gain (volume_db).",
				"Mixes: an offline copy of GameAudio's per-group min_interval and max_voices (steal = cut the group's oldest voice, else drop).",
				"Not modelled offline: pitch jitter, the 16-voice global pool and its priorities, the SFX bus hard limiter. Mixes are the UNSCALED sum of the accepted events (applied_gain_db is always 0.0); a raw peak above -1 dBFS fails the export instead of being scaled. The real pool is exercised in the pool section.",
				"Mix event times are derived from the effective runtime timings (sanitized tuning, recipes as InfectiousPuddle sanitizes them, sanitized BossDefinition) and checked against the cue starts measured in the arena section; the burrow's start after the ring is representative staging.",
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
	# The UNMODIFIED sum of the accepted events is exported: no post-gain ever
	# masks clipping. An unsafe sum fails the headroom check instead.
	var applied_db := 0.0
	print("info: mix %s raw_peak=%.3f applied_gain_db=%.2f starts=%s" % [mix_name, raw_peak, applied_db, str(counts)])
	check(finite and raw_peak > 0.0, "%s: finite, audible" % file_name)
	check(finite and raw_peak <= OUTPUT_CEILING, "%s: raw headroom, the unscaled sum peaks at %.3f <= %.3f (-1 dBFS) with no post-gain"
		% [file_name, raw_peak, OUTPUT_CEILING])
	var all_started := true
	for id: Variant in want:
		all_started = all_started and int(counts.get(id, 0)) == int(want[id])
	check(all_started, "%s: every Pursuer cue starts as often as its real events %s (got %s)" % [file_name, str(want), str(counts)])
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
