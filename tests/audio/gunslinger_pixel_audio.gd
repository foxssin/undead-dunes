extends SceneTree

# ---------------------------------------------------------------------------
# GUNSLINGER PIXEL audio (Paket C1): numeric checks of the Gunslinger report
# cues, their routing per REAL trigger and audition WAVs for the coordinator /
# user. A numeric pass is NOT a listening approval; nobody has listened here.
#
#   routing   gun_shot / gun_shot_hot / steady_shot share the gun group, its
#             3 voices, stealing and level band (hot REPLACES, never layers);
#             crit_hit / ricochet keep their throttled groups; the Powder /
#             Steady decorative cues stay priority 0, steal_pool false
#   pcm       finite, normalized, deterministic, silent edges; gun_shot is a
#             dry snap (short, fast decay); gun_shot_hot carries a late hot
#             hiss and is its own recipe (not a pitch copy); powder_blast has
#             a dry attack, a mid-bass body, short debris and ends early;
#             ricochet glides down; mix headroom per one-shot
#   arena     REAL Player triggers: a 7-pellet Split Shot = ONE gun_shot; a
#             hot salvo = ONE gun_shot_hot and no gun_shot; steady + hot = ONE
#             steady_shot; seven critical pellets on a tank start at most ONE
#             crit_hit voice; pixel accents add no voice
#   pool      the REAL GameAudio: crit / ricochet / powder throttles, the
#             router merges a same-frame blast chain, a 16-voice pool full of
#             gun, enemy and decorative voices refuses a further decorative
#             cue (pool_refused) but still admits infection_warning,
#             jackal_growl and the hot report
#   export    one_shot_<id>.wav at mix gain, two mixes through an offline copy
#             of the router's per-frame bundling and GameAudio's per-group
#             throttle / voice limits:
#               mix_gunslinger_fire         split + hot fire, hits, crits,
#                                           a ricochet, at a high cadence
#               mix_powder_chain_warning    a same-frame blast chain under
#                                           pistol fire with two warnings
#             OFFLINE LIMITS: no pitch jitter, no 16-voice pool, no bus
#             limiter (a sum above -1 dBFS is scaled; the gain is recorded).
#
#   <godot_console.exe> --headless --path . --audio-driver Dummy \
#       --script res://tests/audio/gunslinger_pixel_audio.gd [-- --out=<absolute folder>]
# Writes into tests/output/gunslinger_pixel_audio/ (git-ignored, gets a
# .gdignore) unless --out is given. Prints "WROTE ...", "info: ..." and
# "GUNSLINGER PIXEL AUDIO files=N CHECKS=K FAILURES=M"; exits 1 on any failure.
# All four persistence leases; settings/profile files compared by SHA-256.
# ---------------------------------------------------------------------------

const Paths := preload("res://tests/support/test_paths.gd")
const Art := preload("res://scripts/presentation/gunslinger_pixel_art.gd")
const SkillAudio := preload("res://scripts/audio/character_skill_audio.gd")
const BANK_PATH := "res://scripts/audio/sound_bank.gd"
const SYNTH_PATH := "res://scripts/audio/retro_synth.gd"
const ARENA_SCENE := "res://scenes/run/arena.tscn"
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const TANK := "res://data/enemies/tank.tres"
const SUBFOLDER := "gunslinger_pixel_audio"
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
const SAMPLE_RATE := 22050
const WINDOW := 110
const OUTPUT_CEILING := 0.891
const FRAME := 1.0 / 60.0
const ONE_SHOTS: Array[StringName] = [&"gun_shot", &"gun_shot_hot", &"steady_shot", &"steady_ready", &"crit_hit", &"ricochet",
	&"powder_mark_set", &"powder_blast"]
const DECORATIVE: Array[StringName] = [&"powder_mark_set", &"powder_blast", &"steady_ready"]
const ROUTED: Array[StringName] = [&"powder_mark_set", &"powder_blast"]
# Pool fill (pitch 0.2 = five times longer, FILL_GAP apart): long voices
# first, the short gun / decorative ones last, so all 16 still ring when the
# admissions are tried; at most one cue per throttled group interval.
const FILL: Array[StringName] = [&"tank_roar", &"scorpion_burrow", &"tank_death", &"powder_blast", &"vulture_dive",
	&"walker_death", &"ricochet", &"runner_death", &"steady_ready", &"crit_hit", &"jackal_lunge", &"gun_shot", &"gun_shot",
	&"gun_shot", &"powder_mark_set", &"shrapnel_sting"]
const FILL_GAP := 0.04

var checks := 0
var failures := 0
var files := 0
var section := ""
var bank: GDScript
var synth: GDScript
var ga: Node
var gp: Node
var session: Node


func check(value: bool, label: String) -> void:
	checks += 1
	if not value:
		failures += 1
		print("FAIL: [", section, "] ", label)


func frames(count: int) -> void:
	for index in range(count):
		await process_frame


func physics(count: int) -> void:
	for index in range(count):
		await physics_frame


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
	_test_routing(sfx)
	_test_pcm(sfx)
	await _test_arena()
	await _test_pool()
	_export(sfx)
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(6)
	session.selected_character = saved_character
	ga.stop_all_sfx()
	ga.reset_stats()
	gp.end_debug_lease()
	ga.debug_persistence_leases = maxi(0, int(ga.debug_persistence_leases) - 1)
	gl.end_debug_lease()
	gi.end_debug_lease()
	await create_timer(0.25, true, false, true).timeout
	section = "teardown"
	check(_file_stamps() == stamps, "the real input/locale/audio/progress files are byte-identical (SHA-256)")
	print("GUNSLINGER PIXEL AUDIO files=%d CHECKS=%d FAILURES=%d" % [files, checks, failures])
	quit(0 if failures == 0 and files == ONE_SHOTS.size() + 2 else 1)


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


# ---------------------------------------------------------------- routing --

func _test_routing(sfx: Dictionary) -> void:
	section = "routing"
	var gun: Dictionary = sfx.get(&"gun_shot", {})
	for id: StringName in [&"gun_shot_hot", &"steady_shot"]:
		var spec: Dictionary = sfx.get(id, {})
		check(StringName(spec.get("group", &"")) == &"gun" and int(spec.get("max_voices", 0)) == int(gun.get("max_voices", -1))
			and bool(spec.get("steal", false)) and int(spec.get("priority", -1)) == 1 and bool(spec.get("steal_pool", true))
			and is_equal_approx(float(spec.get("min_interval", -1.0)), float(gun.get("min_interval", -2.0))),
			"%s shares the gun group, voices, stealing and priority of gun_shot" % id)
	var hot_level := float((sfx[&"gun_shot_hot"] as Dictionary).get("volume_db", 0.0)) - float(gun.get("volume_db", 0.0))
	check(absf(hot_level) <= 1.0, "the hot report sits at the ordinary report's level (%.1f dB): a replacement, not a louder double" % hot_level)
	check(StringName(gun.get("group", &"")) == &"gun" and int(gun.get("max_voices", 0)) == 3 and bool(gun.get("steal", false)),
		"gun_shot keeps its group, 3 voices and stealing")
	check(Art.HOT_REPORT == &"gun_shot_hot" and bool(bank.has_sfx(Art.HOT_REPORT)), "Player's hot report ID exists in the bank")
	var crit: Dictionary = sfx.get(&"crit_hit", {})
	var ricochet: Dictionary = sfx.get(&"ricochet", {})
	check(StringName(crit.get("group", &"")) == &"crit" and int(crit.get("max_voices", 0)) == 1
		and is_equal_approx(float(crit.get("min_interval", 0.0)), 0.06), "crit_hit keeps its one-voice 60 ms throttle")
	check(StringName(ricochet.get("group", &"")) == &"ricochet" and int(ricochet.get("max_voices", 0)) == 2
		and is_equal_approx(float(ricochet.get("min_interval", 0.0)), 0.05) and not bool(ricochet.get("steal", true)),
		"ricochet keeps its two-voice, non-stealing 50 ms group")
	for id: StringName in DECORATIVE:
		var spec: Dictionary = sfx.get(id, {})
		check(int(spec.get("priority", -1)) == 0 and not bool(spec.get("steal_pool", true)) and not bool(spec.get("steal", true))
			and int(spec.get("max_voices", 9)) <= 2 and float(spec.get("volume_db", 0.0)) <= -11.0,
			"%s stays decorative (priority 0, never steals the pool)" % id)
	check(SkillAudio.POWDER_BLAST == &"powder_blast" and SkillAudio.ROUTED_CUES.has(&"powder_blast"),
		"powder_blast stays a router cue (bundled per frame)")


# -------------------------------------------------------------------- pcm --

func _test_pcm(sfx: Dictionary) -> void:
	section = "pcm"
	var renders := {}
	for id: StringName in ONE_SHOTS:
		var samples: PackedFloat32Array = bank.render_sfx(id)
		renders[id] = samples
		var measured := _measure(samples)
		var gain := db_to_linear(float((sfx[id] as Dictionary).get("volume_db", 0.0)))
		print("info: pcm %s seconds=%.3f peak=%.4f rms=%.4f mix_peak_dbfs=%.1f" % [String(id), float(samples.size()) / SAMPLE_RATE,
			float(measured["peak"]), float(measured["rms"]), linear_to_db(float(measured["peak"]) * gain)])
		# The bank normalizes to 0.8 before its 2 ms edge fade, so a 1 ms-attack
		# report may peak slightly lower; never higher.
		check(bool(measured["finite"]) and float(measured["peak"]) > 0.5 and float(measured["peak"]) <= 0.8001,
			"%s: finite, normalized to the bank peak (%.4f)" % [id, float(measured["peak"])])
		check(absf(samples[0]) < 0.000001 and absf(samples[samples.size() - 1]) < 0.000001 and bank.render_sfx(id) == samples,
			"%s: silent edges, deterministic" % id)
		check(float(measured["peak"]) * gain <= db_to_linear(-8.0) + 0.0001, "%s: one-shot mix peak at or below -8 dBFS" % id)
	var shot: PackedFloat32Array = renders[&"gun_shot"]
	var hot: PackedFloat32Array = renders[&"gun_shot_hot"]
	var blast: PackedFloat32Array = renders[&"powder_blast"]
	var shot_env := _envelope(shot)
	check(float(shot.size()) / SAMPLE_RATE <= 0.12, "gun_shot is short (%.3f s)" % (float(shot.size()) / SAMPLE_RATE))
	check(_window(shot_env, 0.06, 0.09) < _window(shot_env, 0.0, 0.03) * 0.25, "gun_shot is dry: the body is gone after 60 ms")
	var shot_hiss := _high_energy(shot, 0.06, 0.2)
	var hot_hiss := _high_energy(hot, 0.06, 0.2)
	print("info: pcm high-band energy 60-200 ms gun_shot=%.5f gun_shot_hot=%.5f" % [shot_hiss, hot_hiss])
	check(hot_hiss > shot_hiss * 4.0 and float(hot.size()) / SAMPLE_RATE <= 0.3, "the hot report carries a short hot hiss tail")
	check(absf(float(hot.size()) / float(shot.size()) - 1.0 / 0.78) > 0.1, "the hot report is its own recipe, not the 0.78 pitch copy")
	var blast_env := _envelope(blast)
	var blast_seconds := float(blast.size()) / SAMPLE_RATE
	check(_window(blast_env, 0.0, 0.02) > 0.15, "powder_blast starts on a dry attack")
	var mid := _band_share(blast, 80.0, 320.0)
	var sub := _band_share(blast, 0.0, 60.0)
	print("info: pcm powder_blast mid-bass share=%.3f sub share=%.3f" % [mid, sub])
	check(mid > 0.1 and mid > sub, "powder_blast has a mid-bass body, not a sub rumble")
	check(_window(blast_env, 0.14, 0.24) > 0.01 and _window(blast_env, 0.14, 0.24) < _window(blast_env, 0.0, 0.05) * 0.5
		and blast_seconds <= 0.35, "a short quieter debris tail; the blast ends by %.2f s" % blast_seconds)
	var ricochet: PackedFloat32Array = renders[&"ricochet"]
	var half := ricochet.size() >> 1
	check(_crossings(ricochet, 0, half) > _crossings(ricochet, half, ricochet.size()), "ricochet glides down (metallic pitch glide)")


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


func near(a: float, b: float, tolerance: float) -> bool:
	return absf(a - b) <= tolerance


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
		var value := a - (b if low_hz > 0.0 else 0.0)
		band += value * value
		energy += sample * sample
	return band / maxf(energy, 0.000001)


func _crossings(samples: PackedFloat32Array, from_index: int, to_index: int) -> int:
	var count := 0
	for index in range(maxi(from_index, 1), to_index):
		if (samples[index - 1] < 0.0) != (samples[index] < 0.0):
			count += 1
	return count


# ------------------------------------------------------------------ arena --

func _test_arena() -> void:
	section = "arena"
	paused = false
	session.selected_character = 0
	session.selected_mode = 0
	session.selected_map_id = &"desert_dunes"
	session.set_ultimate(0, &"")
	var arena: Node = (load(ARENA_SCENE) as PackedScene).instantiate()
	for property in ["upgrade_seed", "loot_seed", "spawn_seed", "boss_seed", "oasis_seed", "area_seed", "mutation_seed"]:
		arena.set(property, 3131)
	change_scene_to_node(arena)
	await frames(5)
	arena.director.spawning_enabled = false
	arena.run_state.immunity_remaining = 1.0e6
	arena.combat.clear_transient_actors(null)
	await physics(2)
	var player: Node3D = arena.player
	for id: StringName in [&"split_shot", &"split_shot", &"split_shot", &"long_barrel", &"steady_hand"]:
		player.call("apply_upgrade", id)
	var tank: Node3D = arena.director.spawn_definition(load(TANK), {"health_multiplier": 200.0, "xp_reward": 0},
		player.global_position + Vector3(4.0, 0.0, 0.0))
	tank.set("movement_speed", 0.0)
	await physics(2)
	var every := int(player.call("get_stats").get("hot_barrel_every"))
	# Ordinary split trigger (Steady Hand not ready yet).
	quiet_audio()
	player.set("shot_cooldown", 0.0)
	player.call("_perform_attack", Vector3.RIGHT)
	check(int(arena.bullets.get_child_count()) == 7 and played(&"gun_shot") == 1 and played(&"gun_shot_hot") == 0,
		"a 7-pellet Split Shot trigger starts ONE gun_shot")
	# Hot split trigger.
	player.set("hot_barrel_counter", every - 1)
	quiet_audio()
	player.set("shot_cooldown", 0.0)
	player.call("_perform_attack", Vector3.RIGHT)
	check(played(&"gun_shot_hot") == 1 and played(&"gun_shot") == 0 and played(&"steady_shot") == 0,
		"a hot salvo starts ONE gun_shot_hot instead of gun_shot")
	# Steady + hot.
	await physics(int(ceilf(1.15 / FRAME)))
	player.set("hot_barrel_counter", every - 1)
	quiet_audio()
	player.set("shot_cooldown", 0.0)
	player.call("_perform_attack", Vector3.RIGHT)
	check(played(&"steady_shot") == 1 and played(&"gun_shot_hot") + played(&"gun_shot") == 0,
		"steady + hot: ONE steady_shot, no second report")
	# Seven critical pellets on one tank: one crit voice at most; accents silent.
	arena.combat.clear_transient_actors(tank)
	await physics(2)
	captured_payload = null
	player.shot_requested.connect(_keep_payload)
	player.set("shot_cooldown", 0.0)
	player.call("_perform_attack", Vector3.RIGHT)
	player.shot_requested.disconnect(_keep_payload)
	arena.combat.clear_transient_actors(tank)
	await physics(2)
	quiet_audio()
	var hits_before := int(arena.combat.pixel_fx.spawned.get(Art.Kind.HIT, 0))
	for index in range(7):
		arena.combat.spawn_bullet(player.global_position + Vector3.UP * 0.9, Vector3.RIGHT.rotated(Vector3.UP, 0.01 * float(index - 3)),
			captured_payload, true)
	await physics(int(ceilf(0.3 / FRAME)))
	var accents := int(arena.combat.pixel_fx.spawned.get(Art.Kind.HIT, 0)) - hits_before
	print("info: arena crit fan accents=%d crit_hit=%d enemy hit voices=%d" % [accents, played(&"crit_hit"),
		played(&"enemy_hit")])
	check(accents == 7 and played(&"crit_hit") == 1, "seven critical contacts: seven silent accents, ONE crit_hit voice")
	quiet_audio()
	var fx: Node = arena.combat.pixel_fx
	for index in range(20):
		fx.call("spawn_hit", tank.global_position, Vector3.RIGHT, true, false)
		fx.call("spawn_spark", tank.global_position, Vector3.LEFT)
	fx.call("advance", 0.5)
	check(int(ga.stats["played"]) == 0, "pixel accents and their clock never request audio")


var captured_payload: AttackPayload = null


func _keep_payload(_origin: Vector3, _direction: Vector3, payload: AttackPayload, _critical: bool) -> void:
	captured_payload = payload


# ------------------------------------------------------------------- pool --

func _test_pool() -> void:
	section = "pool"
	quiet_audio()
	var crit_started := 0
	for index in range(8):
		if bool(ga.play_sfx(&"crit_hit")):
			crit_started += 1
	check(crit_started == 1, "eight same-instant crit requests start ONE voice (%d)" % crit_started)
	var rico_started := 0
	for index in range(5):
		if bool(ga.play_sfx(&"ricochet")):
			rico_started += 1
	check(rico_started == 1, "same-instant ricochets collapse to one start (%d)" % rico_started)
	# Router: a blast chain resolving in one physics frame is one request.
	var router: RefCounted = SkillAudio.new()
	var requests: Array = []
	router.set("sink", func(id: StringName, _pitch: float) -> bool:
		requests.append(id)
		return true)
	for index in range(4):
		router.call("report", SkillAudio.POWDER_BLAST, 100, null)
	router.call("report", SkillAudio.POWDER_BLAST, 101, null)
	check(requests.size() == 2, "a four-blast chain in one frame is ONE request (next frame: one more)")
	quiet_audio()
	check(bool(ga.play_sfx(&"powder_blast")) and not bool(ga.play_sfx(&"powder_blast")), "the blast group refuses a second start inside 70 ms")
	# Saturation: gun + enemy + decorative voices fill all 16.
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
	check(not bool(ga.play_sfx(&"shrapnel_scatter")) and int(ga.stats["pool_refused"]) == refused_before + 1,
		"a decorative cue on a full pool is refused, evicting nothing")
	await create_timer(0.02, true, false, true).timeout
	check(bool(ga.play_sfx(&"infection_warning")), "infection_warning is still admitted")
	await create_timer(0.02, true, false, true).timeout
	check(bool(ga.play_sfx(&"jackal_growl")), "a telegraph (jackal_growl) is still admitted")
	await create_timer(0.02, true, false, true).timeout
	check(bool(ga.play_sfx(&"gun_shot_hot")) and int(ga.get_active_voice_count(&"gun")) <= 3,
		"the hot report takes its own gun group voice (never more than 3)")
	quiet_audio()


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
	entries.append(_export_mix(sfx, folder, "gunslinger_fire",
		"Split Shot at 5 triggers/s for 2.4 s, every 4th trigger hot; per trigger seven pellet contacts (enemy_hit), two crits, one ricochet",
		_fire_requests()))
	entries.append(_export_mix(sfx, folder, "powder_chain_warning",
		"Pistol fire every 0.25 s; three marks; a four-blast chain resolved in ONE frame, a fifth blast one frame later; infection_warning and jackal_growl right on the chain; Steady Hand ready and its shot",
		_chain_requests()))
	var path := folder.path_join("manifest.json")
	var handle := FileAccess.open(path, FileAccess.WRITE)
	check(handle != null, "manifest written")
	if handle != null:
		handle.store_string(JSON.stringify({"generator": "tests/audio/gunslinger_pixel_audio.gd", "sample_rate": SAMPLE_RATE,
			"format": "16-bit PCM mono WAV", "notes": [
				"one_shot = an isolated cue at its mix gain (volume_db).",
				"Mixes: routed cues (powder_mark_set, powder_blast) first pass the CharacterSkillAudio per-frame bundling (60 Hz frames), then an offline copy of GameAudio's per-group min_interval and max_voices (steal = cut the group's oldest voice, else drop).",
				"Not modelled: pitch jitter, the 16-voice global pool and its priorities, the SFX bus hard limiter; a mix above -1 dBFS is scaled and the gain recorded.",
				"Numeric checks are not a listening approval; nobody has listened to these files in this package."],
			"files": entries}, "  "))
		handle.close()
		print("MANIFEST ", path)


func _fire_requests() -> Array:
	var result: Array = []
	var trigger := 0
	var at := 0.05
	while at < 2.4:
		result.append([at, Art.HOT_REPORT if trigger % 4 == 3 else &"gun_shot"])
		for pellet in range(7):
			result.append([at + 0.07 + 0.004 * float(pellet), &"enemy_hit"])
		result.append([at + 0.072, &"crit_hit"])
		result.append([at + 0.08, &"crit_hit"])
		result.append([at + 0.1, &"ricochet"])
		trigger += 1
		at += 0.2
	return result


func _chain_requests() -> Array:
	var result: Array = []
	var at := 0.05
	while at < 2.6:
		result.append([at, &"gun_shot"])
		at += 0.25
	for mark_at: float in [0.35, 0.6, 0.85]:
		result.append([mark_at, &"powder_mark_set"])
	for index in range(4):
		result.append([1.0, &"powder_blast"])
	result.append([1.0 + FRAME, &"powder_blast"])
	result.append([1.0, &"infection_warning"])
	result.append([1.02, &"jackal_growl"])
	result.append([1.6, &"steady_ready"])
	result.append([2.1, &"steady_shot"])
	return result


func _export_mix(sfx: Dictionary, folder: String, mix_name: String, description: String, requests: Array) -> Dictionary:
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
		var result := "started"
		var physics_frame_index := roundi(float(request[0]) / FRAME)
		var active: Array = []
		for voice: Array in voices.get(group, []):
			if int(voice[1]) > start:
				active.append(voice)
		if spec.is_empty():
			result = "unknown"
		elif ROUTED.has(id) and int(last_frame.get(id, -1)) == physics_frame_index:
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
		if ROUTED.has(id) and result != "unknown":
			last_frame[id] = physics_frame_index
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
	if mix_name == "gunslinger_fire":
		var triggers := 0
		for request: Array in requests:
			if StringName(request[1]) == &"gun_shot" or StringName(request[1]) == Art.HOT_REPORT:
				triggers += 1
		check(int(counts.get(&"gun_shot", 0)) + int(counts.get(Art.HOT_REPORT, 0)) == triggers,
			"%s: every trigger keeps exactly its one report" % file_name)
		check(int(counts.get(&"crit_hit", 0)) <= triggers and int(counts.get(&"enemy_hit", 0)) < triggers * 7,
			"%s: crits and hits are throttled under the stream" % file_name)
	else:
		check(int(counts.get(&"powder_blast", 0)) == 1, "%s: the blast chain is heard ONCE" % file_name)
		check(int(counts.get(&"infection_warning", 0)) == 1 and int(counts.get(&"jackal_growl", 0)) == 1,
			"%s: both warnings start on top of the chain" % file_name)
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
