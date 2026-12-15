extends SceneTree

# ---------------------------------------------------------------------------
# REAPER PIXEL AUDIO (Reaper pixel-art pass): the retuned Desert Reaper synth cues, their
# real routing in a real arena, the real 16-voice pool and offline exports.
#
#   catalog  the nine Reaper cues keep EVERY playback field they had before
#            the re-layering (only layers changed); 2..6 layers, every noise layer
#            low-pass filtered, every t = 0 layer ramps >= 4 ms
#   pcm      deterministic render, exact frame count, finite, peak exactly
#            SFX_PEAK without 16-bit clipping, silent first / last sample,
#            ONSET envelope (first millisecond ramps in) and TAIL envelope
#            (the final 5 ms of sound fade, a silent pad), small DC, short
#            one-shot; character: Whirlwind longer than the swing, Sand Step
#            short and dry (<= 0.2 s), Blood Path darker (fewer zero crossings)
#            than Sand Step and quieter in its first 40 ms at mix gain, the
#            inherited rend quieter and shorter than the primary rend, the
#            consumed Harvest swing longer than the ordinary swing. Internal
#            noise is NOT judged by an adjacent-sample jump cap (noise legitimately jumps).
#   arena    a real Reaper arena with the real GameAudio counters: ONE report
#            per swing (Whirlwind / Harvest REPLACE it), ONE harvest_charge per
#            stored charge, ONE bleed_rend per swing, silent bleed ticks, ONE
#            sand_step per dash and ONE sand_step_ready at the real ready
#            transition, ONE blood_path_rush per activated dash, the pixel
#            renderer requests nothing, nothing after the run result
#   pool     the real GameAudio 16-voice pool saturated by enemy / decorative
#            voices: decorative Reaper cues are refused (pool_refused,
#            evicting nothing) while the scythe report, Sand Step and the
#            infection warning are admitted
#   export   one_shot_<id>.wav at mix gain and two short representative mixes
#            through an offline copy of the router bundling and the group
#            interval / voice rules:
#              mix_whirlwind_bleed_harvest  a Bleeding Edge Whirlwind (one
#                rend for the crowd), a transfer seep, a stored charge and the
#                consumed Harvest swing
#              mix_sandstep_bloodpath_warnings  Sand Step + Blood Path under
#                infection_warning and jackal_growl, then the ready blip
#            OFFLINE LIMITS: no pitch jitter, no 16-voice global pool or its
#            priorities, no SFX bus limiter (a mix above -1 dBFS is scaled and
#            the gain recorded). Numbers are not a listening approval; the
#            exported files still need a human listening review.
#
#   <godot_console.exe> --headless --path . --audio-driver Dummy --fixed-fps 60 \
#       --script res://tests/audio/reaper_pixel_audio.gd [-- --out=<absolute folder>]
# Prints "SECTION ...", "info:", "WROTE ..." and
# "REAPER PIXEL AUDIO files=N CHECKS=N FAILURES=M sections=K/K"; exits 1 on
# failure. All four persistence leases; settings/profile files compared by
# SHA-256; every SFX voice and the title music are stopped before quit.
# ---------------------------------------------------------------------------

const Paths := preload("res://tests/support/test_paths.gd")
const Art := preload("res://scripts/presentation/reaper_pixel_art.gd")
const BANK_PATH := "res://scripts/audio/sound_bank.gd"
const SYNTH_PATH := "res://scripts/audio/retro_synth.gd"
const ARENA_SCENE := "res://scenes/run/arena.tscn"
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const WALKER := "res://data/enemies/walker.tres"
const SUBFOLDER := "reaper_pixel_audio"
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
const SAMPLE_RATE := 22050
const SFX_PEAK := 0.8
const TAIL_PAD := 200
const FIRST_MS_PEAK := 0.25
const MAX_SECONDS := 0.6
const OUTPUT_CEILING := 0.891
const FRAME := 1.0 / 60.0
const REAPER := 1
const ONE_SHOTS: Array[StringName] = [&"scythe_swing", &"whirlwind", &"bleed_rend", &"bleed_rend_inherited", &"sand_step",
	&"sand_step_ready", &"blood_path_rush", &"harvest_charge", &"harvest_swing"]
# The playback fields these cues had BEFORE the pixel-art re-layering (only their layers changed).
const KEPT_FIELDS := {
	&"scythe_swing": {"volume_db": -9.0, "pitch_jitter": 0.06, "group": &"melee", "max_voices": 2, "min_interval": 0.0,
		"steal": true, "priority": 1, "gameplay": true},
	&"whirlwind": {"volume_db": -8.0, "pitch_jitter": 0.05, "group": &"melee", "max_voices": 2, "min_interval": 0.0,
		"steal": true, "priority": 1, "gameplay": true},
	&"bleed_rend": {"volume_db": -15.0, "pitch_jitter": 0.08, "group": &"bleed_apply", "max_voices": 2, "min_interval": 0.1,
		"steal": false, "steal_pool": false, "priority": 0, "gameplay": true},
	&"bleed_rend_inherited": {"volume_db": -21.0, "pitch_jitter": 0.08, "group": &"bleed_apply", "max_voices": 2,
		"min_interval": 0.1, "steal": false, "steal_pool": false, "priority": 0, "gameplay": true},
	&"sand_step": {"volume_db": -10.0, "pitch_jitter": 0.05, "group": &"dash", "max_voices": 1, "min_interval": 0.05,
		"steal": true, "priority": 1, "gameplay": true},
	&"sand_step_ready": {"volume_db": -19.0, "group": &"dash_ready", "max_voices": 1, "min_interval": 0.3, "steal": true,
		"priority": 1, "gameplay": true},
	&"blood_path_rush": {"volume_db": -12.0, "pitch_jitter": 0.04, "group": &"skill_blood_path", "max_voices": 1,
		"min_interval": 0.1, "steal": false, "steal_pool": false, "priority": 0, "gameplay": true},
	&"harvest_charge": {"volume_db": -17.0, "group": &"skill_harvest_charge", "max_voices": 1, "min_interval": 0.3,
		"steal": false, "steal_pool": false, "priority": 0, "gameplay": true},
	&"harvest_swing": {"volume_db": -8.0, "pitch_jitter": 0.04, "group": &"melee", "max_voices": 2, "min_interval": 0.0,
		"steal": true, "priority": 1, "gameplay": true},
}
const ROUTED: Array[StringName] = [&"bleed_rend", &"bleed_rend_inherited", &"blood_path_rush"]
# Pool fill (pitch 0.2 = five times longer, FILL_GAP apart): enemy + decorative
# voices first, then weapons, as in the Scattergunner pool section.
const FILL: Array[StringName] = [&"tank_roar", &"scorpion_burrow", &"tank_death", &"powder_blast", &"vulture_dive",
	&"walker_death", &"ricochet", &"runner_death", &"steady_ready", &"crit_hit", &"jackal_lunge", &"gun_shot", &"gun_shot",
	&"gun_shot", &"powder_mark_set", &"bleed_rend"]
const FILL_GAP := 0.04
# Checks per section (counted from the source; no padding):
#   catalog 9 x 2 + 1; pcm 9 x 8 + 6; arena 12; pool 5; export 9 + 2 x (1 + 2 + 1) + 1.
const SECTION_MINIMUMS := {"catalog": 19, "pcm": 78, "arena": 12, "pool": 5, "export": 18}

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
	print("REAPER PIXEL AUDIO files=%d CHECKS=%d FAILURES=%d sections=%d/%d" % [files, checks, failures, complete,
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
	check(not sfx.has(&"bleed_tick") or StringName((sfx[&"bleed_tick"] as Dictionary).get("group", &"")) == &"bleed",
		"the retired bleed_tick recipe is untouched (no gameplay path requests it)")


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


func _rms(pcm: PackedFloat32Array, from: int, to: int, gain: float) -> float:
	var energy := 0.0
	var count := 0
	for index in range(maxi(from, 0), mini(to, pcm.size())):
		energy += pcm[index] * pcm[index] * gain * gain
		count += 1
	return sqrt(energy / float(maxi(count, 1)))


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
		var first_ms := 0.0
		for index in range(mini(22, pcm.size())):
			first_ms = maxf(first_ms, absf(pcm[index]))
		check(first_ms <= FIRST_MS_PEAK, "%s: ONSET envelope, the first millisecond ramps in (peak %.4f)" % [id, first_ms])
		var tail_peak := 0.0
		for index in range(maxi(0, pcm.size() - TAIL_PAD), pcm.size()):
			tail_peak = maxf(tail_peak, absf(pcm[index]))
		var sound_end := pcm.size() - 220
		var fade := _rms(pcm, sound_end - 110, sound_end, 1.0)
		check(tail_peak <= 0.000001 and fade <= 0.15 * SFX_PEAK,
			"%s: TAIL envelope, the last 5 ms of sound fade (rms %.4f) into a silent pad" % [id, fade])
		check(absf(total / float(maxi(pcm.size(), 1))) <= 0.1, "%s: no large DC offset" % id)
		var seconds := float(pcm.size()) / SAMPLE_RATE
		check(seconds <= MAX_SECONDS, "%s: a short one-shot (%.3f s)" % [id, seconds])
		print("info: pcm %s frames=%d seconds=%.3f zcr=%.0f/s first_ms=%.4f fade_rms=%.4f" % [id, pcm.size(), seconds,
			_zero_crossings(pcm), first_ms, fade])
	var seconds_of := func(id: StringName) -> float: return float((rendered[id] as PackedFloat32Array).size()) / SAMPLE_RATE
	check(float(seconds_of.call(&"whirlwind")) > float(seconds_of.call(&"scythe_swing")) + 0.1,
		"Whirlwind is the broader cue: clearly longer than the swing (%.3f vs %.3f s)" % [float(seconds_of.call(&"whirlwind")),
		float(seconds_of.call(&"scythe_swing"))])
	check(float(seconds_of.call(&"sand_step")) <= 0.2, "Sand Step is short and dry (%.3f s <= 0.2 s)" % float(seconds_of.call(&"sand_step")))
	var dash_zcr := _zero_crossings(rendered[&"sand_step"])
	var pull_zcr := _zero_crossings(rendered[&"blood_path_rush"])
	check(pull_zcr < dash_zcr, "Blood Path is a darker low pull than the Sand Step whoosh (%.0f vs %.0f crossings/s)"
		% [pull_zcr, dash_zcr])
	var window := roundi(0.04 * SAMPLE_RATE)
	var dash_onset := _rms(rendered[&"sand_step"], 0, window, db_to_linear(-10.0))
	var pull_onset := _rms(rendered[&"blood_path_rush"], 0, window, db_to_linear(-12.0))
	check(pull_onset < dash_onset, "at mix gain the Blood Path's first 40 ms stay under the Sand Step onset (%.4f < %.4f)"
		% [pull_onset, dash_onset])
	check(float(seconds_of.call(&"bleed_rend_inherited")) < float(seconds_of.call(&"bleed_rend"))
		and float((sfx[&"bleed_rend_inherited"] as Dictionary)["volume_db"]) <= float((sfx[&"bleed_rend"] as Dictionary)["volume_db"]) - 4.0,
		"the inherited transfer seep is shorter and >= 4 dB quieter than the primary rend")
	check(float(seconds_of.call(&"harvest_swing")) > float(seconds_of.call(&"scythe_swing")),
		"the consumed Harvest swing is the heavier, longer report")


# ------------------------------------------------------------------ arena --

func _arena() -> Node:
	paused = false
	gp.end_debug_lease()
	gp.begin_debug_lease()
	session.selected_character = REAPER
	session.selected_mode = 0
	session.selected_map_id = &"desert_dunes"
	session.set_ultimate(0, &"")
	var arena: Node = (load(ARENA_SCENE) as PackedScene).instantiate()
	arena.set("travel_fade_seconds", 0.0)
	for property in ["upgrade_seed", "loot_seed", "spawn_seed", "boss_seed", "oasis_seed", "area_seed", "mutation_seed"]:
		arena.set(property, 8181)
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


func _swing(arena: Node, direction: Vector3) -> void:
	arena.player.shot_cooldown = 0.0
	arena.player._perform_attack(direction)


func _test_arena() -> void:
	begin("arena")
	var arena: Node = await _arena()
	var hero: Node3D = arena.player
	# Whirlwind (needs Wide Sweep 1) cannot share this build with Harvest and
	# Blood Path under the five-skill cap: it has its own legal arena below.
	var granted := true
	for id: StringName in [&"sharpened_edge", &"bleeding_edge", &"harvest_swing", &"blood_path"]:
		granted = bool(hero.call("apply_upgrade", id)) and granted
	check(granted, "the Bleed / Harvest / Blood Path build is accepted (%s)" % str(hero.upgrades.get_selected_skills()))
	var trio: Array[Node3D] = []
	for offset in [Vector3(2.0, 0.0, 0.3), Vector3(2.2, 0.0, -0.6), Vector3(2.4, 0.0, 1.0)]:
		trio.append(_spawn(arena, offset, 80.0))
	await physics(2)
	hero.set("swing_counter", 0)
	quiet_audio()
	_swing(arena, Vector3.RIGHT)
	check(played(&"scythe_swing") == 1 and played(&"whirlwind") == 0 and played(&"bleed_rend") == 1
		and played(&"harvest_charge") == 1, "a 3-target bleeding swing: ONE scythe_swing, ONE bleed_rend, ONE harvest_charge")
	await physics(steps(1.2))
	check(played(&"bleed_tick") == 0 and played(&"bleed_rend") == 1, "bleed ticks over 1.2 s stay silent (no tick, no repeated rend)")
	quiet_audio()
	_swing(arena, Vector3.RIGHT)
	check(played(&"harvest_swing") == 1 and played(&"scythe_swing") == 0 and played(&"harvest_charge") == 0,
		"the consumed charge: harvest_swing REPLACES the ordinary report, no second charge cue")
	# Sand Step through a bleeding walker: one dash cue, one Blood Path pull.
	await physics(steps(0.7))
	arena.combat.clear_transient_actors(null)
	_spawn(arena, Vector3(2.0, 0.0, 0.0), 80.0)
	await physics(2)
	_swing(arena, Vector3.RIGHT)
	await physics(steps(0.7))
	hero.set("dash_cooldown_remaining", 0.0)
	quiet_audio()
	var dash_steps := [0]
	var count_step := func(_dash_id: int, _from: Vector3, _to: Vector3) -> void: dash_steps[0] = int(dash_steps[0]) + 1
	hero.connect(&"dash_step", count_step)
	hero.call("request_dash", Vector3.RIGHT)
	await physics(steps(0.4))
	hero.disconnect(&"dash_step", count_step)
	check(played(&"sand_step") == 1 and int(dash_steps[0]) >= 3, "ONE sand_step for %d dash steps" % int(dash_steps[0]))
	check(played(&"blood_path_rush") == 1 and int((arena.combat.blood_trail as RefCounted).get("activations")) == 1,
		"ONE blood_path_rush for the one activated dash (never per segment or hit)")
	# The ready blip: exactly at the real cooldown transition, never repeated.
	hero.set("dash_cooldown_remaining", 0.1)
	quiet_audio()
	await physics(steps(0.3))
	var ready_once := played(&"sand_step_ready")
	await physics(steps(0.6))
	check(ready_once == 1 and played(&"sand_step_ready") == 1, "ONE sand_step_ready at the real ready transition, none while ready")
	# The pixel renderer never requests audio.
	quiet_audio()
	var fx: Node = arena.combat.reaper_fx
	for index in range(20):
		fx.call("spawn_bleed", hero.global_position)
		fx.call("spawn_transfer", hero.global_position, hero.global_position + Vector3.RIGHT)
		fx.call("spawn_swing", hero.global_position, Vector3.RIGHT, 3.0, 120.0, false, true, 0)
	fx.call("advance", 0.5)
	check(int(ga.stats["played"]) == 0, "pixel accents, sectors and their clock never request audio")
	# Pause: a bleeding target and a fresh swing, then nothing is requested
	# while paused and nothing stale arrives on resume.
	await physics(steps(0.7))
	_swing(arena, Vector3.RIGHT)
	quiet_audio()
	arena.toggle_pause()
	await frames(20)
	var paused_cues := 0
	for id: StringName in ONE_SHOTS:
		paused_cues += played(id)
	check(paused_cues == 0, "a paused run requests no Reaper cue (bleed ticks, dash readiness and accents frozen)")
	arena.toggle_pause()
	await physics(steps(0.5))
	var after_pause := int(ga.stats["played"])
	print("info: arena sounds after resume %s" % str(ga.sfx_counts))
	check(played(&"bleed_rend") == 0 and played(&"harvest_charge") == 0, "resume delivers no stale rend / charge cue")
	# Result: nothing requested afterwards.
	arena.finish_run(false, &"hit")
	await frames(6)
	quiet_audio()
	await create_timer(0.6, true, false, true).timeout
	check(played(&"scythe_swing") + played(&"bleed_rend") + played(&"bleed_rend_inherited") + played(&"blood_path_rush")
		+ played(&"sand_step") + played(&"harvest_charge") == 0, "after the run result no Reaper cue is requested (%d before)" % after_pause)
	check(int(ga.get_active_voice_count(&"melee")) == 0 and int(ga.get_active_voice_count(&"skill_blood_path")) == 0,
		"no Reaper voice survives the result")
	await _whirlwind_report()


func _whirlwind_report() -> void:
	# A LEGAL five-skill Whirlwind build in prerequisite order (Sharpened Edge
	# -> Bleeding Edge, Wide Sweep -> Whirlwind, plus Harvest so a consumed
	# charge could compete for the report). Every grant is asserted.
	var arena: Node = await _arena()
	var hero: Node3D = arena.player
	var granted := true
	for id: StringName in [&"sharpened_edge", &"bleeding_edge", &"wide_sweep", &"whirlwind", &"harvest_swing"]:
		granted = bool(hero.call("apply_upgrade", id)) and granted
	var build: UpgradeState = hero.upgrades
	check(granted and build.get_rank(&"whirlwind") == 1 and build.get_selected_count() == UpgradeState.MAX_SELECTED_SKILLS,
		"the legal five-skill Whirlwind build is accepted (%s)" % str(build.get_selected_skills()))
	var stats: WeaponStats = hero.get_stats()
	for offset in [Vector3(2.0, 0.0, 0.3), Vector3(-2.2, 0.0, -0.6), Vector3(0.4, 0.0, 2.4)]:
		_spawn(arena, offset, 80.0)
	await physics(2)
	var payloads: Array = []
	var grab := func(_origin: Vector3, _direction: Vector3, payload: AttackPayload, _critical: bool) -> void: payloads.append(payload)
	hero.connect(&"melee_requested", grab)
	hero.set("swing_counter", stats.whirlwind_every - 1)
	quiet_audio()
	_swing(arena, Vector3.LEFT)
	hero.disconnect(&"melee_requested", grab)
	check(payloads.size() == 1 and (payloads[0] as AttackPayload).is_whirlwind,
		"the real swing resolved as a Whirlwind payload (%d payload)" % payloads.size())
	check(played(&"whirlwind") == 1 and played(&"scythe_swing") == 0 and played(&"harvest_swing") == 0,
		"a Whirlwind: ONE whirlwind report (never per enemy)")
	arena.finish_run(false, &"hit")
	await frames(6)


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
	check(full == 16, "the 16-voice pool is saturated (%d)" % full)
	var refused_before := int(ga.stats["pool_refused"])
	await create_timer(0.1, true, false, true).timeout
	check(not bool(ga.play_sfx(&"blood_path_rush")) and not bool(ga.play_sfx(&"harvest_charge"))
		and int(ga.stats["pool_refused"]) == refused_before + 2 and int(ga.get_active_voice_count()) == 16,
		"decorative Reaper cues on a full pool are refused, evicting nothing")
	await create_timer(0.02, true, false, true).timeout
	check(bool(ga.play_sfx(&"scythe_swing")) and int(ga.get_active_voice_count(&"melee")) <= 2,
		"the scythe report is admitted (its own melee group, <= 2 voices)")
	await create_timer(0.02, true, false, true).timeout
	check(bool(ga.play_sfx(&"sand_step")), "the Sand Step cue is admitted")
	await create_timer(0.02, true, false, true).timeout
	check(bool(ga.play_sfx(&"infection_warning")), "the infection warning is still admitted")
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
	# A Bleeding Edge Whirlwind into a crowd: ONE whirlwind and ONE rend for the
	# crowd (the router bundles the same-frame applications), a transfer seep
	# 0.5 s later, a stored charge, then the consumed Harvest swing.
	var mix_a: Array = [[0.05, &"whirlwind"], [0.05, &"bleed_rend"], [0.05, &"bleed_rend"], [0.05, &"bleed_rend"],
		[0.55, &"bleed_rend_inherited"], [0.75, &"scythe_swing"], [0.75, &"bleed_rend"], [0.75, &"harvest_charge"],
		[1.4, &"harvest_swing"], [1.4, &"bleed_rend"]]
	entries.append(_export_mix(sfx, folder, "whirlwind_bleed_harvest",
		"a Bleeding Edge Whirlwind (one report + one rend for the crowd), a transfer seep, a 3-target swing storing a charge, the consumed Harvest swing",
		mix_a, {&"whirlwind": 1, &"harvest_swing": 1, &"bleed_rend_inherited": 1}))
	# Sand Step with Blood Path activating 2 frames later, under warnings, then
	# a second dash 3.2 s later is out of scope: the ready blip at the cooldown.
	var mix_b: Array = [[0.05, &"sand_step"], [0.083, &"blood_path_rush"], [0.25, &"infection_warning"],
		[0.3, &"jackal_growl"], [1.0, &"sand_step_ready"], [1.2, &"sand_step"], [1.2, &"blood_path_rush"]]
	entries.append(_export_mix(sfx, folder, "sandstep_bloodpath_warnings",
		"Sand Step, Blood Path activating two frames later, infection_warning and jackal_growl on top, the ready blip, then a second dash whose Blood Path activates in the same frame",
		mix_b, {&"sand_step": 2, &"blood_path_rush": 2, &"infection_warning": 1, &"jackal_growl": 1}))
	var path := folder.path_join("manifest.json")
	var handle := FileAccess.open(path, FileAccess.WRITE)
	check(handle != null, "manifest written")
	if handle != null:
		handle.store_string(JSON.stringify({"generator": "tests/audio/reaper_pixel_audio.gd", "sample_rate": SAMPLE_RATE,
			"format": "16-bit PCM mono WAV", "notes": [
				"one_shot = an isolated cue at its mix gain (volume_db).",
				"Mixes: routed cues (bleed_rend, bleed_rend_inherited, blood_path_rush) first pass an offline copy of the CharacterSkillAudio per-frame bundling, then an offline copy of GameAudio's per-group min_interval and max_voices (steal = cut the group's oldest voice, else drop).",
				"Not modelled offline: pitch jitter, the 16-voice global pool and its priorities, the SFX bus hard limiter; a mix above -1 dBFS is scaled and the gain recorded. The real router and pool are exercised in the arena / pool sections.",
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
	var last_frame := {}
	var voices := {}
	var scheduled: Array = []
	var counts := {}
	var length := 0
	for request: Array in requests:
		var id := StringName(request[1])
		var spec: Dictionary = sfx.get(id, {})
		var group := StringName(spec.get("group", id))
		var start := roundi(float(request[0]) * SAMPLE_RATE)
		var frame_index := roundi(float(request[0]) / FRAME)
		var result := "started"
		var active: Array = []
		for voice: Array in voices.get(group, []):
			if int(voice[1]) > start:
				active.append(voice)
		if spec.is_empty():
			result = "unknown"
		elif ROUTED.has(id) and int(last_frame.get(id, -1)) == frame_index:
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
		if result != "unknown" and ROUTED.has(id):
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
	check(all_started, "%s: the expected cue starts %s (got %s)" % [file_name, str(want), str(counts)])
	var rends := int(counts.get(&"bleed_rend", 0))
	check(rends <= 3 and int(counts.get(&"bleed_tick", 0)) == 0,
		"%s: same-frame applications are ONE rend, no tick cue (%d rends)" % [file_name, rends])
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
