extends SceneTree

# ---------------------------------------------------------------------------
# ULTIMATE PIXEL AUDIO: the Ultimate cues after the pixel-art pass, their
# REAL routing through real arenas (real activations, triggers, swings and
# dashes), the real 16-voice pool and offline exports.
#
#   catalog  NO cue id was added or removed (133 SFX, the global peaks); the
#            ten ultimate_* ids keep EVERY playback field; only the layers of
#            ultimate_sun_lance / ultimate_gravity_core / ultimate_crossfire /
#            ultimate_last_harvest changed (1..8 pulse / triangle / noise
#            layers); the other six ultimate_* cues are byte-equivalent
#            dictionaries; no pixel-pass candidate id exists
#   pcm      every ultimate_* cue: deterministic render, exact frame count,
#            finite, non-silent, peak <= SFX_PEAK (normalized to exactly
#            SFX_PEAK BEFORE the synth's 2 ms edge fades, which may lower the
#            shipped peak; re-derived and compared sample by sample), no 16-bit
#            clipping, silent
#            first / last sample and a silent tail pad; the four retuned cues
#            ramp in (ONSET) and fade (TAIL); character: the Gravity Core cue
#            FALLS (zero-crossing rate), the Crossfire cue keeps its two rack
#            transients, the Last Harvest cut fits its 0.375 s dash period
#   arena    real event timing: one activation cue per activation; Sun Lance
#            requests the pistol's own report once per 2 volleys (30 requests
#            for 300 shots, never more than 3 gun voices); Crossfire plays the
#            normal shotgun report per trigger and nothing per layer or hit;
#            Dragon Breath plays ultimate_dragon_shot INSTEAD of the normal
#            blast, throttled crackles, one burst cue; a Titan swing is ONE
#            swing report at pitch 0.72; Last Harvest plays one cut in the very
#            step each of its nine dashes starts and nothing after a result;
#            Gravity Core plays no per-target sound; ultimate_ready plays once
#   pool     the 16-voice pool saturated: the activation cue, the next dash
#            cut and the barrage report are admitted (steal rules), the
#            decorative burn crackle refuses to evict a voice
#   export   one_shot_<id>.wav for exactly the ten manifest-listed ultimate_*
#            cues at mix gain and three short encounter mixes through an
#            offline copy of GameAudio's group interval / voice rules: the
#            UNSCALED sum (no post-gain; a raw peak >= 0.99 fails). Event gaps
#            are bound to the cue starts the arena run measured.
#            OFFLINE vs REAL: the mixes model fixed pitches (linear resampling)
#            but no pitch jitter, no global pool, no bus limiter and no music;
#            the arena / pool sections run the REAL GameAudio (dummy driver:
#            real admission and timing, no audible capture). The exported
#            files still need a human listening review; numbers are not a
#            listening approval.
#
#   <godot_console.exe> --headless --path . --audio-driver Dummy --max-fps 60 \
#       --script res://tests/audio/ultimate_pixel_audio.gd -- --out=<absolute folder OUTSIDE the project>
# (--max-fps 60 ONLY. Do NOT add --fixed-fps: it disables real-time
# synchronization, so GameAudio's wall-clock min_interval drops valid cues.)
# Prints "SECTION ...", "info:", "WROTE ..." and "ULTIMATE PIXEL AUDIO files=N
# CHECKS=N FAILURES=M sections=K/K"; exits 1 on failure (a missing or
# in-project --out fails the export section). All four persistence leases;
# settings / profile files compared by SHA-256; every SFX voice and the music
# are stopped before quit(). No arena node is kept across scenes.
# ---------------------------------------------------------------------------

const Fixture := preload("res://tests/support/ultimate_pixel_fixture.gd")
const Catalog := preload("res://scripts/ultimates/ultimate_catalog.gd")
const DamageSource := preload("res://scripts/combat/damage_source.gd")
const BANK_PATH := "res://scripts/audio/sound_bank.gd"
const SYNTH_PATH := "res://scripts/audio/retro_synth.gd"
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
const WALKER := Fixture.WALKER
const TANK := Fixture.TANK
const SAMPLE_RATE := 22050
const SFX_PEAK := 0.8
# Float32 storage of the normalized samples (the tolerance the peak check
# always used), the bank's documented one-shot edge fade, and a floor that
# only separates a real cue from silence (not a loudness target).
const PEAK_TOLERANCE := 0.0001
const EDGE_FADE_SECONDS := 0.002
const NON_SILENT_PEAK := 0.1
const SFX_COUNT := 133
const PAD_SECONDS := 0.01
const TAIL_PAD := 200
const FIRST_MS_PEAK := 0.3
const OUTPUT_CEILING := 0.99
const BIND_TICKS := 5
const ONE_SHOTS: Array[StringName] = [&"ultimate_ready", &"ultimate_sun_lance", &"ultimate_gravity_core", &"ultimate_crossfire",
	&"ultimate_dragon_breath", &"ultimate_burn", &"ultimate_dragon_shot", &"ultimate_burn_burst", &"ultimate_titan_scythe",
	&"ultimate_last_harvest"]
const RETUNED: Array[StringName] = [&"ultimate_sun_lance", &"ultimate_gravity_core", &"ultimate_crossfire", &"ultimate_last_harvest"]
const REJECTED_IDS: Array[StringName] = [&"ultimate_sun_barrage", &"ultimate_crossfire_volley", &"ultimate_titan_swing"]
# Every playback field of the ten cues (the pixel-art pass changed only four layer lists).
const KEPT_FIELDS := {
	&"ultimate_ready": {"volume_db": -13.0, "group": &"ultimate_ready", "max_voices": 1, "min_interval": 0.5, "steal": false,
		"priority": 2, "gameplay": true},
	&"ultimate_sun_lance": {"volume_db": -9.0, "pitch_jitter": 0.02, "group": &"ultimate_cast", "max_voices": 1,
		"min_interval": 0.2, "steal": true, "priority": 1, "gameplay": true},
	&"ultimate_gravity_core": {"volume_db": -8.0, "pitch_jitter": 0.03, "group": &"ultimate_cast", "max_voices": 1,
		"min_interval": 0.2, "steal": true, "priority": 1, "gameplay": true},
	&"ultimate_crossfire": {"volume_db": -9.0, "pitch_jitter": 0.03, "group": &"ultimate_cast", "max_voices": 1,
		"min_interval": 0.2, "steal": true, "priority": 1, "gameplay": true},
	&"ultimate_dragon_breath": {"volume_db": -8.0, "pitch_jitter": 0.03, "group": &"ultimate_cast", "max_voices": 1,
		"min_interval": 0.2, "steal": true, "priority": 1, "gameplay": true},
	&"ultimate_burn": {"volume_db": -19.0, "pitch_jitter": 0.06, "group": &"ultimate_burn", "max_voices": 1,
		"min_interval": 0.35, "steal": false, "steal_pool": false, "priority": 0, "gameplay": true},
	&"ultimate_dragon_shot": {"volume_db": -9.0, "pitch_jitter": 0.03, "group": &"shotgun", "max_voices": 2,
		"min_interval": 0.0, "steal": true, "priority": 1, "gameplay": true},
	&"ultimate_burn_burst": {"volume_db": -15.0, "pitch_jitter": 0.05, "group": &"ultimate_burst", "max_voices": 1,
		"min_interval": 0.2, "steal": false, "steal_pool": false, "priority": 0, "gameplay": true},
	&"ultimate_titan_scythe": {"volume_db": -8.0, "pitch_jitter": 0.02, "group": &"ultimate_cast", "max_voices": 1,
		"min_interval": 0.2, "steal": true, "priority": 1, "gameplay": true},
	&"ultimate_last_harvest": {"volume_db": -9.0, "pitch_jitter": 0.02, "group": &"ultimate_cast", "max_voices": 1,
		"min_interval": 0.12, "steal": true, "priority": 1, "gameplay": true},
}
# The six ultimate_* cues the pixel-art pass did NOT touch, layer for layer.
const UNTOUCHED_LAYERS := {
	&"ultimate_ready": [
		{"wave": "triangle", "note": 79, "len": 0.12, "vol": 0.45, "attack": 0.01, "release": 0.06},
		{"wave": "pulse", "duty": 0.25, "note": 86, "at": 0.09, "len": 0.2, "vol": 0.32, "vib_rate": 9.0, "vib_depth": 0.01, "release": 0.12},
		{"wave": "triangle", "note": 91, "at": 0.16, "len": 0.22, "vol": 0.25, "release": 0.15},
	],
	&"ultimate_dragon_breath": [
		{"wave": "noise", "f0": 22050.0, "lp0": 600.0, "lp1": 3200.0, "len": 0.55, "vol": 0.7, "attack": 0.08, "release": 0.25, "seed": 0x0D2A},
		{"wave": "triangle", "f0": 90.0, "f1": 70.0, "len": 0.55, "vol": 0.5, "attack": 0.04, "vib_rate": 22.0, "vib_depth": 0.08, "release": 0.2},
	],
	&"ultimate_burn": [
		{"wave": "noise", "f0": 12000.0, "lp0": 3000.0, "lp1": 1400.0, "len": 0.12, "vol": 0.5, "attack": 0.005, "release": 0.06, "seed": 0x0B12},
	],
	&"ultimate_dragon_shot": [
		{"wave": "noise", "f0": 9000.0, "len": 0.22, "vol": 0.75, "decay": 14.0, "attack": 0.001, "release": 0.05, "seed": 0x0DB1},
		{"wave": "pulse", "duty": 0.5, "f0": 150.0, "f1": 40.0, "len": 0.18, "vol": 0.65, "decay": 14.0, "attack": 0.001},
		{"wave": "noise", "f0": 22050.0, "lp0": 450.0, "lp1": 3600.0, "at": 0.04, "len": 0.42, "vol": 0.55, "attack": 0.07, "release": 0.2, "seed": 0x0DB2},
		{"wave": "triangle", "f0": 96.0, "f1": 60.0, "at": 0.05, "len": 0.4, "vol": 0.42, "attack": 0.04, "vib_rate": 24.0, "vib_depth": 0.09, "release": 0.18},
		{"wave": "noise", "short": true, "f0": 3200.0, "at": 0.3, "len": 0.24, "vol": 0.22, "attack": 0.002, "decay": 9.0, "release": 0.06},
	],
	&"ultimate_burn_burst": [
		{"wave": "noise", "f0": 22050.0, "lp0": 2400.0, "lp1": 380.0, "len": 0.3, "vol": 0.65, "attack": 0.006, "release": 0.15, "seed": 0x0B57},
		{"wave": "triangle", "f0": 140.0, "f1": 52.0, "len": 0.26, "vol": 0.5, "attack": 0.004, "release": 0.12},
		{"wave": "noise", "short": true, "f0": 2600.0, "at": 0.09, "len": 0.16, "vol": 0.2, "attack": 0.002, "decay": 12.0, "release": 0.05},
	],
	&"ultimate_titan_scythe": [
		{"wave": "noise", "f0": 22050.0, "lp0": 800.0, "lp1": 4800.0, "len": 0.45, "vol": 0.5, "attack": 0.05, "release": 0.2, "seed": 0x7175},
		{"wave": "pulse", "duty": 0.125, "f0": 330.0, "f1": 660.0, "at": 0.1, "len": 0.4, "vol": 0.25, "release": 0.2},
		{"wave": "triangle", "f0": 110.0, "f1": 82.0, "len": 0.6, "vol": 0.55, "attack": 0.03, "release": 0.25},
	],
}
const FILL: Array[StringName] = [&"tank_roar", &"scorpion_burrow", &"tank_death", &"powder_blast", &"vulture_dive",
	&"walker_death", &"ricochet", &"runner_death", &"steady_ready", &"crit_hit", &"jackal_lunge", &"gun_shot", &"gun_shot",
	&"gun_shot", &"powder_mark_set", &"bleed_rend"]
const FILL_GAP := 0.04
# Checks a passing run executes per section (counted from the source):
#   catalog 10 + 4 + 3; pcm 10 x 4 + 4 + 3; arena 16; pool 3; export 1 + 2 + 10 + 3 x 3 + 1.
const SECTION_MINIMUMS := {"catalog": 17, "pcm": 47, "arena": 16, "pool": 3, "export": 23}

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
# Physics frames at which watched cues really started in the arena section.
var stamps := {"harvest": [], "sun": []}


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


func steps(seconds: float) -> int:
	return int(ceilf(seconds * float(Engine.physics_ticks_per_second)))


func _initialize() -> void:
	_run_suite.call_deferred()


func _run_suite() -> void:
	ga = root.get_node("GameAudio")
	gi = root.get_node("GameInput")
	gl = root.get_node("GameLocale")
	gp = root.get_node("GameProgress")
	session = root.get_node("RunSession")
	var settings_stamps := Fixture.file_stamps(PERSISTED)
	var saved_character: int = session.selected_character
	var saved_mode: int = session.selected_mode
	var saved_ultimates: Dictionary = (session.selected_ultimates as Dictionary).duplicate()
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
	Fixture.unpin_aim(gi)
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(6)
	session.selected_character = saved_character
	session.selected_mode = saved_mode
	session.selected_ultimates = saved_ultimates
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
	check(Fixture.file_stamps(PERSISTED) == settings_stamps, "the real input/locale/audio/progress files are byte-identical (SHA-256)")
	var complete := 0
	for section_name: String in SECTION_MINIMUMS:
		var count := int(section_counts.get(section_name, 0))
		print("SECTION %s checks=%d" % [section_name, count])
		if count < int(SECTION_MINIMUMS[section_name]):
			failures += 1
			print("FAIL: SECTION INCOMPLETE %s (%d < %d)" % [section_name, count, int(SECTION_MINIMUMS[section_name])])
		else:
			complete += 1
	print("ULTIMATE PIXEL AUDIO files=%d CHECKS=%d FAILURES=%d sections=%d/%d" % [files, checks, failures, complete,
		SECTION_MINIMUMS.size()])
	quit(0 if failures == 0 and files == ONE_SHOTS.size() + 3 and complete == SECTION_MINIMUMS.size() else 1)


func quiet_audio() -> void:
	ga.stop_all_sfx()
	ga.reset_stats()


func played(id: StringName) -> int:
	return int((ga.sfx_counts as Dictionary).get(id, 0))


func requests(arena: Node) -> Dictionary:
	return (Fixture.context_of(arena).get("cue_requests") as Dictionary).duplicate()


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
	for id: StringName in RETUNED:
		var layers: Array = (sfx.get(id, {}) as Dictionary).get("layers", [])
		var valid := layers.size() >= 1 and layers.size() <= 8
		for layer: Dictionary in layers:
			if not ["pulse", "triangle", "noise"].has(String(layer.get("wave", "pulse"))) or float(layer.get("len", 0.0)) <= 0.0:
				valid = false
		check(valid, "%s: %d original synth layers (pulse / triangle / noise only, no sample asset)" % [id, layers.size()])
	var untouched := PackedStringArray()
	for id: StringName in UNTOUCHED_LAYERS:
		if (sfx.get(id, {}) as Dictionary).get("layers", []) != UNTOUCHED_LAYERS[id]:
			untouched.append(String(id))
	check(untouched.is_empty(), "the six other ultimate_* cues are byte-equivalent layer lists (changed: %s)" % ", ".join(untouched))
	var added := PackedStringArray()
	for id: StringName in REJECTED_IDS:
		if sfx.has(id):
			added.append(String(id))
	var ultimate_ids := 0
	for id: Variant in sfx.keys():
		if String(id).begins_with("ultimate_"):
			ultimate_ids += 1
	check(added.is_empty() and ultimate_ids == ONE_SHOTS.size(), "no new Ultimate cue id exists: exactly %d ultimate_* cues (%d)" % [ONE_SHOTS.size(), ultimate_ids])
	var constants: Dictionary = bank.get_script_constant_map()
	check(sfx.size() == SFX_COUNT and float(constants.get("SFX_PEAK", 0.0)) == SFX_PEAK and float(constants.get("MUSIC_PEAK", 0.0)) == 0.6,
		"no cue added or removed (%d SFX) and the global peaks are unchanged" % sfx.size())


# -------------------------------------------------------------------- pcm --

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


func _crossings(pcm: PackedFloat32Array, from_seconds: float, to_seconds: float) -> float:
	# Zero crossings per second in a slice (a crude, robust brightness measure).
	var from := clampi(roundi(from_seconds * SAMPLE_RATE), 1, pcm.size())
	var to := clampi(roundi(to_seconds * SAMPLE_RATE), from, pcm.size())
	var count := 0
	for index in range(from, to):
		if (pcm[index - 1] < 0.0) != (pcm[index] < 0.0):
			count += 1
	return float(count) / maxf(to_seconds - from_seconds, 0.001)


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
		for sample in pcm:
			if not is_finite(sample):
				finite = false
				continue
			peak = maxf(peak, absf(sample))
		# CONTRACT (retro_synth.gd, CLICK/POP PREVENTION): a one-shot is
		# normalized to SFX_PEAK and THEN faded over its first / last 2 ms. A
		# cue whose loudest sample lies inside an edge fade therefore ships
		# with a peak BELOW SFX_PEAK (ultimate_dragon_shot: 0.78991). The
		# shipped PCM must be finite, audible and never above SFX_PEAK.
		check(finite and peak >= NON_SILENT_PEAK and peak <= SFX_PEAK + PEAK_TOLERANCE,
			"%s: finite, non-silent, peak %.5f in [%.2f, SFX_PEAK %.2f] (edge fades after normalization may lower it)" % [id, peak,
			NON_SILENT_PEAK, SFX_PEAK])
		# The exact normalization is proven where the pipeline applies it: the
		# same layers through the same RetroSynth calls peak at SFX_PEAK BEFORE
		# the edge fade, and that buffer faded is sample-identical to the bank's
		# output (so the only thing between SFX_PEAK and the shipped peak is the
		# documented fade; nothing here alters the bank or its PCM).
		var staged: PackedFloat32Array = synth.new_buffer(length + PAD_SECONDS)
		for layer: Dictionary in spec.get("layers", []):
			staged = synth.add_layer(staged, layer, false)
		staged = synth.normalize(staged, SFX_PEAK)
		var prefade_peak: float = synth.peak_of(staged)
		var refaded: PackedFloat32Array = synth.fade_edges(staged.duplicate(), EDGE_FADE_SECONDS)
		check(absf(prefade_peak - SFX_PEAK) <= PEAK_TOLERANCE and refaded == pcm and peak <= prefade_peak + 0.0000001,
			"%s: normalized to SFX_PEAK before the 2 ms edge fades (pre-fade %.5f, shipped %.5f); normalize + fade reproduces the bank PCM exactly" % [
			id, prefade_peak, peak])
		var pcm16: PackedByteArray = synth.to_pcm16(pcm)
		var max_s16 := 0
		for offset in range(0, pcm16.size(), 2):
			max_s16 = maxi(max_s16, absi(pcm16.decode_s16(offset)))
		check(max_s16 < 32767, "%s: no 16-bit clipping (max %d)" % [id, max_s16])
		check(pcm.size() > TAIL_PAD and absf(pcm[0]) <= 0.0000001 and absf(pcm[pcm.size() - 1]) <= 0.0000001
			and _peak(pcm, pcm.size() - TAIL_PAD, pcm.size()) <= 0.000001, "%s: silent first / last sample and a silent tail pad" % id)
		print("info: pcm %s frames=%d sound_s=%.3f first_ms=%.4f" % [id, pcm.size(), float(pcm.size()) / SAMPLE_RATE - PAD_SECONDS,
			_peak(pcm, 0, 22)])
	for id: StringName in RETUNED:
		var pcm: PackedFloat32Array = rendered[id]
		var sound_end := pcm.size() - 220
		check(_peak(pcm, 0, 22) <= FIRST_MS_PEAK and _rms(pcm, sound_end - 110, sound_end) <= 0.15 * SFX_PEAK,
			"%s: ONSET (first ms peak %.4f) and TAIL (last 5 ms rms %.4f) envelopes" % [id, _peak(pcm, 0, 22),
			_rms(pcm, sound_end - 110, sound_end)])
	var gravity: PackedFloat32Array = rendered[&"ultimate_gravity_core"]
	var early := _crossings(gravity, 0.02, 0.2)
	var late := _crossings(gravity, 0.4, 0.6)
	print("info: gravity crossings/s early %.0f late %.0f" % [early, late])
	check(late < early * 0.8, "the Gravity Core cue FALLS: its late part crosses zero clearly less often (%.0f -> %.0f per s)" % [early, late])
	var cross: PackedFloat32Array = rendered[&"ultimate_crossfire"]
	var rack_one := _rms_at(cross, 0.0, 0.06)
	var gap := _rms_at(cross, 0.07, 0.115)
	var rack_two := _rms_at(cross, 0.12, 0.18)
	print("info: crossfire rack rms %.4f gap %.4f rack %.4f" % [rack_one, gap, rack_two])
	check(rack_one > 4.0 * gap and rack_two > 4.0 * gap, "the Crossfire cue keeps its two separate rack transients before the crossing zips")
	var harvest_seconds := float((rendered[&"ultimate_last_harvest"] as PackedFloat32Array).size()) / SAMPLE_RATE - PAD_SECONDS
	var tuning := Catalog.tuning(Catalog.LAST_HARVEST)
	var period := float(tuning["dash_seconds"]) + float(tuning["gap"])
	check(harvest_seconds <= 0.16 and harvest_seconds < period,
		"the Last Harvest cut (%.3f s) ends well inside one dash period (%.3f s): nine cuts never smear" % [harvest_seconds, period])


# ------------------------------------------------------------------ arena --

func _arena(ultimate_id: StringName, seed_value: int) -> Node:
	var arena: Node = await Fixture.build_arena(self, gp, session, ultimate_id, seed_value)
	Fixture.pin_aim(gi, arena, Vector3.RIGHT)
	quiet_audio()
	return arena


func _test_arena() -> void:
	begin("arena")
	# SUN LANCE: one activation cue; a throttled cadence of the pistol's report.
	var sun: Node = await _arena(Catalog.SUN_LANCE, 5801)
	Fixture.spawn(sun, TANK, Vector3(6.0, 0.0, 0.0), 500.0)
	await physics(2)
	quiet_audio()
	var sun_ok: bool = await Fixture.activate(self, sun)
	var gun_peak := 0
	var pool_peak := 0
	var last_gun := played(&"gun_shot")
	for step in range(steps(5.4)):
		await physics_frame
		gun_peak = maxi(gun_peak, int(ga.get_active_voice_count(&"gun")))
		pool_peak = maxi(pool_peak, int(ga.get_active_voice_count()))
		if played(&"gun_shot") != last_gun:
			last_gun = played(&"gun_shot")
			(stamps["sun"] as Array).append(Engine.get_physics_frames())
	var sun_requests := requests(sun)
	var sun_effect := Fixture.effect_of(sun)
	print("info: sun requests=%s gun_shot started=%d gun voices peak=%d pool peak=%d shots=%d" % [str(sun_requests), played(&"gun_shot"),
		gun_peak, pool_peak, int(sun_effect.get("shots_fired"))])
	check(sun_ok and played(&"ultimate_sun_lance") == 1 and int(sun_requests.get(&"ultimate_sun_lance", 0)) == 1,
		"Sun Lance: exactly ONE activation cue")
	check(int(sun_requests.get(&"gun_shot", 0)) == 30 and int(sun_effect.get("shots_fired")) == 300 and sun_requests.size() == 2,
		"Sun Lance: 30 cadence requests of the pistol's own report for 300 real shots (one per 2 volleys), no other cue")
	check(played(&"gun_shot") >= 24 and played(&"gun_shot") <= 30 and gun_peak <= 3 and pool_peak <= 16,
		"Sun Lance: the cadence really sounds (%d starts) inside the gun group's 3 voices (peak %d) and the 16-voice pool" % [played(&"gun_shot"), gun_peak])
	var after_sun := played(&"gun_shot")
	await physics(30)
	check(played(&"gun_shot") == after_sun and not Fixture.controller_of(sun).is_busy(), "Sun Lance: nothing sounds after the window (no sustain to stop)")
	# CROSSFIRE: the normal shotgun report per trigger, nothing per layer / hit.
	var cross: Node = await _arena(Catalog.CROSSFIRE, 5802)
	# Crossfire impact-cluster staging only (sound unchanged): an aimed TANK
	# and four walkers ON its impact cluster's lines.
	var cross_aimed := Fixture.spawn(cross, TANK, Vector3(8.0, 0.0, 0.0), 300.0)
	var cross_crowd := Fixture.cluster_crowd(8.0 - float(cross_aimed.call("get_body_radius")))
	for index: int in [0, 5, 8, 10]:
		Fixture.spawn(cross, Fixture.WALKER, cross_crowd[index], 300.0)
	await physics(2)
	quiet_audio()
	var cross_ok: bool = await Fixture.activate(self, cross)
	for shot in range(3):
		Fixture.fire(cross, Vector3.RIGHT)
		await physics(steps(0.95))
	var cross_requests := requests(cross)
	var cross_effect := Fixture.effect_of(cross)
	print("info: crossfire requests=%s blasts=%d cross_hits=%d layers=%d" % [str(cross_requests), played(&"shotgun_blast"),
		int(cross_effect.get("cross_hits")), int(cross_effect.get("layers_emitted"))])
	check(cross_ok and played(&"ultimate_crossfire") == 1 and played(&"shotgun_blast") == 3 and played(&"ultimate_dragon_shot") == 0,
		"Crossfire: one activation cue and ONE normal shotgun report per trigger (3)")
	check(cross_requests == {&"ultimate_crossfire": 1} and int(cross_effect.get("layers_emitted")) == 18 and int(cross_effect.get("cross_hits")) >= 6,
		"Crossfire: the effect requested NO cue per layer (18), tracer or hit (%d hits)" % int(cross_effect.get("cross_hits")))
	Fixture.controller_of(cross).cancel_for_travel()
	# DRAGON BREATH: the incendiary report REPLACES the blast; throttled crackles.
	var dragon: Node = await _arena(Catalog.DRAGON_BREATH, 5803)
	for z: float in [-0.9, 0.0, 0.9]:
		for x: float in [2.5, 3.3]:
			Fixture.spawn(dragon, TANK, Vector3(x, 0.0, z), 300.0)
	await physics(2)
	quiet_audio()
	var dragon_ok: bool = await Fixture.activate(self, dragon)
	var dragon_started := Time.get_ticks_msec()
	for shot in range(2):
		Fixture.fire(dragon, Vector3.RIGHT)
		await physics(steps(0.95))
	var elapsed := float(Time.get_ticks_msec() - dragon_started) / 1000.0
	check(dragon_ok and played(&"ultimate_dragon_breath") == 1 and played(&"ultimate_dragon_shot") == 2 and played(&"shotgun_blast") == 0,
		"Dragon Breath: ultimate_dragon_shot plays INSTEAD of the normal blast, once per trigger (2)")
	check(played(&"ultimate_burn") >= 1 and played(&"ultimate_burn") <= 1 + floori(elapsed / 0.35) and int(ga.get_active_voice_count(&"ultimate_burn")) <= 1,
		"Dragon Breath: ignition crackles are throttled by their own group (%d in %.2f s)" % [played(&"ultimate_burn"), elapsed])
	var dragon_effect := Fixture.effect_of(dragon)
	var victim := Fixture.spawn(dragon, TANK, Vector3(-4.0, 0.0, 0.0), 300.0)
	Fixture.spawn(dragon, TANK, Vector3(-5.5, 0.0, 0.0), 300.0)
	await physics(2)
	dragon_effect.call("apply_burn", victim, float(dragon_effect.get("primary_tick")), false, Fixture.context_of(dragon))
	victim.call("take_attributed_hit", 99999.0, DamageSource.PROJECTILE)
	await physics(3)
	check(played(&"ultimate_burn_burst") == 1, "Dragon Breath: ONE death-burst cue for one burst")
	Fixture.controller_of(dragon).cancel_for_travel()
	# TITAN SCYTHE: the swing's ONE report, deeper.
	var titan: Node = await _arena(Catalog.TITAN_SCYTHE, 5804)
	Fixture.spawn(titan, TANK, Vector3(3.0, 0.0, 0.0), 500.0)
	await physics(2)
	quiet_audio()
	var titan_ok: bool = await Fixture.activate(self, titan)
	var pitches: Array = []
	var deep := true
	for swing in range(3):
		Fixture.fire(titan, Vector3.RIGHT)
		var pitch := float(titan.player.get("last_report_pitch"))
		pitches.append(snappedf(pitch, 0.001))
		deep = deep and is_equal_approx(pitch, float(Catalog.tuning(Catalog.TITAN_SCYTHE)["swing_pitch"])) and is_equal_approx(pitch, 0.72)
		await physics(steps(0.6))
	check(titan_ok and played(&"ultimate_titan_scythe") == 1 and played(&"scythe_swing") == 3 and deep
		and requests(titan) == {&"ultimate_titan_scythe": 1},
		"Titan Scythe: one activation cue; every swing is ONE swing report at pitch 0.72, no second cue (%s)" % str(pitches))
	Fixture.controller_of(titan).cancel_for_travel()
	Fixture.fire(titan, Vector3.RIGHT)
	check(is_equal_approx(float(titan.player.get("last_report_pitch")), 1.0), "Titan Scythe: after the window the swing report is at its normal pitch again")
	# LAST HARVEST: one cut in the very step each dash starts.
	var harvest: Node = await _arena(Catalog.LAST_HARVEST, 5805)
	Fixture.spawn(harvest, TANK, Vector3(4.0, 0.0, 0.0), 500.0)
	await physics(2)
	quiet_audio()
	var harvest_effect := Fixture.effect_of(harvest)
	Fixture.fill_charge(harvest)
	var harvest_ok: bool = Fixture.controller_of(harvest).request_activation()
	var seen_dashes := 0
	var cue_with_dash := 0
	var early_cues := 0
	var aim_set_for := -1
	var guard := 0
	while Fixture.controller_of(harvest).is_busy() and guard < steps(7.0):
		guard += 1
		var dashes := int(harvest_effect.get("dashes_started"))
		if played(&"ultimate_last_harvest") > dashes:
			early_cues += 1
		if dashes != seen_dashes:
			seen_dashes = dashes
			(stamps["harvest"] as Array).append(Engine.get_physics_frames())
			if played(&"ultimate_last_harvest") == dashes:
				cue_with_dash += 1
		if int(harvest_effect.get("phase")) == 2 and int(harvest_effect.get("dash_index")) > aim_set_for:
			aim_set_for = int(harvest_effect.get("dash_index"))
			Fixture.pin_aim(gi, harvest, Vector3.LEFT if aim_set_for % 2 == 0 else Vector3.RIGHT)
		await physics_frame
	print("info: harvest cues=%d dashes=%d with_dash=%d early=%d stamps=%s" % [played(&"ultimate_last_harvest"), seen_dashes, cue_with_dash,
		early_cues, str(stamps["harvest"])])
	check(harvest_ok and played(&"ultimate_last_harvest") == 9 and seen_dashes == 9 and int(harvest_effect.get("dash_cues")) == 9,
		"Last Harvest: NINE cuts for nine executed dashes")
	check(cue_with_dash == 9 and early_cues == 0, "Last Harvest: each cut started in the step its dash started, never ahead of a dash")
	Fixture.pin_aim(gi, harvest, Vector3.RIGHT)
	quiet_audio()
	Fixture.fill_charge(harvest)
	var again: bool = Fixture.controller_of(harvest).request_activation()
	await physics(steps(1.0))
	var cut_before := played(&"ultimate_last_harvest")
	var dashes_before := int(harvest_effect.get("dashes_started"))
	harvest.finish_run(false, &"hit")
	await frames(90)
	check(again and cut_before >= 2 and cut_before <= 4 and played(&"ultimate_last_harvest") == cut_before
		and int(harvest_effect.get("dashes_started")) == dashes_before,
		"Last Harvest interrupted: %d cuts played, NONE for the dropped dashes after the result" % cut_before)
	# GRAVITY CORE: a compact activation cue, nothing per pulled enemy or tick.
	var core: Node = await _arena(Catalog.GRAVITY_CORE, 5806)
	var pulled: Array[Node3D] = []
	for index in range(6):
		var angle := TAU * float(index) / 6.0
		pulled.append(Fixture.spawn(core, TANK, Vector3(1.2 + cos(angle) * 2.6, 0.0, sin(angle) * 2.6), 300.0))
	var hit_sound := StringName((pulled[0].get("definition") as EnemyDefinition).hit_sound)
	await physics(2)
	quiet_audio()
	var core_ok: bool = await Fixture.activate(self, core)
	await physics(steps(3.0))
	var core_effect := Fixture.effect_of(core)
	check(core_ok and played(&"ultimate_gravity_core") == 1 and requests(core) == {&"ultimate_gravity_core": 1}
		and int(core_effect.get("tick_hits")) >= 30 and (hit_sound == &"" or played(hit_sound) == 0),
		"Gravity Core: ONE activation cue for %d tick hits; no hit sound per pulled enemy (%s x %d)" % [int(core_effect.get("tick_hits")),
		hit_sound, played(hit_sound)])
	Fixture.controller_of(core).cancel_for_travel()
	# READY: the charge-ready chime plays once.
	await physics(4)
	quiet_audio()
	var controller := Fixture.controller_of(core)
	var ready_before := int(controller.get("ready_cues"))
	(controller.get("charge") as RefCounted).call("add_active_time", Catalog.CHARGE_SECONDS - 0.2)
	await physics(steps(1.5))
	check(int(controller.get("ready_cues")) == ready_before + 1 and played(&"ultimate_ready") == 1,
		"ultimate_ready plays ONCE when the charge fills in live combat, never again while it stays ready")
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
	var refused_before := int(ga.stats["pool_refused"])
	var burn := bool(ga.play_sfx(&"ultimate_burn"))
	var cast := bool(ga.play_sfx(&"ultimate_crossfire")) and (ga.get_playing_sfx() as Array).has(&"ultimate_crossfire")
	await create_timer(0.25, true, false, true).timeout
	var cut := bool(ga.play_sfx(&"ultimate_last_harvest", 1.2)) and (ga.get_playing_sfx() as Array).has(&"ultimate_last_harvest")
	var report := bool(ga.play_sfx(&"gun_shot", Catalog.SUN_BARRAGE_PITCH))
	print("info: pool burn=%s cast=%s cut=%s report=%s voices=%d" % [str(burn), str(cast), str(cut), str(report), int(ga.get_active_voice_count())])
	check(cast and cut and report and int(ga.get_active_voice_count()) <= 16,
		"under that load the activation cue, the next dash cut (same cast group) and the barrage report are each admitted")
	check(not burn and int(ga.stats["pool_refused"]) == refused_before + 1,
		"the decorative burn crackle refuses to evict any voice of the full pool (steal_pool = false)")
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


func _pitched(samples: PackedFloat32Array, pitch: float) -> PackedFloat32Array:
	# A fixed playback pitch as linear resampling (GameAudio's pitch_scale).
	if is_equal_approx(pitch, 1.0) or pitch <= 0.0:
		return samples
	var result := PackedFloat32Array()
	result.resize(maxi(1, floori(float(samples.size()) / pitch)))
	for index in range(result.size()):
		var source := float(index) * pitch
		var low := mini(floori(source), samples.size() - 1)
		var high := mini(low + 1, samples.size() - 1)
		result[index] = lerpf(samples[low], samples[high], source - float(low))
	return result


func _mean_gap(frames_list: Array) -> float:
	# Mean seconds between consecutive stamped cue starts; -1 without two.
	if frames_list.size() < 2:
		return -1.0
	return float(int(frames_list[frames_list.size() - 1]) - int(frames_list[0])) / float(frames_list.size() - 1) \
		/ float(Engine.physics_ticks_per_second)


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
	# EVENT TIMES come from the catalog numbers the runtime uses and are bound
	# to the cue starts measured in the arena section.
	var harvest := Catalog.tuning(Catalog.LAST_HARVEST)
	var dash_period := float(harvest["dash_seconds"]) + float(harvest["gap"])
	var sun := Catalog.tuning(Catalog.SUN_LANCE)
	var cadence := float(int(sun["cadence_cue_every"])) / float(sun["volleys_per_second"])
	var tolerance := float(BIND_TICKS) / float(Engine.physics_ticks_per_second)
	var harvest_gap := _mean_gap(stamps["harvest"])
	var sun_gap := _mean_gap(stamps["sun"])
	print("info: timeline harvest mix gap %.3f real %.3f; sun cadence mix gap %.3f real %.3f" % [dash_period, harvest_gap, cadence, sun_gap])
	check(harvest_gap > 0.0 and absf(harvest_gap - dash_period) <= tolerance,
		"timeline: the nine-dash mix gap (%.3f s) matches the measured dash starts (%.3f s) within %d ticks" % [dash_period, harvest_gap, BIND_TICKS])
	check(sun_gap > 0.0 and absf(sun_gap - cadence) <= tolerance,
		"timeline: the barrage cadence gap (%.3f s) matches the measured report starts (%.3f s) within %d ticks" % [cadence, sun_gap, BIND_TICKS])
	# A Sun Lance activation and its throttled barrage cadence over hits / deaths.
	var mix_a: Array = [[0.0, &"ultimate_sun_lance", 1.0]]
	for index in range(roundi(float(sun["duration"]) / cadence)):
		mix_a.append([0.02 + cadence * float(index), &"gun_shot", Catalog.SUN_BARRAGE_PITCH])
	for index in range(8):
		mix_a.append([0.4 + 0.55 * float(index), &"enemy_hit", 1.0])
		mix_a.append([0.65 + 0.55 * float(index), &"walker_death", 1.0])
	entries.append(_export_mix(sfx, folder, "sun_barrage",
		"Sun Lance activation, the pistol report at pitch %.2f every %.3f s (one per %d volleys) for %.1f s, enemy hits and walker deaths"
			% [Catalog.SUN_BARRAGE_PITCH, cadence, int(sun["cadence_cue_every"]), float(sun["duration"])],
		mix_a, {&"ultimate_sun_lance": 1, &"gun_shot": roundi(float(sun["duration"]) / cadence)}))
	# The nine-dash Last Harvest with rising pitch over deaths.
	var mix_b: Array = []
	for index in range(int(harvest["dashes"])):
		mix_b.append([dash_period * float(index), &"ultimate_last_harvest", 1.0 + 0.04 * float(index)])
		mix_b.append([dash_period * float(index) + 0.08, &"walker_death", 1.0])
	entries.append(_export_mix(sfx, folder, "harvest_nine_dashes",
		"Nine Last Harvest cuts %.3f s apart (dash %.3f s + gap %.2f s), pitch rising 0.04 per dash, a walker death after each cut"
			% [dash_period, float(harvest["dash_seconds"]), float(harvest["gap"])],
		mix_b, {&"ultimate_last_harvest": int(harvest["dashes"])}))
	# Crossfire volleys, then Titan swings and a Gravity Core cast.
	var mix_c: Array = [[0.0, &"ultimate_crossfire", 1.0]]
	for index in range(3):
		mix_c.append([0.5 + 0.9 * float(index), &"shotgun_blast", 1.0])
		mix_c.append([0.5 + 0.9 * float(index) + 0.405, &"shotgun_pump", 1.0])
		mix_c.append([0.52 + 0.9 * float(index), &"enemy_hit", 1.0])
	mix_c.append([3.4, &"ultimate_titan_scythe", 1.0])
	for index in range(3):
		mix_c.append([4.1 + 0.6 * float(index), &"scythe_swing", 0.72])
	mix_c.append([6.0, &"ultimate_gravity_core", 1.0])
	entries.append(_export_mix(sfx, folder, "crossfire_titan_gravity",
		"Crossfire activation and three instant volleys (ONLY the normal shotgun report + pump per trigger), a Titan Scythe activation with three swings at pitch 0.72, a Gravity Core cast",
		mix_c, {&"ultimate_crossfire": 1, &"shotgun_blast": 3, &"ultimate_titan_scythe": 1, &"scythe_swing": 3, &"ultimate_gravity_core": 1}))
	var path := folder.path_join("manifest.json")
	var handle := FileAccess.open(path, FileAccess.WRITE)
	check(handle != null, "manifest written")
	if handle != null:
		handle.store_string(JSON.stringify({"generator": "tests/audio/ultimate_pixel_audio.gd", "sample_rate": SAMPLE_RATE,
			"format": "16-bit PCM mono WAV", "notes": [
				"one_shot = an isolated cue at its mix gain (volume_db).",
				"Mixes: an offline copy of GameAudio's per-group min_interval and max_voices (steal = cut the group's oldest voice, else drop); fixed pitches are linear resampling.",
				"Not modelled offline: pitch jitter, the 16-voice global pool and its priorities, the SFX bus limiter, music. Mixes are the UNSCALED sum of the accepted events (applied_gain_db is always 0.0); a raw peak >= 0.99 fails the export instead of being scaled.",
				"The real GameAudio (admission, throttles, the 16-voice pool) is exercised by the arena and pool sections with the dummy audio driver: real timing, no audible capture.",
				"Numeric checks are not a listening approval; nobody has listened to these files in this package."],
			"files": entries}, "  "))
		handle.close()
		print("MANIFEST ", path)


func _export_mix(sfx: Dictionary, folder: String, mix_name: String, description: String, mix_requests: Array,
		want: Dictionary) -> Dictionary:
	mix_requests.sort_custom(func(a: Array, b: Array) -> bool: return float(a[0]) < float(b[0]))
	var file_name := "mix_%s.wav" % mix_name
	var events: Array = []
	var last_start := {}
	var voices := {}
	var scheduled: Array = []
	var counts := {}
	var length := 0
	for request: Array in mix_requests:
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
		events.append({"at": snappedf(float(request[0]), 0.001), "id": String(id), "pitch": float(request[2]), "result": result})
		if result != "started" and result != "stole":
			continue
		counts[id] = int(counts.get(id, 0)) + 1
		last_start[group] = start
		var rendered: PackedFloat32Array = _pitched(bank.render_sfx(id), float(request[2]))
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
	check(finite and raw_peak > 0.0 and raw_peak < OUTPUT_CEILING,
		"%s: finite, audible and with raw headroom: the unscaled sum peaks at %.3f < %.2f with no post-gain" % [file_name, raw_peak, OUTPUT_CEILING])
	var all_started := true
	for id: Variant in want:
		all_started = all_started and int(counts.get(id, 0)) == int(want[id])
	check(all_started, "%s: every listed cue starts as often as its real events %s (got %s)" % [file_name, str(want), str(counts)])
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
