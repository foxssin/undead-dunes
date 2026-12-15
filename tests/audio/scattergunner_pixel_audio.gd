extends SceneTree

# ---------------------------------------------------------------------------
# SCATTERGUNNER PIXEL audio (Scattergunner pixel-art pass): numeric checks of
# the retuned Scattergunner cues, their routing per REAL event and audition WAVs
# for a human reviewer. A numeric pass is NOT a listening approval; this suite
# never listens to anything itself.
#
#   catalog   shotgun_blast / shotgun_pump / double_blast / shrapnel_* keep
#             their playback fields (group, voices, interval, stealing,
#             priority, level); heavy_impact_collision is decorative
#             (priority 0, steal false, steal_pool false, own throttled
#             group); the Gunslinger / Reaper / UI / warning cues are not
#             re-layered here (their fields are compared with the bank)
#   pcm       finite, normalized, deterministic, silent edges, one-shot mix
#             headroom; shotgun_blast = wide noise attack + short low body,
#             ending before the earliest pump; shotgun_pump = two separated
#             clicks; double_blast = shorter and lighter than the blast;
#             shrapnel cues far shorter than the blast; heavy impact = a short
#             low thump
#   arena     REAL Player / ShrapnelField / Heavy Impact events: one report per
#             volley (never per pellet), the follow-up's own double_blast, the
#             pump once per trigger, one shard group cue per trigger, one
#             impact event per confirmed collision; pixel accents silent
#   pool      the REAL GameAudio: same-instant impact cues collapse; a
#             16-voice pool refuses the decorative impact / shard cues
#             (pool_refused, evicting nothing) while infection_warning,
#             jackal_growl and the shotgun report are admitted
#   export    one_shot_<id>.wav at mix gain and two mixes through an offline
#             copy of the router bundling and GameAudio's per-group throttle /
#             voice limits:
#               mix_sg_rapid           rapid Scattergunner fire with Double
#                                      Blast, pumps, pellet hits, shards and
#                                      Heavy Impacts
#               mix_sg_under_warnings  Scattergunner fire under infection,
#                                      jackal and boss warnings plus lava and
#                                      poison onsets
#             OFFLINE LIMITS: no pitch jitter, no 16-voice global pool or its
#             priorities, no SFX bus limiter (a sum above -1 dBFS is scaled and
#             the gain recorded). The real router / pool is tested above.
#
#   <godot_console.exe> --headless --path . --audio-driver Dummy \
#       --script res://tests/audio/scattergunner_pixel_audio.gd [-- --out=<absolute folder>]
# Writes into tests/output/scattergunner_pixel_audio/ (git-ignored, gets a
# .gdignore) unless --out is given. Prints "SECTION ...", "WROTE ...",
# "info: ..." and "SCATTERGUNNER PIXEL AUDIO files=N CHECKS=K FAILURES=M
# sections=S/T"; exits 1 on any failure. All four persistence leases;
# settings/profile files compared by SHA-256.
# ---------------------------------------------------------------------------

const Paths := preload("res://tests/support/test_paths.gd")
const Art := preload("res://scripts/presentation/scattergunner_pixel_art.gd")
const SkillAudio := preload("res://scripts/audio/character_skill_audio.gd")
const ImpactContext := preload("res://scripts/combat/impact_context.gd")
const BANK_PATH := "res://scripts/audio/sound_bank.gd"
const SYNTH_PATH := "res://scripts/audio/retro_synth.gd"
const ARENA_SCENE := "res://scenes/run/arena.tscn"
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const SHOTGUN := "res://data/weapons/shotgun.tres"
const WALKER := "res://data/enemies/walker.tres"
const SUBFOLDER := "scattergunner_pixel_audio"
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
const SAMPLE_RATE := 22050
const WINDOW := 110
const OUTPUT_CEILING := 0.891
const FRAME := 1.0 / 60.0
const SCATTERGUNNER := 2
const ONE_SHOTS: Array[StringName] = [&"shotgun_blast", &"shotgun_pump", &"double_blast", &"shrapnel_scatter",
	&"shrapnel_sting", &"heavy_impact_collision"]
# The playback fields these cues had BEFORE the pixel-art re-layering (only their layers changed).
const KEPT_FIELDS := {
	&"shotgun_blast": {"volume_db": -9.0, "pitch_jitter": 0.04, "group": &"shotgun", "max_voices": 2, "min_interval": 0.0,
		"steal": true, "priority": 1, "gameplay": true},
	&"shotgun_pump": {"volume_db": -10.0, "pitch_jitter": 0.03, "group": &"pump", "max_voices": 1, "min_interval": 0.0,
		"steal": true, "priority": 1, "gameplay": true},
	&"double_blast": {"volume_db": -11.0, "pitch_jitter": 0.04, "group": &"shotgun", "max_voices": 2, "min_interval": 0.0,
		"steal": true, "priority": 1, "gameplay": true},
	&"shrapnel_scatter": {"volume_db": -16.0, "pitch_jitter": 0.05, "group": &"skill_shrapnel", "max_voices": 1,
		"min_interval": 0.08, "steal": false, "steal_pool": false, "priority": 0, "gameplay": true},
	&"shrapnel_sting": {"volume_db": -19.0, "pitch_jitter": 0.06, "group": &"skill_shrapnel_hit", "max_voices": 1,
		"min_interval": 0.1, "steal": false, "steal_pool": false, "priority": 0, "gameplay": true},
}
# Groups of weapon / UI / warning / player-state voices a decorative cue may
# never share.
const PROTECTED_GROUPS: Array[StringName] = [&"gun", &"shotgun", &"pump", &"melee", &"ui", &"ui_move", &"infection",
	&"enemy_hit", &"crit", &"ricochet"]
# Routed through the run's CharacterSkillAudio (offline copy in the mixes).
const ROUTED: Array[StringName] = [&"shrapnel_scatter", &"shrapnel_sting", &"heavy_impact_collision"]
# Pool fill (pitch 0.2 = five times longer, FILL_GAP apart): long voices first.
const FILL: Array[StringName] = [&"tank_roar", &"scorpion_burrow", &"tank_death", &"powder_blast", &"vulture_dive",
	&"walker_death", &"ricochet", &"runner_death", &"steady_ready", &"crit_hit", &"jackal_lunge", &"gun_shot", &"gun_shot",
	&"gun_shot", &"powder_mark_set", &"bleed_rend"]
const FILL_GAP := 0.04
# Checks per section (counted from the source; no padding).
const SECTION_MINIMUMS := {"catalog": 10, "pcm": 38, "arena": 10, "pool": 6, "export": 15}

var checks := 0
var failures := 0
var files := 0
var section := ""
var section_counts := {}
var bank: GDScript
var synth: GDScript
var ga: Node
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


func steps(seconds: float) -> int:
	return int(ceilf(seconds * float(Engine.physics_ticks_per_second)))


func _initialize() -> void:
	_run_suite.call_deferred()


func _run_suite() -> void:
	ga = root.get_node("GameAudio")
	gp = root.get_node("GameProgress")
	session = root.get_node("RunSession")
	var gi: Node = root.get_node("GameInput")
	var gl: Node = root.get_node("GameLocale")
	var stamps := _file_stamps()
	var saved_character: int = session.selected_character
	gi.begin_debug_lease()
	gl.begin_debug_lease()
	ga.debug_persistence_leases += 1
	gp.begin_debug_lease()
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
	# The title screen starts the looping title music. Quitting while it plays
	# left its AudioStreamPlaybackWAV (and the cached looping AudioStreamWAV it
	# holds, with the "Music" bus name) alive in the AudioServer at exit, so
	# every voice and the music are stopped through GameAudio's own API and the
	# audio thread gets time to drop the playbacks before quit().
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
	print("SCATTERGUNNER PIXEL AUDIO files=%d CHECKS=%d FAILURES=%d sections=%d/%d" % [files, checks, failures, complete,
		SECTION_MINIMUMS.size()])
	quit(0 if failures == 0 and files == ONE_SHOTS.size() + 2 and complete == SECTION_MINIMUMS.size() else 1)


func _file_stamps() -> Dictionary:
	var result := {}
	for path: String in PERSISTED:
		result[path] = FileAccess.get_sha256(path) if FileAccess.file_exists(path) else "missing"
	return result


func quiet_audio() -> void:
	# Stop old voices BEFORE resetting counters (later checks assume an idle pool).
	ga.stop_all_sfx()
	ga.reset_stats()


func played(id: StringName) -> int:
	return int(ga.sfx_counts.get(id, 0))


func routed(arena: Node, table: String, cue: StringName) -> int:
	var router: RefCounted = arena.combat.skill_audio
	return int((router.get(table) as Dictionary).get(cue, 0))


# ---------------------------------------------------------------- catalog --

func _test_catalog(sfx: Dictionary) -> void:
	begin("catalog")
	for id: StringName in KEPT_FIELDS:
		var kept: Dictionary = KEPT_FIELDS[id]
		var spec: Dictionary = sfx.get(id, {})
		var same := not spec.is_empty()
		for key: String in kept:
			same = same and spec.has(key) and spec[key] == kept[key]
		check(same, "%s keeps its playback fields (only the layers were retuned)" % id)
	var impact: Dictionary = sfx.get(Art.IMPACT_CUE, {})
	check(Art.IMPACT_CUE == &"heavy_impact_collision" and bool(bank.has_sfx(Art.IMPACT_CUE)), "the impact cue exists in the bank")
	check(int(impact.get("priority", -1)) == 0 and not bool(impact.get("steal", true)) and not bool(impact.get("steal_pool", true))
		and bool(impact.get("gameplay", false)), "heavy_impact_collision is decorative (priority 0, never steals, gameplay)")
	var group := StringName(impact.get("group", &""))
	check(not PROTECTED_GROUPS.has(group) and int(impact.get("max_voices", 9)) == 1 and float(impact.get("min_interval", 0.0)) >= 0.1
		and float(impact.get("volume_db", 0.0)) <= -11.0, "its own throttled group %s (1 voice, >= 0.1 s, <= -11 dB)" % group)
	var layers: Array = impact.get("layers", [])
	var soft := true
	for layer: Dictionary in layers:
		if float(layer.get("at", 0.0)) <= 0.0 and float(layer.get("attack", 0.003)) < 0.004:
			soft = false
		if String(layer.get("wave", "pulse")) == "noise" and not layer.has("lp0"):
			soft = false
	check(soft and layers.size() >= 2 and layers.size() <= 6, "soft decorative start, filtered noise only, 2..6 layers")
	check(not SkillAudio.ROUTED_CUES.has(Art.IMPACT_CUE) and SkillAudio.ROUTED_CUES.size() == 7,
		"the router's documented cue set is unchanged (the impact cue uses its frame bundling only)")


# -------------------------------------------------------------------- pcm --

func _test_pcm(sfx: Dictionary) -> void:
	begin("pcm")
	var renders := {}
	for id: StringName in ONE_SHOTS:
		var samples: PackedFloat32Array = bank.render_sfx(id)
		renders[id] = samples
		var measured := _measure(samples)
		var gain := db_to_linear(float((sfx[id] as Dictionary).get("volume_db", 0.0)))
		print("info: pcm %s seconds=%.3f peak=%.4f rms=%.4f mix_peak_dbfs=%.1f low_share=%.3f" % [String(id),
			float(samples.size()) / SAMPLE_RATE, float(measured["peak"]), float(measured["rms"]),
			linear_to_db(float(measured["peak"]) * gain), _band_share(samples, 40.0, 200.0)])
		check(bool(measured["finite"]) and float(measured["peak"]) > 0.5 and float(measured["peak"]) <= 0.8001,
			"%s: finite, normalized to the bank peak (%.4f)" % [id, float(measured["peak"])])
		check(absf(samples[0]) < 0.000001 and absf(samples[samples.size() - 1]) < 0.000001 and bank.render_sfx(id) == samples,
			"%s: silent edges, deterministic" % id)
		check(float(measured["peak"]) * gain <= db_to_linear(-8.0) + 0.0001, "%s: one-shot mix peak at or below -8 dBFS" % id)
		var spec: Dictionary = sfx[id]
		var edges := _ramp_problem(spec, samples)
		check(edges.is_empty(), "%s: attack / tail boundaries are ramped (every layer fades in and out over >= 1 ms, none is cut off, the first / last 2 ms follow the edge fade) %s"
			% [id, edges])
		var step_report := _step_report(spec, samples)
		print("info: pcm %s largest adjacent step %.3f at %.2f ms (allowed there %.3f by layers %s); tightest step/allowed ratio %.3f at %.2f ms"
			% [String(id), float(step_report["max_jump"]), float(step_report["jump_ms"]), float(step_report["bound_at_jump"]),
			str(step_report["layers_at_jump"]), float(step_report["worst_ratio"]), float(step_report["worst_ms"])])
		check(String(step_report["problem"]).is_empty(),
			"%s: no unexplained discontinuity - every adjacent-sample step stays within what its declared layers' waveform edges and ramps allow (largest %.3f at %.2f ms) %s"
			% [id, float(step_report["max_jump"]), float(step_report["jump_ms"]), String(step_report["problem"])])
	var blast: PackedFloat32Array = renders[&"shotgun_blast"]
	var pump: PackedFloat32Array = renders[&"shotgun_pump"]
	var follow: PackedFloat32Array = renders[&"double_blast"]
	var blast_seconds := float(blast.size()) / SAMPLE_RATE
	var weapon := load(SHOTGUN) as WeaponDefinition
	var earliest_pump := weapon.minimum_interval * weapon.follow_up_delay_fraction
	var slowest := 1.0 - float((sfx[&"shotgun_blast"] as Dictionary).get("pitch_jitter", 0.0))
	check(blast_seconds / slowest <= earliest_pump, "shotgun_blast (%.3f s at the slowest jitter) ends before the earliest pump (%.4f s)"
		% [blast_seconds / slowest, earliest_pump])
	var attack_hiss := _high_energy(blast, 0.0, 0.03)
	var late_hiss := _high_energy(blast, 0.12, 0.18)
	check(attack_hiss > late_hiss * 4.0, "shotgun_blast opens with a wide noise attack (%.5f vs %.5f later)" % [attack_hiss, late_hiss])
	var blast_low := _band_share(blast, 40.0, 200.0)
	var follow_low := _band_share(follow, 40.0, 200.0)
	check(blast_low > 0.1, "shotgun_blast carries a short low body (40-200 Hz share %.3f)" % blast_low)
	var follow_seconds := float(follow.size()) / SAMPLE_RATE
	check(follow_seconds < blast_seconds * 0.8 and follow_low < blast_low,
		"double_blast is shorter (%.3f s) and lighter in the low body (%.3f < %.3f)" % [follow_seconds, follow_low, blast_low])
	var follow_db := float((sfx[&"double_blast"] as Dictionary).get("volume_db", 0.0))
	check(follow_db <= float((sfx[&"shotgun_blast"] as Dictionary).get("volume_db", 0.0)) - 1.0,
		"double_blast stays below the full report's level")
	var pump_env := _envelope(pump)
	var click_a := _window(pump_env, 0.0, 0.015)
	var gap := _window(pump_env, 0.05, 0.08)
	var click_b := _window(pump_env, 0.1, 0.12)
	print("info: pcm pump click_a=%.4f gap=%.4f click_b=%.4f" % [click_a, gap, click_b])
	check(click_a > gap and click_b > gap * 2.0 and click_b > click_a, "shotgun_pump: two separated mechanical clicks, the lock heavier")
	var scatter_seconds := float((renders[&"shrapnel_scatter"] as PackedFloat32Array).size()) / SAMPLE_RATE
	var sting_seconds := float((renders[&"shrapnel_sting"] as PackedFloat32Array).size()) / SAMPLE_RATE
	check(scatter_seconds <= 0.12 and sting_seconds <= 0.07 and scatter_seconds < blast_seconds * 0.7,
		"shrapnel cues are far shorter than a blast (%.3f / %.3f s)" % [scatter_seconds, sting_seconds])
	var thump: PackedFloat32Array = renders[Art.IMPACT_CUE]
	check(_band_share(thump, 40.0, 200.0) > 0.2 and float(thump.size()) / SAMPLE_RATE <= 0.13,
		"heavy_impact_collision is a short low material thump")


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


func _sfx_peak() -> float:
	return float(bank.get_script_constant_map().get("SFX_PEAK", 0.8))


func _edge_fade_samples(size: int) -> int:
	# SoundBank.render_sfx fades the first / last 2 ms (RetroSynth.fade_edges).
	return mini(int(0.002 * SAMPLE_RATE), size >> 1)


func _ramp_problem(spec: Dictionary, samples: PackedFloat32Array) -> String:
	# ATTACK / TAIL boundaries, where a real click lives: every layer fades in
	# and out over at least 1 ms (so no layer starts or stops on a step), ends
	# inside the rendered buffer (nothing is cut off), and the cue's first and
	# last 2 ms stay under the edge-fade ramp from silence.
	var size := samples.size()
	var minimum := int(0.001 * SAMPLE_RATE)
	for layer: Dictionary in spec.get("layers", []):
		var start := int(float(layer.get("at", 0.0)) * SAMPLE_RATE)
		var count := int(float(layer.get("len", 0.1)) * SAMPLE_RATE)
		var attack := int(float(layer.get("attack", 0.003)) * SAMPLE_RATE)
		var release := int(float(layer.get("release", 0.02)) * SAMPLE_RATE)
		if attack < minimum or release < minimum:
			return "(layer at %d: ramps of %d / %d samples)" % [start, attack, release]
		if start + count > size:
			return "(layer at %d cut off at %d samples)" % [start, size]
	var fade := _edge_fade_samples(size)
	var peak := _sfx_peak()
	for index in range(fade):
		var limit := peak * float(index) / float(fade) + 0.0001
		if absf(samples[index]) > limit or absf(samples[size - 1 - index]) > limit:
			return "(edge sample %d above its fade ramp %.4f)" % [index, limit]
	return ""


func _layer_envelope(index: int, count: int, attack: int, release: int) -> float:
	# RetroSynth.add_layer's attack / release ramp (decay <= 1 only lowers it).
	if index < 0 or index >= count:
		return 0.0
	var level := 1.0
	if index < attack:
		level *= float(index) / float(attack)
	var remaining := count - index
	if remaining < release:
		level *= float(remaining) / float(release)
	return level


func _step_report(spec: Dictionary, samples: PackedFloat32Array) -> Dictionary:
	# INTENDED vs UNEXPLAINED discontinuities. render_sfx = the sum of the
	# declared layers (RetroSynth.add_layer), normalized to SFX_PEAK, edges
	# faded. Between two adjacent samples one layer can move by at most
	#   vol * (wave_step * env(i) + amp * (|env(i) - env(i-1)| + env(i-1) * (1 - decay_step)))
	# with env its attack / release ramp and wave_step what its waveform can do
	# in one sample: 2 for a pulse edge or an unfiltered LFSR flip (INTENDED
	# broadband edges), 2 * alpha(max cutoff) for low-passed noise, 4 * f_max *
	# (1 + vib_depth) / rate for a triangle. Summed over the active layers, times
	# the normalize gain, plus the edge fade's own slope, this bounds every
	# legitimate step. A click (a layer switching on / off as a step, a
	# truncated or wrapped buffer, a stray sample) exceeds it.
	var result := {"problem": "", "max_jump": 0.0, "jump_ms": 0.0, "bound_at_jump": 0.0, "layers_at_jump": [],
		"worst_ratio": 0.0, "worst_ms": 0.0}
	var layers: Array = spec.get("layers", [])
	var length := 0.0
	for layer: Dictionary in layers:
		length = maxf(length, float(layer.get("at", 0.0)) + float(layer.get("len", 0.1)))
	var raw: PackedFloat32Array = synth.new_buffer(length + 0.01)
	for layer: Dictionary in layers:
		raw = synth.add_layer(raw, layer, false)
	var size := samples.size()
	if raw.size() != size:
		result["problem"] = "(render has %d samples, its layers %d)" % [size, raw.size()]
		return result
	var raw_peak := 0.0
	for value in raw:
		raw_peak = maxf(raw_peak, absf(value))
	var gain := _sfx_peak() / raw_peak if raw_peak > 0.000001 else 0.0
	var fade := _edge_fade_samples(size)
	var last := size - 1
	var fades := PackedFloat32Array()
	fades.resize(size)
	for index in range(size):
		var level := 1.0
		if index < fade:
			level = float(index) / float(fade)
		elif last - index < fade:
			level = float(last - index) / float(fade)
		fades[index] = level
		if absf(samples[index] - raw[index] * gain * level) > 0.00002:
			result["problem"] = "(sample %d is not its declared layers: %.5f vs %.5f)" % [index, samples[index],
				raw[index] * gain * level]
			return result
	# Per layer: [start, count, attack, release, vol, wave_step, amp, 1 - decay_step, wave name].
	var shapes: Array = []
	for layer: Dictionary in layers:
		var wave := String(layer.get("wave", "pulse"))
		var f0 := float(layer.get("f0", 440.0))
		var f1 := float(layer.get("f1", f0))
		if layer.has("note"):
			f0 = float(synth.midi_to_hz(float(layer["note"])))
			f1 = float(synth.midi_to_hz(float(layer.get("note_to", layer["note"]))))
		var wave_step := 2.0
		var amp := 1.0
		if wave == "triangle":
			wave_step = 4.0 * maxf(f0, f1) * (1.0 + float(layer.get("vib_depth", 0.0))) / float(SAMPLE_RATE)
		elif wave == "noise":
			if layer.has("lp0"):
				var cutoff := maxf(float(layer["lp0"]), float(layer.get("lp1", layer["lp0"])))
				wave_step = 2.0 * (1.0 - exp(-TAU * cutoff / float(SAMPLE_RATE)))
		else:
			amp = 1.0 + absf(2.0 * clampf(float(layer.get("duty", 0.5)), 0.05, 0.95) - 1.0)
		shapes.append([int(float(layer.get("at", 0.0)) * SAMPLE_RATE), int(float(layer.get("len", 0.1)) * SAMPLE_RATE),
			maxi(1, int(float(layer.get("attack", 0.003)) * SAMPLE_RATE)), maxi(1, int(float(layer.get("release", 0.02)) * SAMPLE_RATE)),
			float(layer.get("vol", 0.5)), wave_step, amp, 1.0 - exp(-float(layer.get("decay", 0.0)) / float(SAMPLE_RATE)),
			wave + (" lp" if layer.has("lp0") else "")])
	for index in range(1, size):
		var allowed_raw := 0.0
		var active: Array = []
		for shape: Array in shapes:
			var local := index - int(shape[0])
			if local < 0 or local > int(shape[1]):
				continue
			var now := _layer_envelope(local, int(shape[1]), int(shape[2]), int(shape[3]))
			var before := _layer_envelope(local - 1, int(shape[1]), int(shape[2]), int(shape[3]))
			allowed_raw += float(shape[4]) * (float(shape[5]) * now + float(shape[6]) * (absf(now - before) + before * float(shape[7])))
			active.append(String(shape[8]))
		var allowed := gain * (allowed_raw * fades[index] + absf(raw[index - 1]) * absf(fades[index] - fades[index - 1]))
		var jump := absf(samples[index] - samples[index - 1])
		var ratio := jump / allowed if allowed > 0.0 else (0.0 if jump <= 0.00002 else INF)
		if jump > float(result["max_jump"]):
			result["max_jump"] = jump
			result["jump_ms"] = 1000.0 * float(index) / float(SAMPLE_RATE)
			result["bound_at_jump"] = allowed
			result["layers_at_jump"] = active
		if ratio > float(result["worst_ratio"]):
			result["worst_ratio"] = ratio
			result["worst_ms"] = 1000.0 * float(index) / float(SAMPLE_RATE)
		if jump > allowed * 1.0001 + 0.00002 and String(result["problem"]).is_empty():
			result["problem"] = "(step %.4f at %.2f ms exceeds the %.4f its layers %s allow)" % [jump,
				1000.0 * float(index) / float(SAMPLE_RATE), allowed, str(active)]
	return result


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


func _window(envelope: PackedFloat32Array, from_seconds: float, to_seconds: float) -> float:
	var per_window := float(WINDOW) / float(SAMPLE_RATE)
	var first := clampi(int(from_seconds / per_window), 0, maxi(envelope.size() - 1, 0))
	var last := clampi(int(to_seconds / per_window), first, maxi(envelope.size() - 1, 0))
	var total := 0.0
	for index in range(first, last + 1):
		total += envelope[index]
	return total / float(last - first + 1)


func _high_energy(samples: PackedFloat32Array, from_seconds: float, to_seconds: float) -> float:
	# Energy above ~2 kHz (input minus a one-pole low-pass) inside a window.
	var alpha := 1.0 - exp(-TAU * 2000.0 / float(SAMPLE_RATE))
	var low := 0.0
	var energy := 0.0
	var first := int(from_seconds * SAMPLE_RATE)
	var last := mini(int(to_seconds * SAMPLE_RATE), samples.size())
	for index in range(last):
		low += alpha * (samples[index] - low)
		if index >= first:
			var high := samples[index] - low
			energy += high * high
	return energy / float(maxi(last - first, 1))


func _band_share(samples: PackedFloat32Array, low_hz: float, high_hz: float) -> float:
	# Energy between two one-pole low-passes, relative to the whole cue.
	var upper := 1.0 - exp(-TAU * high_hz / float(SAMPLE_RATE))
	var lower := 1.0 - exp(-TAU * maxf(low_hz, 1.0) / float(SAMPLE_RATE))
	var a := 0.0
	var b := 0.0
	var band := 0.0
	var energy := 0.0
	for sample in samples:
		a += upper * (sample - a)
		b += lower * (sample - b)
		var value := a - b
		band += value * value
		energy += sample * sample
	return band / maxf(energy, 0.000001)


# ------------------------------------------------------------------ arena --

func _new_arena() -> Node:
	paused = false
	session.selected_character = SCATTERGUNNER
	session.selected_mode = 0
	session.selected_map_id = &"desert_dunes"
	session.set_ultimate(0, &"")
	var arena: Node = (load(ARENA_SCENE) as PackedScene).instantiate()
	for property in ["upgrade_seed", "loot_seed", "spawn_seed", "boss_seed", "oasis_seed", "area_seed", "mutation_seed"]:
		arena.set(property, 3232)
	change_scene_to_node(arena)
	await frames(5)
	arena.director.spawning_enabled = false
	arena.run_state.immunity_remaining = 1.0e6
	arena.combat.clear_transient_actors(null)
	await physics(2)
	return arena


func _spawn(arena: Node, offset: Vector3, health_multiplier: float) -> Node3D:
	var hero: Node3D = arena.player
	var enemy: Node3D = arena.director.spawn_definition(load(WALKER), {"health_multiplier": health_multiplier, "xp_reward": 0},
		hero.global_position + offset)
	if enemy != null:
		enemy.set("movement_speed", 0.0)
	return enemy


func _fire(arena: Node, direction: Vector3) -> void:
	arena.player.set("shot_cooldown", 0.0)
	arena.player.call("_perform_attack", direction)


func _test_arena() -> void:
	begin("arena")
	var arena: Node = await _new_arena()
	var player: Node3D = arena.player
	var stats: WeaponStats = player.call("get_stats")
	# One plain trigger: one report for every pellet, the pump once, later.
	quiet_audio()
	_fire(arena, Vector3.RIGHT)
	var pellets := int(arena.bullets.get_child_count())
	check(pellets == stats.projectile_count and pellets > 1 and played(&"shotgun_blast") == 1 and played(&"shotgun_pump") == 0,
		"a %d-pellet volley starts ONE shotgun_blast; the pump waits" % pellets)
	var pump_at := float(player.call("get_attack_interval", stats)) * (load(SHOTGUN) as WeaponDefinition).follow_up_delay_fraction
	await physics(steps(pump_at + 0.05))
	check(played(&"shotgun_pump") == 1 and played(&"shotgun_blast") == 1, "the pump plays ONCE, %.3f s after the blast (unchanged timing)" % pump_at)
	# Double Blast (fixture staging: live chance 1.0).
	await physics(steps(0.6))
	player.call("apply_upgrade", &"fast_pump")
	for index in range(3):
		player.call("apply_upgrade", &"double_blast")
	stats = player.call("get_stats")
	stats.double_blast_chance = 1.0
	quiet_audio()
	_fire(arena, Vector3.RIGHT)
	await physics(steps(0.3))
	check(int(player.get("double_blast_count")) >= 1 and played(&"double_blast") == 1 and played(&"shotgun_blast") == 1,
		"the real follow-up volley plays its own lighter double_blast once, never a second full report")
	stats.double_blast_chance = 0.0
	await physics(steps(0.6))
	# Shrapnel: one group cue per trigger, from accepted drops only.
	player.call("apply_upgrade", &"shrapnel_charge")
	arena.combat.clear_transient_actors(null)
	var events_before := routed(arena, "events", SkillAudio.SHRAPNEL_SCATTER)
	var requests_before := routed(arena, "requested", SkillAudio.SHRAPNEL_SCATTER)
	_fire(arena, Vector3.RIGHT)
	await physics(steps(0.45))
	check(routed(arena, "events", SkillAudio.SHRAPNEL_SCATTER) - events_before == int(arena.combat.shrapnel.dropped)
		and routed(arena, "requested", SkillAudio.SHRAPNEL_SCATTER) - requests_before == 1,
		"every accepted drop is an event; ONE scatter request per trigger")
	var spot: Vector3 = arena.combat.shrapnel.shard_point(0)
	var sting_before := routed(arena, "events", SkillAudio.SHRAPNEL_STING)
	_spawn(arena, spot - player.global_position + Vector3(0.1, 0.0, 0.0), 10.0)
	await physics(4)
	check(routed(arena, "events", SkillAudio.SHRAPNEL_STING) - sting_before == 1, "a real shard strike is ONE sting event")
	# Heavy Impact: one event per confirmed collision, at most 3 per trigger.
	arena.combat.clear_transient_actors(null)
	for index in range(3):
		player.call("apply_upgrade", &"stopping_power")
	await physics(steps(0.6))
	for index in range(5):
		var ray := Vector3.RIGHT.rotated(Vector3.UP, deg_to_rad(-25.0 + 12.5 * float(index)))
		_spawn(arena, ray * 4.5, 50.0)
		_spawn(arena, ray * 5.5, 50.0)
	await physics(3)
	quiet_audio()
	var impact_before := routed(arena, "events", Art.IMPACT_CUE)
	var bundled_before := routed(arena, "bundled", Art.IMPACT_CUE)
	var requested_before := routed(arena, "requested", Art.IMPACT_CUE)
	_fire(arena, Vector3.RIGHT)
	await physics(steps(1.0))
	var events := routed(arena, "events", Art.IMPACT_CUE) - impact_before
	var requested := routed(arena, "requested", Art.IMPACT_CUE) - requested_before
	var bundled := routed(arena, "bundled", Art.IMPACT_CUE) - bundled_before
	print("info: arena impacts events=%d bundled=%d requested=%d started=%d shown=%d" % [events, bundled, requested,
		played(Art.IMPACT_CUE), int(arena.combat.impact_collisions_shown)])
	check(events == 3 and events == bundled + requested, "three confirmed collisions: three accounted impact events")
	check(played(Art.IMPACT_CUE) >= 1 and played(Art.IMPACT_CUE) <= requested, "the group throttle never multiplies them")
	# Single-instant collisions are one request (router frame bundling).
	var router: RefCounted = SkillAudio.new()
	var sink_calls: Array = []
	router.set("sink", func(id: StringName, _pitch: float) -> bool:
		sink_calls.append(id)
		return true)
	for index in range(3):
		router.call("report", Art.IMPACT_CUE, 500, null)
	router.call("report", Art.IMPACT_CUE, 501, null)
	check(sink_calls.size() == 2, "three collisions in one physics frame are ONE request (next frame: one more)")
	# Pixel accents and their clock never request audio.
	quiet_audio()
	var fx: Node = arena.combat.scatter_fx
	for index in range(20):
		fx.call("spawn_hit", player.global_position, Vector3.RIGHT, false)
		fx.call("spawn_impact", player.global_position, Vector3.RIGHT)
		fx.call("spawn_sting", player.global_position)
	fx.call("advance", 0.5)
	check(int(ga.stats["played"]) == 0, "pixel accents and their clock never request audio")
	# An unstyled (legacy) impact context reports no cue at all.
	var legacy := ImpactContext.new(1.0)
	legacy.note_collision(Vector3.ZERO, Vector3.RIGHT)
	check(int(ga.stats["played"]) == 0 and legacy.collisions_noted == 1, "an unstyled context stays silent")


# ------------------------------------------------------------------- pool --

func _test_pool() -> void:
	begin("pool")
	quiet_audio()
	var started := 0
	for index in range(5):
		if bool(ga.play_sfx(Art.IMPACT_CUE)):
			started += 1
	check(started == 1, "five same-instant impact cues start ONE voice (%d)" % started)
	quiet_audio()
	for id: StringName in FILL:
		if not bool(ga.play_sfx(id, 0.2)):
			print("info: pool fill refused ", id)
		await create_timer(FILL_GAP, true, false, true).timeout
	var full := int(ga.get_active_voice_count())
	print("info: pool fill voices=%d playing=%s" % [full, str(ga.get_playing_sfx())])
	check(full == 16, "the 16-voice pool is saturated (%d)" % full)
	var refused_before := int(ga.stats["pool_refused"])
	await create_timer(0.1, true, false, true).timeout
	check(not bool(ga.play_sfx(Art.IMPACT_CUE)) and not bool(ga.play_sfx(&"shrapnel_scatter"))
		and int(ga.stats["pool_refused"]) == refused_before + 2, "decorative impact / shard cues on a full pool are refused, evicting nothing")
	await create_timer(0.02, true, false, true).timeout
	check(bool(ga.play_sfx(&"infection_warning")), "infection_warning is still admitted")
	await create_timer(0.02, true, false, true).timeout
	check(bool(ga.play_sfx(&"jackal_growl")), "a telegraph (jackal_growl) is still admitted")
	await create_timer(0.02, true, false, true).timeout
	check(bool(ga.play_sfx(&"shotgun_blast")) and int(ga.get_active_voice_count(&"shotgun")) <= 2,
		"the shotgun report takes its own group voice (never more than 2)")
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
	entries.append(_export_mix(sfx, folder, "sg_rapid",
		"Scattergunner at the fastest legal cadence (0.45 s) for 3 s: one blast per trigger, every second trigger a Double Blast follow-up 0.12 s later, the pump at 45 %; 8 pellet contacts (enemy_hit), a shard group landing at the range end, a shard strike, and two Heavy Impacts per odd trigger (two in the same frame)",
		_rapid_requests()))
	entries.append(_export_mix(sfx, folder, "sg_under_warnings",
		"Scattergunner fire every 0.6 s for 3 s under infection_warning, jackal_growl and boss_warning, with a lava slam onset (boss_slam) and a poison onset (puddle_hiss)",
		_warning_requests()))
	var path := folder.path_join("manifest.json")
	var handle := FileAccess.open(path, FileAccess.WRITE)
	check(handle != null, "manifest written")
	if handle != null:
		handle.store_string(JSON.stringify({"generator": "tests/audio/scattergunner_pixel_audio.gd", "sample_rate": SAMPLE_RATE,
			"format": "16-bit PCM mono WAV", "notes": [
				"one_shot = an isolated cue at its mix gain (volume_db).",
				"Mixes: routed cues (shrapnel_scatter per trigger, shrapnel_sting and heavy_impact_collision per 60 Hz frame) first pass an offline copy of the CharacterSkillAudio bundling, then an offline copy of GameAudio's per-group min_interval and max_voices (steal = cut the group's oldest voice, else drop).",
				"Not modelled offline: pitch jitter, the 16-voice global pool and its priorities, the SFX bus hard limiter; a mix above -1 dBFS is scaled and the gain recorded. The real router and pool are exercised in the arena / pool sections.",
				"Numeric checks are not a listening approval; nobody has listened to these files in this package."],
			"files": entries}, "  "))
		handle.close()
		print("MANIFEST ", path)


func _rapid_requests() -> Array:
	var result: Array = []
	var trigger := 0
	var at := 0.05
	while at < 3.0:
		result.append([at, &"shotgun_blast", trigger])
		for pellet in range(8):
			result.append([at + 0.09 + 0.004 * float(pellet), &"enemy_hit", trigger])
		if trigger % 2 == 1:
			result.append([at + 0.12, &"double_blast", trigger])
			result.append([at + 0.25, Art.IMPACT_CUE, trigger])
			result.append([at + 0.25, Art.IMPACT_CUE, trigger])
		result.append([at + 0.2025, &"shotgun_pump", trigger])
		result.append([at + 0.3, &"shrapnel_scatter", trigger])
		result.append([at + 0.31, &"shrapnel_scatter", trigger])
		result.append([at + 0.4, &"shrapnel_sting", trigger])
		trigger += 1
		at += 0.45
	return result


func _warning_requests() -> Array:
	var result: Array = []
	var trigger := 0
	var at := 0.05
	while at < 3.0:
		result.append([at, &"shotgun_blast", trigger])
		result.append([at + 0.27, &"shotgun_pump", trigger])
		trigger += 1
		at += 0.6
	result.append([0.8, &"infection_warning", -1])
	result.append([1.0, &"jackal_growl", -1])
	result.append([1.6, &"boss_warning", -1])
	result.append([2.2, &"boss_slam", -1])
	result.append([2.4, &"puddle_hiss", -1])
	return result


func _export_mix(sfx: Dictionary, folder: String, mix_name: String, description: String, requests: Array) -> Dictionary:
	requests.sort_custom(func(a: Array, b: Array) -> bool: return float(a[0]) < float(b[0]))
	var file_name := "mix_%s.wav" % mix_name
	var events: Array = []
	var last_start := {}
	var last_frame := {}
	var scatter_triggers := {}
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
		var frame_index := roundi(float(request[0]) / FRAME)
		var active: Array = []
		for voice: Array in voices.get(group, []):
			if int(voice[1]) > start:
				active.append(voice)
		if spec.is_empty():
			result = "unknown"
		elif id == &"shrapnel_scatter" and scatter_triggers.has(int(request[2])):
			result = "bundled_by_router"
		elif ROUTED.has(id) and id != &"shrapnel_scatter" and int(last_frame.get(id, -1)) == frame_index:
			result = "bundled_by_router"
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
		if result != "unknown":
			if id == &"shrapnel_scatter":
				scatter_triggers[int(request[2])] = true
			elif ROUTED.has(id):
				last_frame[id] = frame_index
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
	var triggers := 0
	for request: Array in requests:
		if StringName(request[1]) == &"shotgun_blast":
			triggers += 1
	if mix_name == "sg_rapid":
		check(int(counts.get(&"shotgun_blast", 0)) + int(counts.get(&"double_blast", 0)) >= triggers
			and int(counts.get(&"shotgun_pump", 0)) == triggers, "%s: every trigger keeps its report and its pump" % file_name)
		check(int(counts.get(&"shrapnel_scatter", 0)) <= triggers and int(counts.get(Art.IMPACT_CUE, 0)) <= (triggers + 1) >> 1,
			"%s: one shard group cue per trigger; same-frame impacts are one cue" % file_name)
	else:
		check(int(counts.get(&"shotgun_blast", 0)) == triggers, "%s: every trigger keeps its one report" % file_name)
		check(int(counts.get(&"infection_warning", 0)) == 1 and int(counts.get(&"jackal_growl", 0)) == 1
			and int(counts.get(&"boss_warning", 0)) == 1, "%s: every warning starts on top of the fire" % file_name)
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
