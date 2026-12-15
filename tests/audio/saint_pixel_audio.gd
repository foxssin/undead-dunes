extends SceneTree

# ---------------------------------------------------------------------------
# SAINT PIXEL AUDIO (Saint pixel-art pass): the eight re-layered Thirsting Saint cues
# (saint_warning, saint_emerge, saint_burrow, saint_reflection,
# saint_lunge_tell, saint_lunge, saint_pools_tell, saint_pool_burst), their
# real routing through REAL Saint transitions and the real HazardField, the
# real 16-voice pool and offline exports.
#
#   catalog  the eight cues keep EVERY playback field (only "layers" changed;
#            3..12 pulse / triangle / noise layers); saint_hit / saint_death
#            are byte-equivalent dictionaries; the bank still has 133 SFX and
#            its global peaks; the callers are the real data
#   pcm      deterministic render (seeded noise), exact frame count, finite,
#            peak exactly SFX_PEAK without 16-bit clipping, silent first / last
#            sample, ONSET (first ms) and TAIL envelopes, small DC; window fit
#            (reflection inside the 0.6 s reflection stage, tells inside their
#            0.9 / 1.2 s windups, burrow / emerge inside their phases); the
#            character by energy spectra, envelopes and narrow-band (Goertzel)
#            partials, never zero-crossings alone and never an adjacent-sample
#            jump cap: glassy reflection partials, an airy sharp lunge that is
#            not bass-heavy, three countable pool drops, a pool burst that is
#            brighter and less bass-heavy than the poison cues with its glass
#            partial, sand grains leading the emergence, a darkening burrow
#   arena    a REAL summoned Saint: one warning + one emergence; per lunge one
#            reflection, one tell, one lunge (none from the sprint, recovery or
#            renderer); per volley one reflection, one tell and ONE burst for
#            three field activations; a death in the STRIKE plays no lunge; one
#            burrow / emerge per real relocation; nothing while paused or after
#            the result
#   pool     the 16-voice pool saturated by enemy / decorative / weapon voices:
#            the Saint's reflection, lunge, burst, emergence and warning, then
#            its lunge tell, are each admitted and playing
#   export   one_shot_<id>.wav for the eight cues at mix gain and two short
#            encounter mixes through an offline copy of GameAudio's group
#            interval / voice rules (raw peak and any applied gain reported).
#            OFFLINE LIMITS: no pitch jitter, no global pool, no bus limiter.
#            The exported files still need a human listening review; numbers
#            are not a listening approval.
#
#   <godot_console.exe> --headless --path . --audio-driver Dummy --max-fps 60 \
#       --script res://tests/audio/saint_pixel_audio.gd -- --out=<absolute folder OUTSIDE the project>
# (--max-fps 60 ONLY. Do NOT add --fixed-fps: it disables real-time
# synchronization, so GameAudio's wall-clock min_interval drops valid cues.)
# Prints "SECTION ...", "info:", "WROTE ..." and "SAINT PIXEL AUDIO files=N
# CHECKS=N FAILURES=M sections=K/K"; exits 1 on failure (a missing or
# in-project --out fails the export section). All four persistence leases;
# settings / profile files compared by SHA-256; every SFX voice and the title
# music are stopped and the streams get time to release before quit(). No
# arena hero is kept across scenes (each arena is fetched fresh).
# ---------------------------------------------------------------------------

const Fixture := preload("res://tests/support/saint_fixture.gd")
const DamageSource := preload("res://scripts/combat/damage_source.gd")
const BANK_PATH := "res://scripts/audio/sound_bank.gd"
const SYNTH_PATH := "res://scripts/audio/retro_synth.gd"
const ARENA_SCENE := "res://scenes/run/arena.tscn"
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const SAINT_BOSS := "res://data/bosses/thirsting_saint.tres"
const SAINT_POOL := "res://data/hazards/saint_pool.tres"
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
const SAMPLE_RATE := 22050
const SFX_PEAK := 0.8
const SFX_COUNT := 133
const TAIL_PAD := 200
const FIRST_MS_PEAK := 0.3
const OUTPUT_CEILING := 0.891
const ONE_SHOTS: Array[StringName] = [&"saint_warning", &"saint_emerge", &"saint_burrow", &"saint_reflection",
	&"saint_lunge_tell", &"saint_lunge", &"saint_pools_tell", &"saint_pool_burst"]
# The playback fields these cues had BEFORE the pixel-art re-layering (only their layers changed).
const KEPT_FIELDS := {
	&"saint_warning": {"volume_db": -9.0, "group": &"boss_alert", "max_voices": 1, "min_interval": 1.0, "steal": false,
		"priority": 2, "gameplay": true},
	&"saint_emerge": {"volume_db": -9.0, "pitch_jitter": 0.03, "group": &"boss_body", "max_voices": 1, "min_interval": 0.5,
		"steal": true, "priority": 1, "gameplay": true},
	&"saint_burrow": {"volume_db": -11.0, "group": &"boss_body", "max_voices": 1, "min_interval": 0.5, "steal": true,
		"priority": 1, "gameplay": true},
	&"saint_reflection": {"volume_db": -10.0, "group": &"boss_tell", "max_voices": 1, "min_interval": 0.3, "steal": true,
		"priority": 1, "gameplay": true},
	&"saint_lunge_tell": {"volume_db": -9.0, "pitch_jitter": 0.02, "group": &"boss_tell", "max_voices": 1, "min_interval": 0.3,
		"steal": true, "priority": 1, "gameplay": true},
	&"saint_lunge": {"volume_db": -9.0, "pitch_jitter": 0.04, "group": &"boss_attack", "max_voices": 2, "min_interval": 0.1,
		"steal": true, "priority": 1, "gameplay": true},
	&"saint_pools_tell": {"volume_db": -10.0, "group": &"boss_tell", "max_voices": 1, "min_interval": 0.3, "steal": true,
		"priority": 1, "gameplay": true},
	&"saint_pool_burst": {"volume_db": -11.0, "pitch_jitter": 0.05, "group": &"boss_pulse", "max_voices": 1, "min_interval": 0.15,
		"steal": false, "priority": 1, "gameplay": true},
}
# saint_hit / saint_death exactly as shipped before the pixel-art re-layering (byte-equivalent).
const UNTOUCHED := {
	&"saint_hit": {
		"volume_db": -14.0, "pitch_jitter": 0.1, "group": &"boss_hit", "max_voices": 1, "min_interval": 0.09,
		"steal": false, "priority": 0, "gameplay": true,
		"layers": [
			{"wave": "noise", "short": true, "f0": 9000.0, "len": 0.06, "vol": 0.5, "decay": 40.0, "attack": 0.001},
			{"wave": "triangle", "f0": 600.0, "f1": 380.0, "len": 0.08, "vol": 0.4, "attack": 0.002, "release": 0.03},
		],
	},
	&"saint_death": {
		"volume_db": -7.0, "group": &"boss_death", "max_voices": 1, "min_interval": 0.5,
		"steal": true, "priority": 2, "gameplay": true,
		"layers": [
			{"wave": "noise", "f0": 22050.0, "len": 0.4, "vol": 0.6, "decay": 7.0, "attack": 0.001, "release": 0.1, "seed": 0x7F03},
			{"wave": "triangle", "note": 93, "at": 0.05, "len": 0.2, "vol": 0.25, "decay": 12.0},
			{"wave": "triangle", "note": 88, "at": 0.15, "len": 0.2, "vol": 0.25, "decay": 12.0},
			{"wave": "triangle", "note": 91, "at": 0.27, "len": 0.2, "vol": 0.2, "decay": 12.0},
			{"wave": "pulse", "duty": 0.25, "note": 69, "note_to": 57, "at": 0.3, "len": 1.4, "vol": 0.3, "vib_rate": 5.0, "vib_depth": 0.02, "attack": 0.1, "release": 0.5},
			{"wave": "triangle", "note": 45, "at": 1.0, "len": 1.0, "vol": 0.5, "attack": 0.05, "release": 0.5},
		],
	},
}
const S_APPROACH := 1
const S_WINDUP := 2
const S_ATTACK := 3
const S_RECOVERY := 4
const S_BURROW := 5
const S_EMERGE := 0
const S_DEATH := 7
const T_STRIKE := 2
const FILL: Array[StringName] = [&"tank_roar", &"scorpion_burrow", &"tank_death", &"powder_blast", &"vulture_dive",
	&"walker_death", &"ricochet", &"runner_death", &"steady_ready", &"crit_hit", &"jackal_lunge", &"gun_shot", &"gun_shot",
	&"gun_shot", &"powder_mark_set", &"bleed_rend"]
const FILL_GAP := 0.04
# Different groups, 20 ms apart; the tell after its group interval.
const ADMITTED := [[&"saint_reflection", 0.0], [&"saint_lunge", 0.02], [&"saint_pool_burst", 0.02], [&"saint_emerge", 0.02],
	[&"saint_warning", 0.02], [&"saint_lunge_tell", 0.35]]
# Checks a passing run executes per section (counted from the source):
#   catalog 8 x 2 + 3; pcm 8 x 7 + 7; arena 12; pool 2; export 1 + 8 + 2 x 3 + 1.
const SECTION_MINIMUMS := {"catalog": 19, "pcm": 63, "arena": 12, "pool": 2, "export": 16}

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
	print("SAINT PIXEL AUDIO files=%d CHECKS=%d FAILURES=%d sections=%d/%d" % [files, checks, failures, complete,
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
	for id: StringName in ONE_SHOTS:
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
	check(untouched, "saint_hit and saint_death are byte-equivalent dictionaries (untouched)")
	var constants: Dictionary = bank.get_script_constant_map()
	check(sfx.size() == SFX_COUNT and float(constants.get("SFX_PEAK", 0.0)) == SFX_PEAK
		and float(constants.get("MUSIC_PEAK", 0.0)) == 0.6, "no cue added or removed (%d SFX) and the global peaks are unchanged" % sfx.size())
	# The real callers: the Saint's data (patterns, boss cues, the pool recipe).
	var saint := (load(SAINT_BOSS) as BossDefinition).sanitized()
	var pool := load(SAINT_POOL) as HazardDefinition
	var lunge: BossAttackPattern = null
	var volley: BossAttackPattern = null
	for pattern in saint.patterns:
		if int(pattern.kind) == BossAttackPattern.Kind.CHARGE:
			lunge = pattern
		elif int(pattern.kind) == BossAttackPattern.Kind.VOLLEY:
			volley = pattern
	check(lunge != null and volley != null and saint.warning_sound == &"saint_warning" and saint.emerge_sound == &"saint_emerge"
		and saint.burrow_sound == &"saint_burrow" and lunge.reflection_sound == &"saint_reflection" and lunge.telegraph_sound == &"saint_lunge_tell"
		and lunge.attack_sound == &"saint_lunge" and volley.reflection_sound == &"saint_reflection" and volley.telegraph_sound == &"saint_pools_tell"
		and volley.attack_sound == &"" and pool.activation_sound == &"saint_pool_burst" and pool.ambient_sound == &"",
		"the eight ids are exactly the real callers' cues (warning, emerge, burrow, reflection, both tells, lunge, pool activation)")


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
	# share of a NARROW partial (glass ping / chime note) in the slice.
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
		var expected := maxi(1, ceili((length + 0.01) * SAMPLE_RATE))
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
	var saint := (load(SAINT_BOSS) as BossDefinition).sanitized()
	var lunge_reflection := 0.0
	var lunge_windup := 0.0
	var pools_windup := 0.0
	for pattern in saint.patterns:
		if int(pattern.kind) == BossAttackPattern.Kind.CHARGE:
			lunge_reflection = pattern.reflection_seconds
			lunge_windup = pattern.get_windup_seconds()
		elif int(pattern.kind) == BossAttackPattern.Kind.VOLLEY:
			pools_windup = pattern.get_windup_seconds()
	check(float(seconds_of.call(&"saint_reflection")) <= lunge_reflection and float(seconds_of.call(&"saint_lunge_tell")) <= lunge_windup
		and float(seconds_of.call(&"saint_pools_tell")) <= pools_windup and float(seconds_of.call(&"saint_burrow")) <= saint.burrow_seconds + 0.05
		and float(seconds_of.call(&"saint_emerge")) <= saint.emerge_seconds and float(seconds_of.call(&"saint_warning")) <= saint.arrival_warning_seconds
		and float(seconds_of.call(&"saint_lunge")) <= 0.6 and float(seconds_of.call(&"saint_pool_burst")) <= 0.5,
		"window fit: the reflection ends inside its %.2f s stage, the tells inside %.2f / %.2f s, burrow / emerge inside their phases"
		% [lunge_reflection, lunge_windup, pools_windup])
	# GLASS: the reflection's thin pulse pings are narrow partials (C7 / E7 /
	# G7) clearly above the mean partial share of the body, no bass.
	var reflection: PackedFloat32Array = rendered[&"saint_reflection"]
	var ping := _partial(_slice(reflection, 0.0, 0.12), 2093.0)
	# 1.8 kHz lies between the glides' fundamentals / odd harmonics and the
	# pings' partials: a fair off-band reference.
	var off := _partial(_slice(reflection, 0.0, 0.12), 1800.0)
	var reflection_spectrum := _spectrum(reflection)
	print("info: reflection ping C7 share=%.4f off-band=%.4f below_500=%.4f" % [ping, off, float(reflection_spectrum["below_500"])])
	check(ping > 4.0 * off and float(reflection_spectrum["below_500"]) < 0.05, "the reflection carries a narrow glass partial (C7) and no bass")
	# AIRY SHARP lunge: a fast onset, air above 2 kHz, NOT the bass-heavy brute.
	var lunge: PackedFloat32Array = rendered[&"saint_lunge"]
	var lunge_spectrum := _spectrum(lunge)
	var charge_spectrum := _spectrum(bank.render_sfx(&"boss_charge"))
	check(_peak(lunge, 0, 441) >= 0.45 * SFX_PEAK and float(lunge_spectrum["above_2k"]) > float(charge_spectrum["above_2k"])
		and float(lunge_spectrum["below_500"]) < float(charge_spectrum["below_500"]),
		"the lunge is sharp (first 20 ms peak %.3f), airier and less bass-heavy than the Abomination's charge (below 500 Hz %.2f vs %.2f)"
		% [_peak(lunge, 0, 441), float(lunge_spectrum["below_500"]), float(charge_spectrum["below_500"])])
	# The pools tell keeps three countable drops above the pad between them.
	var tell: PackedFloat32Array = rendered[&"saint_pools_tell"]
	var gap := maxf(_rms_at(tell, 0.17, 0.27), _rms_at(tell, 0.47, 0.57))
	var drops := true
	var drop_info := PackedStringArray()
	for start: float in [0.0, 0.3, 0.6]:
		var drop_rms := _rms_at(tell, start + 0.005, start + 0.06)
		drop_info.append("%.2f s rms=%.6f ratio=%.4f" % [start, drop_rms, drop_rms / maxf(gap, 1.0e-12)])
		drops = drops and drop_rms > 1.5 * gap
	print("info: pools tell gap rms=%.6f (0.17-0.27 %.6f, 0.47-0.57 %.6f); drops (need ratio > 1.5): %s" % [gap,
		_rms_at(tell, 0.17, 0.27), _rms_at(tell, 0.47, 0.57), "; ".join(drop_info)])
	check(drops, "the pools tell keeps three countable drops (one per pool) above the cool pad")
	# The burst is a bright liquid slap with a glass partial, unlike poison.
	var burst: PackedFloat32Array = rendered[&"saint_pool_burst"]
	var burst_spectrum := _spectrum(burst)
	var bloated_spectrum := _spectrum(bank.render_sfx(&"bloated_death"))
	var hiss: PackedFloat32Array = bank.render_sfx(&"puddle_hiss")
	var burst_glass := _partial(_slice(burst, 0.03, 0.2), 1760.0)
	var hiss_glass := _partial(_slice(hiss, 0.03, 0.2), 1760.0)
	print("info: burst centroid=%.0f vs bloated_death %.0f Hz, below_500 %.3f vs %.3f, A6 partial %.4f vs puddle_hiss %.4f"
		% [float(burst_spectrum["centroid"]), float(bloated_spectrum["centroid"]), float(burst_spectrum["below_500"]),
		float(bloated_spectrum["below_500"]), burst_glass, hiss_glass])
	print("info: burst first20ms_peak=%.4f (need >= %.4f) glass/hiss partial ratio=%.3f (need > 2.0)" % [_peak(burst, 0, 441),
		0.45 * SFX_PEAK, burst_glass / maxf(hiss_glass, 1.0e-12)])
	check(_peak(burst, 0, 441) >= 0.45 * SFX_PEAK and float(burst_spectrum["centroid"]) > float(bloated_spectrum["centroid"])
		and float(burst_spectrum["below_500"]) < float(bloated_spectrum["below_500"]) and burst_glass > 2.0 * hiss_glass,
		"the pool burst is a sharp, brighter liquid slap with a glass partial: not the poison's wet bass burst / bloops")
	# RELOCATION material: sand grains lead the emergence; the burrow darkens.
	var emerge: PackedFloat32Array = rendered[&"saint_emerge"]
	var grains := _spectrum(_slice(emerge, 0.0, 0.1))
	var water := _spectrum(_slice(emerge, 0.4, 0.8))
	var burrow: PackedFloat32Array = rendered[&"saint_burrow"]
	var early := _spectrum(_slice(burrow, 0.05, 0.3))
	var late := _spectrum(_slice(burrow, 0.45, 0.6))
	print("info: emerge grains above_2k %.3f vs water %.3f; burrow centroid %.0f -> %.0f Hz" % [float(grains["above_2k"]),
		float(water["above_2k"]), float(early["centroid"]), float(late["centroid"])])
	check(float(grains["above_2k"]) > float(water["above_2k"]) and float(late["centroid"]) < float(early["centroid"]),
		"restrained sand: grains lead the emergence; the burrow darkens as it drains")
	# The warning keeps its falling glass chime A5 E5 C#5 A4.
	var warning: PackedFloat32Array = rendered[&"saint_warning"]
	var chime := true
	var notes := [[0.02, 0.3, 880.0, 659.26], [0.37, 0.65, 659.26, 554.37], [0.72, 1.0, 554.37, 440.0], [1.07, 1.45, 440.0, 880.0]]
	for entry: Array in notes:
		var window := _slice(warning, float(entry[0]), float(entry[1]))
		chime = chime and _partial(window, float(entry[2])) > 2.0 * _partial(window, float(entry[3]))
	check(chime, "the arrival warning keeps its falling glass chime (A5 E5 C#5 A4), each note dominant in its window")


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
	arena.set("debug_fixture", true)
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
	for id: StringName in ONE_SHOTS:
		var moved := played(id) - int(before.get(id, 0))
		if moved != 0:
			result[id] = moved
	return result


func _test_arena() -> void:
	begin("arena")
	quiet_audio()
	var arena: Node = await _arena(4141)
	quiet_audio()
	var saint: Node3D = await Fixture.summon(self, arena)
	check(saint != null and played(&"saint_warning") == 1 and played(&"saint_emerge") == 1 and _delta({}).size() == 2,
		"a real summon: ONE arrival warning and ONE emergence, nothing else (%s)" % str(_delta({})))
	if saint == null:
		return
	var field: Node3D = arena.hazards
	# One real lunge: reflection at WINDUP entry, tell at STRIKE, lunge at ATTACK.
	var before := played_all()
	var started := await Fixture.force(self, arena, saint, &"saint_lunge", 9.0, 37.0)
	check(started and _delta(before) == {&"saint_reflection": 1}, "lunge WINDUP entry: exactly one reflection cue (%s)" % str(_delta(before)))
	await Fixture.wait_tell(self, saint, T_STRIKE, 120)
	check(_delta(before) == {&"saint_reflection": 1, &"saint_lunge_tell": 1}, "STRIKE: exactly one lunge tell (%s)" % str(_delta(before)))
	await Fixture.wait_state(self, saint, S_ATTACK, 120)
	check(_delta(before) == {&"saint_reflection": 1, &"saint_lunge_tell": 1, &"saint_lunge": 1},
		"ATTACK: exactly one lunge cue (%s)" % str(_delta(before)))
	await Fixture.wait_state(self, saint, S_RECOVERY, 200)
	await physics(20)
	check(_delta(before) == {&"saint_reflection": 1, &"saint_lunge_tell": 1, &"saint_lunge": 1},
		"the sprint, its afterimages, the skid and RECOVERY request nothing (%s)" % str(_delta(before)))
	# One real volley: three pools, three field activations, ONE burst.
	before = played_all()
	var activations := int(field.get("activation_cues"))
	started = await Fixture.force(self, arena, saint, &"saint_pools", 4.0, 211.0)
	await Fixture.wait_tell(self, saint, T_STRIKE, 120)
	await physics(2)
	var pools := Fixture.pools_of(arena).size()
	for tick in range(120):
		if int(field.get("activation_cues")) - activations >= pools and pools > 0:
			break
		await physics_frame
	await physics(4)
	check(started and pools == 3 and int(field.get("activation_cues")) - activations == 3
		and _delta(before) == {&"saint_reflection": 1, &"saint_pools_tell": 1, &"saint_pool_burst": 1},
		"a volley: one reflection, one tell and ONE burst for three field activations (%s)" % str(_delta(before)))
	await Fixture.wait_state(self, saint, S_APPROACH, 400)
	# Paused: nothing advances, nothing plays.
	before = played_all()
	Fixture.prepare(arena, saint, &"saint_lunge", 9.0, 120.0)
	paused = true
	await frames(30)
	check(_delta(before).is_empty() and int(saint.get("state")) == S_APPROACH, "a paused tree requests no Saint cue")
	paused = false
	# Cancellation: a death in the STRIKE plays no lunge.
	started = await Fixture.force(self, arena, saint, &"saint_lunge", 9.0, -61.0)
	await Fixture.wait_tell(self, saint, T_STRIKE, 120)
	await physics(4)
	before = played_all()
	# The lethal hit sets DEATH synchronously (_on_death) and emits `defeated`;
	# the 1.1 s collapse tween then frees the corpse. Capture the death state
	# and signal IMMEDIATELY, then wait without touching a possibly freed node.
	var defeated_emits := [0]
	var on_defeated := func(_enemy: Node) -> void: defeated_emits[0] += 1
	saint.connect(&"defeated", on_defeated)
	var killed := bool(saint.call("take_attributed_hit", float(saint.get("health")) + 1.0, DamageSource.PROJECTILE))
	var death_state := int(saint.get("state"))
	var signalled := int(defeated_emits[0])
	await physics(90)
	var still_dead := not is_instance_valid(saint) or (bool(saint.get("is_dead")) and int(saint.get("state")) == S_DEATH)
	print("info: strike death killed=%s state=%d defeated=%d freed_after_wait=%s delta=%s" % [str(killed), death_state, signalled,
		str(not is_instance_valid(saint)), str(_delta(before))])
	check(started and killed and death_state == S_DEATH and signalled == 1 and still_dead
		and played(&"saint_lunge") == int(before[&"saint_lunge"]) and _delta(before).is_empty(),
		"a death in the STRIKE plays no lunge and no other Saint cue (%s)" % str(_delta(before)))
	saint = null
	# Relocation: one burrow and one emergence per real relocation.
	var second: Node = await _arena(4142)
	quiet_audio()
	var other: Node3D = await Fixture.summon(self, second)
	check(other != null, "a second real Saint for the relocation")
	if other == null:
		return
	before = played_all()
	var definition := other.get("boss") as BossDefinition
	var burrowed := false
	for tick in range(roundi(definition.relocate_seconds * 60.0) + 120):
		Fixture.place_player(second, other, definition.relocate_distance + 6.0, 90.0)
		if int(other.get("state")) == S_BURROW:
			burrowed = true
			break
		await physics_frame
	check(burrowed and _delta(before) == {&"saint_burrow": 1}, "the real BURROW: exactly one burrow cue (%s)" % str(_delta(before)))
	var emerged := await Fixture.wait_state(self, other, S_EMERGE, 400)
	await physics(2)
	# The director's relocation warning replays the boss's warning_sound once
	# (existing BossDirector behaviour), then emerge_at plays one emergence.
	check(emerged and _delta(before) == {&"saint_burrow": 1, &"saint_warning": 1, &"saint_emerge": 1},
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
		"reflection, lunge, burst, emergence, warning and the lunge tell are each admitted and playing under that load (%d)" % admitted)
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
	# A Mirror Lunge under weapon fire beside an active poison puddle: the
	# reflection, the tell after the real 0.6 s reflection, the lunge after the
	# real 0.9 s strike; Pistol every 0.25 s, Shotgun every 0.7 s.
	var mix_a: Array = []
	for index in range(10):
		mix_a.append([0.05 + 0.25 * float(index), &"gun_shot"])
	for index in range(3):
		mix_a.append([0.3 + 0.7 * float(index), &"shotgun_blast"])
	mix_a.append_array([[0.0, &"saint_reflection"], [0.6, &"saint_lunge_tell"], [1.5, &"saint_lunge"], [0.9, &"puddle_hiss"],
		[1.8, &"puddle_bubble"]])
	entries.append(_export_mix(sfx, folder, "lunge_under_fire",
		"Reflection, the lunge tell after the 0.6 s reflection, the lunge after the 0.9 s strike, Pistol every 0.25 s, Shotgun every 0.7 s, a poison onset and one bubble",
		mix_a, {&"saint_reflection": 1, &"saint_lunge_tell": 1, &"saint_lunge": 1}))
	# Weeping Pools beside poison under scythe swings, then a relocation: the
	# reflection, the tell after the real 0.7 s reflection, THREE same-frame
	# pool activations after the 1.2 s warning (merged to one), a Bloated death
	# / hiss / bubble, then the burrow and the emergence.
	var mix_b: Array = []
	for index in range(6):
		mix_b.append([0.1 + 0.55 * float(index), &"scythe_swing"])
	mix_b.append_array([[0.0, &"saint_reflection"], [0.7, &"saint_pools_tell"], [1.9, &"saint_pool_burst"], [1.9, &"saint_pool_burst"],
		[1.9, &"saint_pool_burst"], [0.3, &"bloated_death"], [0.9, &"puddle_hiss"], [1.4, &"puddle_bubble"], [3.0, &"saint_burrow"],
		[4.2, &"saint_emerge"]])
	entries.append(_export_mix(sfx, folder, "pools_poison_relocation",
		"Reflection, pools tell, three same-frame pool activations (one burst), Bloated death / hiss / bubble, scythe swings every 0.55 s, then burrow and emergence",
		mix_b, {&"saint_reflection": 1, &"saint_pools_tell": 1, &"saint_pool_burst": 1, &"saint_burrow": 1, &"saint_emerge": 1}))
	var path := folder.path_join("manifest.json")
	var handle := FileAccess.open(path, FileAccess.WRITE)
	check(handle != null, "manifest written")
	if handle != null:
		handle.store_string(JSON.stringify({"generator": "tests/audio/saint_pixel_audio.gd", "sample_rate": SAMPLE_RATE,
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
	check(all_started, "%s: every Saint cue starts as often as its real events %s (got %s)" % [file_name, str(want), str(counts)])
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
