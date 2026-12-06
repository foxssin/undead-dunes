extends SceneTree

# ---------------------------------------------------------------------------
# CHARACTER SKILL AUDIO (recipes, PCM, router and mix rules). Versioned test
# suite, never exported. No gameplay scene is created. The SceneTree entry
# preloads only scripts that name no autoload (the pure router and RunFlow);
# SoundBank/RetroSynth/GameAudio scripts are loaded at runtime and the
# autoloads are fetched from /root.
#
#   catalog  the eleven new cue IDs exist in SoundBank and match the router's
#            constants; decorative cues are priority 0, steal false,
#            steal_pool false, gameplay, own groups (never a weapon/UI/
#            warning group); the Bleeding Edge group bleed_apply has <= 2
#            voices and >= 0.1 s between starts and holds primary + inherited
#            (inherited >= 4 dB quieter); the weapon-role cues keep the group,
#            limits and priority of the ordinary sound they replace and are at
#            most 3 dB louder; the retired bleed_tick recipe is unchanged
#   pcm      every new cue: deterministic render, exact frame count, finite,
#            peak exactly SFX_PEAK (no 16-bit clipping), silent first/last
#            sample, a silent tail, a ramped first millisecond, bounded
#            adjacent-sample jumps (whole cue and first 2 ms), small DC,
#            a short one-shot duration
#   router   the pure CharacterSkillAudio router with a recording sink:
#            per-frame bundling, per-trigger bundling (bounded ring), the flow
#            gate (PAUSED / RESULT / TRANSITION / secured), attempted vs
#            started counts, clear()
#   pool     a PRIVATE GameAudio instance (test-only, its music prefetch
#            disabled): group intervals and voice limits of the new groups, a
#            full pool refuses decorative cues WITHOUT evicting anything
#            (pool_refused), weapon / UI / warning requests are admitted on a
#            pool saturated by decorative + enemy voices and only ever take
#            priority-0 voices, the weapon-role cues steal inside their own
#            weapon group (never dropped), stop_gameplay_sfx cuts the new
#            cues but not a UI blip, every voice is on the SFX bus
#   runtime  the real GameAudio cached every new cue byte for byte
# Every section must reach its minimum number of checks (fail visible); an
# aborted run never prints the summary and exits nonzero.
#
# Run (from the project root, after a fresh import):
#   <godot_console.exe> --headless --path . --audio-driver Dummy \
#       --script res://tests/audio/character_skill_audio.gd
# Prints "SECTION <name> checks=N" lines, "info: pcm <id> ..." lines and
# "CHARACTER SKILL AUDIO PCM checks=N failures=M sections=5/5"; exits 1 on
# failure. All four persistence leases are taken first; the real input/
# locale/audio/progress files are compared by SHA-256 before and after.
# ---------------------------------------------------------------------------

const SkillAudio := preload("res://scripts/audio/character_skill_audio.gd")
const BANK_PATH := "res://scripts/audio/sound_bank.gd"
const SYNTH_PATH := "res://scripts/audio/retro_synth.gd"
const AUDIO_MANAGER_SCRIPT := "res://scripts/audio/audio_manager.gd"
const SAMPLE_RATE := 22050
const SFX_PEAK := 0.8
# Largest allowed step between two adjacent samples (a full-scale square edge
# at SFX_PEAK would be 1.6) and inside the first 2 ms (44 frames).
const MAX_JUMP := 1.2
const EDGE_FRAMES := 44
const EDGE_JUMP := 0.5
const FIRST_MS_PEAK := 0.25
const TAIL_FRAMES := 200
const MAX_SECONDS := 0.6
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
const NEW_IDS: Array[StringName] = [&"blood_path_rush", &"powder_mark_set", &"powder_blast", &"shrapnel_scatter",
	&"shrapnel_sting", &"bleed_rend", &"bleed_rend_inherited", &"steady_ready", &"steady_shot", &"harvest_charge",
	&"harvest_swing"]
const DECORATIVE: Array[StringName] = [&"blood_path_rush", &"powder_mark_set", &"powder_blast", &"shrapnel_scatter",
	&"shrapnel_sting", &"bleed_rend", &"bleed_rend_inherited", &"steady_ready", &"harvest_charge"]
# Weapon-role cue -> the ordinary sound it replaces for one trigger/swing.
const WEAPON_ROLE := {&"steady_shot": &"gun_shot", &"harvest_swing": &"scythe_swing"}
# Sounds whose voices must never be evicted by a decorative cue.
const PROTECTED_IDS: Array[StringName] = [&"gun_shot", &"shotgun_blast", &"scythe_swing", &"saber_swing", &"whirlwind",
	&"ui_select", &"ui_move", &"infection_warning", &"infection_hit", &"jackal_growl", &"vulture_warning",
	&"scorpion_warning", &"boss_warning", &"boss_roar"]
# Priority-0 enemy fillers (one start each; their groups allow it).
const ENEMY_FILLERS: Array[StringName] = [&"walker_death", &"tank_death", &"runner_death", &"walker_groan",
	&"tank_roar", &"vulture_dive", &"scorpion_burrow"]
# Admitted on a saturated pool: weapon, UI, player-state warning, telegraphs.
const ADMITTED: Array[StringName] = [&"gun_shot", &"ui_select", &"infection_warning", &"jackal_growl", &"boss_roar"]
# Lengthens every pool-fill voice (pitch 0.2 = 5x longer, the shortest new
# cue then rings >= 0.33 s) so nothing ends while the fill is still running.
const FILL_PITCH := 0.2
# Real-time gap before each admission: GameAudio steals the OLDEST eligible
# voice by start time, so every admitted voice must be strictly newer than
# the fill (equal timestamps would fall back to pool index order).
const ADMIT_GAP := 0.02
const SECTION_MINIMUMS := {"catalog": 60, "pcm": 143, "router": 24, "pool": 31, "runtime": 11}

var checks := 0
var failures := 0
var section := ""
var section_checks: Dictionary = {}
var sink_calls: Array = []
var sink_result := true
var ga: Node


func check(value: bool, label: String) -> void:
	checks += 1
	section_checks[section] = int(section_checks.get(section, 0)) + 1
	if not value:
		failures += 1
		print("FAIL [", section, "]: ", label)


func begin(section_name: String) -> void:
	section = section_name
	section_checks[section] = int(section_checks.get(section, 0))
	print("SECTION ", section_name)


func frames(count: int = 3) -> void:
	for index in range(count):
		await process_frame


func _initialize() -> void:
	run.call_deferred()


func run() -> void:
	ga = root.get_node("GameAudio")
	var gi: Node = root.get_node("GameInput")
	var gl: Node = root.get_node("GameLocale")
	var gp: Node = root.get_node("GameProgress")
	var stamps := _file_stamps()
	gi.begin_debug_lease()
	gl.begin_debug_lease()
	ga.debug_persistence_leases += 1
	gp.begin_debug_lease()
	var bank = load(BANK_PATH)
	var synth = load(SYNTH_PATH)
	var constants: Dictionary = bank.get_script_constant_map()
	var sfx: Dictionary = constants.get("SFX", {})

	_test_catalog(bank, sfx)
	_test_pcm(bank, synth, sfx)
	_test_router()
	await _test_pool(constants)
	_test_runtime(bank, synth)

	var complete := 0
	for section_name: String in SECTION_MINIMUMS.keys():
		var count := int(section_checks.get(section_name, 0))
		print("SECTION ", section_name, " checks=", count)
		if count < int(SECTION_MINIMUMS[section_name]):
			failures += 1
			print("FAIL: SECTION INCOMPLETE ", section_name, " (", count, " < ", SECTION_MINIMUMS[section_name], ")")
		else:
			complete += 1
	gp.end_debug_lease()
	gl.end_debug_lease()
	gi.end_debug_lease()
	ga.debug_persistence_leases = maxi(0, int(ga.debug_persistence_leases) - 1)
	ga.stop_all_sfx()
	section = "persistence"
	check(_file_stamps() == stamps, "the real input/locale/audio/progress files are byte-identical (SHA-256)")
	await create_timer(0.25, true, false, true).timeout
	print("CHARACTER SKILL AUDIO PCM checks=%d failures=%d sections=%d/%d" % [checks, failures, complete,
		SECTION_MINIMUMS.size()])
	quit(0 if failures == 0 and complete == SECTION_MINIMUMS.size() else 1)


# ---------------------------------------------------------------- catalog --

func _test_catalog(bank: Variant, sfx: Dictionary) -> void:
	begin("catalog")
	var routed: Array[StringName] = SkillAudio.ROUTED_CUES
	var owned: Array[StringName] = SkillAudio.PLAYER_CUES
	check(routed.size() == 7 and owned.size() == 4, "the router names 7 routed and 4 Player cues")
	var all_cues: Array[StringName] = SkillAudio.all_cues()
	check(all_cues.size() == NEW_IDS.size(), "the router's cue set has the eleven new IDs")
	for id: StringName in NEW_IDS:
		check(all_cues.has(id) and bool(bank.has_sfx(id)), "%s is a router cue and a SoundBank SFX" % id)
	check(SkillAudio.BLEED_REND == &"bleed_rend" and SkillAudio.STEADY_SHOT == &"steady_shot"
		and SkillAudio.HARVEST_SWING == &"harvest_swing" and is_equal_approx(SkillAudio.HOT_SHOT_PITCH, 0.78),
		"router constants: bleed_rend, steady_shot, harvest_swing, the unchanged 0.78 hot pitch")
	var protected_groups := {}
	for id: StringName in PROTECTED_IDS:
		var spec: Dictionary = sfx.get(id, {})
		protected_groups[StringName(spec.get("group", id))] = true
	for id: StringName in DECORATIVE:
		var spec: Dictionary = sfx.get(id, {})
		var group := StringName(spec.get("group", id))
		check(int(spec.get("priority", -1)) == 0 and not bool(spec.get("steal", true))
			and not bool(spec.get("steal_pool", true)) and bool(spec.get("gameplay", false)),
			"%s: decorative (priority 0, steal false, steal_pool false, gameplay)" % id)
		check(not protected_groups.has(group) and group != &"bleed",
			"%s: own group %s (no weapon/UI/warning group, not the retired tick group)" % [id, group])
		check(float(spec.get("volume_db", 0.0)) <= -11.0 and int(spec.get("max_voices", 99)) <= 2,
			"%s: conservative level %.1f dB and <= 2 voices" % [id, float(spec.get("volume_db", 0.0))])
	var rend: Dictionary = sfx.get(&"bleed_rend", {})
	var seep: Dictionary = sfx.get(&"bleed_rend_inherited", {})
	check(StringName(rend.get("group", &"")) == &"bleed_apply" and StringName(seep.get("group", &"")) == &"bleed_apply",
		"primary and inherited application share the bleed_apply group")
	check(int(rend.get("max_voices", 99)) <= 2 and int(seep.get("max_voices", 99)) <= 2
		and float(rend.get("min_interval", 0.0)) >= 0.1 and float(seep.get("min_interval", 0.0)) >= 0.1,
		"bleed group: <= 2 voices and >= 0.1 s between starts")
	check(float(seep.get("volume_db", 0.0)) <= float(rend.get("volume_db", 0.0)) - 4.0,
		"the inherited cue is at least 4 dB quieter (%.1f vs %.1f)" % [float(seep.get("volume_db", 0.0)),
		float(rend.get("volume_db", 0.0))])
	for id: StringName in WEAPON_ROLE.keys():
		var base: StringName = WEAPON_ROLE[id]
		var spec: Dictionary = sfx.get(id, {})
		var original: Dictionary = sfx.get(base, {})
		check(StringName(spec.get("group", &"x")) == StringName(original.get("group", &"y"))
			and int(spec.get("priority", -1)) == int(original.get("priority", -2)) and int(spec.get("priority", -1)) == 1,
			"%s keeps %s's weapon group and priority 1" % [id, base])
		check(int(spec.get("max_voices", -1)) == int(original.get("max_voices", -2))
			and bool(spec.get("steal", false)) == bool(original.get("steal", true)) and bool(spec.get("steal", false))
			and is_equal_approx(float(spec.get("min_interval", -1.0)), float(original.get("min_interval", -2.0))),
			"%s keeps the group's voice limit, stealing and interval" % id)
		var louder := float(spec.get("volume_db", 0.0)) - float(original.get("volume_db", 0.0))
		check(louder >= 0.0 and louder <= 3.0, "%s is at most 3 dB above %s (%.1f dB)" % [id, base, louder])
		check(bool(spec.get("steal_pool", true)) and bool(spec.get("gameplay", false)),
			"%s keeps the normal pool stealing of a weapon sound" % id)
	var tick: Dictionary = sfx.get(&"bleed_tick", {})
	check(StringName(tick.get("group", &"")) == &"bleed" and int(tick.get("max_voices", 0)) == 1
		and is_equal_approx(float(tick.get("min_interval", 0.0)), 0.18) and is_equal_approx(float(tick.get("volume_db", 0.0)), -21.0),
		"the retired bleed_tick recipe is unchanged and still callable")
	for id: StringName in [&"gun_shot", &"scythe_swing", &"whirlwind", &"shotgun_blast", &"sand_step", &"infection_warning", &"ui_select"]:
		var spec: Dictionary = sfx.get(id, {})
		check(not spec.is_empty() and bool(spec.get("steal_pool", true)), "%s still exists with normal pool stealing" % id)
	var unknown_fields := PackedStringArray()
	for id: StringName in NEW_IDS:
		var spec: Dictionary = sfx.get(id, {})
		for key: Variant in spec.keys():
			if not ["volume_db", "pitch_jitter", "group", "max_voices", "min_interval", "steal", "steal_pool", "priority",
					"gameplay", "layers"].has(String(key)):
				unknown_fields.append("%s.%s" % [id, String(key)])
		var layers: Array = spec.get("layers", [])
		check(layers.size() >= 2 and layers.size() <= 6, "%s: 2..6 synthesis layers (%d)" % [id, layers.size()])
	check(unknown_fields.is_empty(), "only documented playback fields are used ([%s])" % ", ".join(unknown_fields))


# -------------------------------------------------------------------- pcm --

func _test_pcm(bank: Variant, synth: Variant, sfx: Dictionary) -> void:
	begin("pcm")
	for id: StringName in NEW_IDS:
		var spec: Dictionary = sfx.get(id, {})
		var layers: Array = spec.get("layers", [])
		var length := 0.0
		var soft_start := true
		var filtered_noise := true
		for layer: Dictionary in layers:
			length = maxf(length, float(layer.get("at", 0.0)) + float(layer.get("len", 0.1)))
			if float(layer.get("at", 0.0)) <= 0.0 and float(layer.get("attack", 0.003)) < 0.004:
				soft_start = false
			if String(layer.get("wave", "pulse")) == "noise" and not layer.has("lp0"):
				filtered_noise = false
		var expected := maxi(1, ceili((length + 0.01) * SAMPLE_RATE))
		var pcm: PackedFloat32Array = bank.render_sfx(id)
		var again: PackedFloat32Array = bank.render_sfx(id)
		check(pcm == again, "%s: deterministic render (two renders identical)" % id)
		check(soft_start and filtered_noise, "%s: every t=0 layer ramps >= 4 ms and every noise layer is filtered" % id)
		check(pcm.size() == expected and pcm.size() > 0, "%s: %d frames (expected %d)" % [id, pcm.size(), expected])
		var finite := true
		var peak := 0.0
		var max_jump := 0.0
		var edge_jump := 0.0
		var total := 0.0
		for index in range(pcm.size()):
			var sample: float = pcm[index]
			if not is_finite(sample):
				finite = false
				continue
			peak = maxf(peak, absf(sample))
			total += sample
			if index > 0:
				var jump := absf(sample - pcm[index - 1])
				max_jump = maxf(max_jump, jump)
				if index < EDGE_FRAMES:
					edge_jump = maxf(edge_jump, jump)
		check(finite, "%s: every sample is finite" % id)
		check(absf(peak - SFX_PEAK) <= 0.0001, "%s: normalized to SFX_PEAK exactly (%.5f)" % [id, peak])
		var pcm16: PackedByteArray = synth.to_pcm16(pcm)
		var max_s16 := 0
		for offset in range(0, pcm16.size(), 2):
			max_s16 = maxi(max_s16, absi(pcm16.decode_s16(offset)))
		check(pcm16.size() == pcm.size() * 2 and max_s16 < 32767 and absi(max_s16 - roundi(SFX_PEAK * 32767.0)) <= 1,
			"%s: no 16-bit clipping (max %d)" % [id, max_s16])
		check(pcm.size() > 1 and absf(pcm[0]) <= 0.0000001 and absf(pcm[pcm.size() - 1]) <= 0.0000001,
			"%s: silent first and last sample" % id)
		var tail_peak := 0.0
		for index in range(maxi(0, pcm.size() - TAIL_FRAMES), pcm.size()):
			tail_peak = maxf(tail_peak, absf(pcm[index]))
		check(tail_peak <= 0.000001, "%s: the last %d frames are silent (%.7f)" % [id, TAIL_FRAMES, tail_peak])
		var first_ms := 0.0
		for index in range(mini(22, pcm.size())):
			first_ms = maxf(first_ms, absf(pcm[index]))
		check(first_ms <= FIRST_MS_PEAK, "%s: the first millisecond ramps in (peak %.4f)" % [id, first_ms])
		check(max_jump <= MAX_JUMP and edge_jump <= EDGE_JUMP,
			"%s: adjacent-sample jumps %.4f (<= %.2f), first 2 ms %.4f (<= %.2f)" % [id, max_jump, MAX_JUMP, edge_jump, EDGE_JUMP])
		var mean := total / maxf(1.0, float(pcm.size()))
		check(absf(mean) <= 0.1, "%s: no large DC offset (%.4f)" % [id, mean])
		var seconds := float(pcm.size()) / SAMPLE_RATE
		check(seconds <= MAX_SECONDS, "%s: a short one-shot (%.3f s)" % [id, seconds])
		var gain := db_to_linear(float(spec.get("volume_db", 0.0)))
		print("info: pcm %s frames=%d seconds=%.3f peak=%.4f mix_gain=%.4f mix_peak=%.4f max_jump=%.4f edge_jump=%.4f first_ms=%.4f dc=%.5f" % [
			id, pcm.size(), seconds, peak, gain, peak * gain, max_jump, edge_jump, first_ms, mean])
		check(peak * gain <= 0.8 * db_to_linear(-8.0) + 0.0001, "%s: mix peak %.4f stays at or below an -8 dB one-shot" % [id, peak * gain])


# ----------------------------------------------------------------- router --

func record_sink(id: StringName, pitch: float) -> bool:
	sink_calls.append([id, pitch])
	return sink_result


func _test_router() -> void:
	begin("router")
	var router: RefCounted = SkillAudio.new()
	sink_calls.clear()
	sink_result = true
	router.set("sink", record_sink)
	# Per-frame bundling.
	check(bool(router.call("report", SkillAudio.POWDER_BLAST, 10, null)), "the first blast of frame 10 starts")
	check(not bool(router.call("report", SkillAudio.POWDER_BLAST, 10, null)), "a second blast in frame 10 is bundled")
	check(bool(router.call("report", SkillAudio.POWDER_MARK, 10, null)), "another cue in the same frame is not bundled with it")
	check(bool(router.call("report", SkillAudio.POWDER_BLAST, 11, null)), "the next frame requests again")
	check(int(router.call("count", router.get("events"), SkillAudio.POWDER_BLAST)) == 3
		and int(router.call("count", router.get("requested"), SkillAudio.POWDER_BLAST)) == 2
		and int(router.call("count", router.get("bundled"), SkillAudio.POWDER_BLAST)) == 1,
		"events 3 = requested 2 + bundled 1")
	check(sink_calls.size() == 3 and is_equal_approx(float((sink_calls[0] as Array)[1]), 1.0),
		"the sink got exactly the requested cues at pitch 1.0")
	# Per-trigger bundling (shard groups).
	check(bool(router.call("report", SkillAudio.SHRAPNEL_SCATTER, 20, null, 5)), "trigger 5's first shard starts")
	check(not bool(router.call("report", SkillAudio.SHRAPNEL_SCATTER, 27, null, 5)), "trigger 5's later shard is bundled")
	check(bool(router.call("report", SkillAudio.SHRAPNEL_SCATTER, 27, null, 6)), "a new trigger in the same frame starts")
	for trigger in range(100, 120):
		router.call("report", SkillAudio.SHRAPNEL_SCATTER, 30, null, trigger)
	check(int(router.call("remembered_triggers")) == SkillAudio.RECENT_TRIGGERS, "at most %d trigger ids are remembered" % SkillAudio.RECENT_TRIGGERS)
	check(bool(router.call("report", SkillAudio.SHRAPNEL_SCATTER, 31, null, 5)),
		"an id that left the bounded ring may start again (memory stays bounded)")
	# Attempted vs started.
	sink_result = false
	check(not bool(router.call("report", SkillAudio.BLEED_REND, 40, null)), "a refused voice returns false")
	check(int(router.call("count", router.get("requested"), SkillAudio.BLEED_REND)) == 1
		and int(router.call("count", router.get("started"), SkillAudio.BLEED_REND)) == 0,
		"the refusal is requested but not started")
	sink_result = true
	# Flow gate.
	var flow := RunFlow.new()
	check(bool(router.call("report", SkillAudio.BLOOD_PATH, 50, flow)), "PLAYING accepts")
	check(flow.request(RunFlow.State.PAUSED), "the fixture flow pauses")
	var calls_before := sink_calls.size()
	check(not bool(router.call("report", SkillAudio.BLOOD_PATH, 51, flow)), "PAUSED gates the cue")
	check(flow.request(RunFlow.State.PLAYING) and flow.request(RunFlow.State.RESULT), "the fixture flow reaches RESULT")
	check(not bool(router.call("report", SkillAudio.POWDER_BLAST, 52, flow)), "RESULT gates the cue")
	var upgrade_flow := RunFlow.new()
	check(upgrade_flow.request(RunFlow.State.UPGRADE) and bool(router.call("report", SkillAudio.POWDER_MARK, 53, upgrade_flow)),
		"a same-frame UPGRADE still accepts the event that caused it (same-frame rule)")
	var secured_flow := RunFlow.new()
	check(secured_flow.secure() and not bool(router.call("report", SkillAudio.SHRAPNEL_STING, 54, secured_flow)),
		"the secured finale gates every cue")
	check(sink_calls.size() == calls_before + 1, "gated reports never reach the sink")
	check(int(router.call("count", router.get("gated"), SkillAudio.BLOOD_PATH)) == 1
		and int(router.call("count", router.get("gated"), SkillAudio.POWDER_BLAST)) == 1
		and int(router.call("count", router.get("gated"), SkillAudio.SHRAPNEL_STING)) == 1, "every gate is counted")
	# clear() forgets identities, keeps counters.
	router.call("report", SkillAudio.POWDER_BLAST, 60, null)
	router.call("clear")
	check(int(router.call("remembered_triggers")) == 0 and int(router.get("clears")) == 1, "clear() forgets trigger ids")
	check(bool(router.call("report", SkillAudio.POWDER_BLAST, 60, null)), "after clear() the same frame may request again")
	var snap: Dictionary = router.call("snapshot")
	check(int((snap["events"] as Dictionary).get(SkillAudio.POWDER_BLAST, 0)) == 6, "counters survive clear()")
	var no_sink: RefCounted = SkillAudio.new()
	check(not bool(no_sink.call("report", SkillAudio.BLEED_REND, 1, null))
		and int(no_sink.call("count", no_sink.get("requested"), SkillAudio.BLEED_REND)) == 1,
		"without a sink nothing starts (no hidden playback path)")


# ------------------------------------------------------------------- pool --

func private_audio(constants: Dictionary) -> Node:
	# A test-owned GameAudio: every music cue is marked failed before _ready,
	# so it renders no music; its voices use the shared SFX bus.
	var script: GDScript = load(AUDIO_MANAGER_SCRIPT)
	var instance: Node = script.new()
	instance.name = "SkillAudioPrivatePool"
	var skip: Dictionary = {}
	for cue: Variant in constants.get("MUSIC_CUES", []):
		skip[cue] = true
	instance.set("_music_failed", skip)
	root.add_child(instance)
	# Its _ready() re-applied the SAVED bus levels; restore the live ones.
	ga.set_music_volume(float(ga.music_volume))
	ga.set_sfx_volume(float(ga.sfx_volume))
	return instance


func start(audio: Node, id: StringName, pitch: float = FILL_PITCH) -> bool:
	# reset_stats() also clears the group start stamps: a test-only way to
	# bypass min_interval so a voice LIMIT (not an interval) is exercised.
	audio.reset_stats()
	return bool(audio.play_sfx(id, pitch))


func playing(audio: Node) -> Array[StringName]:
	var result: Array[StringName] = audio.get_playing_sfx()
	return result


func count_in(ids: Array[StringName], wanted: Array[StringName]) -> int:
	var total := 0
	for id: StringName in ids:
		if wanted.has(id):
			total += 1
	return total


func _test_pool(constants: Dictionary) -> void:
	begin("pool")
	var children_before := root.get_child_count()
	var pa := private_audio(constants)
	var voice_count := int((pa.get_script() as Script).get_script_constant_map().get("VOICE_COUNT", 0))
	check(voice_count == 16, "the fixed voice pool has 16 voices")
	var buses: Array[StringName] = pa.get_sfx_voice_buses()
	var on_sfx := buses.size() == voice_count
	for bus: StringName in buses:
		if bus != &"SFX":
			on_sfx = false
	check(on_sfx, "every pooled voice plays on the SFX bus (SFX/Master volume and mute apply)")
	# Interval: two bleed cues in the same moment.
	pa.stop_all_sfx()
	pa.reset_stats()
	check(bool(pa.play_sfx(&"bleed_rend")), "a bleed application starts")
	check(not bool(pa.play_sfx(&"bleed_rend_inherited")) and int((pa.stats as Dictionary)["throttled"]) == 1,
		"a second bleed cue within 0.1 s is throttled (shared group)")
	# Voice limits of the decorative groups.
	pa.stop_all_sfx()
	check(start(pa, &"bleed_rend") and start(pa, &"bleed_rend_inherited"), "two bleed voices")
	check(not start(pa, &"bleed_rend") and int((pa.stats as Dictionary)["voice_limited"]) == 1
		and pa.get_active_voice_count(&"bleed_apply") == 2, "a third bleed voice is refused (<= 2, no stealing)")
	check(start(pa, &"powder_blast") and start(pa, &"powder_blast") and not start(pa, &"powder_blast")
		and pa.get_active_voice_count(&"skill_powder_blast") == 2, "powder blasts: two voices at most")
	check(start(pa, &"blood_path_rush") and not start(pa, &"blood_path_rush"), "Blood Path: one voice")
	# Saturate the pool with decorative + priority-0 enemy voices.
	pa.stop_all_sfx()
	var decorative_started := 0
	for id: StringName in [&"blood_path_rush", &"powder_mark_set", &"powder_blast", &"powder_blast", &"shrapnel_scatter",
			&"shrapnel_sting", &"bleed_rend", &"bleed_rend_inherited", &"steady_ready"]:
		if start(pa, id):
			decorative_started += 1
	check(decorative_started == 9, "nine decorative voices started (%d)" % decorative_started)
	var fillers := 0
	for id: StringName in ENEMY_FILLERS:
		if start(pa, id):
			fillers += 1
	check(fillers == ENEMY_FILLERS.size() and int(pa.get_active_voice_count()) == voice_count,
		"seven enemy voices fill the pool (%d of %d busy)" % [int(pa.get_active_voice_count()), voice_count])
	var before := playing(pa)
	check(not start(pa, &"harvest_charge"), "a decorative cue with room in its group is refused on a full pool")
	var stats: Dictionary = pa.stats
	check(int(stats["pool_refused"]) == 1 and int(stats["stolen"]) == 0, "counted as pool_refused, nothing stolen")
	check(playing(pa) == before, "no voice was evicted by the decorative request (not even an enemy voice)")
	# Weapon / UI / warning admission on the saturated pool.
	for id: StringName in ADMITTED:
		await create_timer(ADMIT_GAP, true, false, true).timeout
		var admitted := start(pa, id, 1.0)
		check(admitted and playing(pa).has(id), "%s is admitted on a pool saturated by decorative/enemy voices" % id)
	var after := playing(pa)
	check(after.size() == voice_count, "the pool stays full (%d)" % after.size())
	var priority_zero_before := count_in(before, DECORATIVE) + count_in(before, ENEMY_FILLERS)
	var priority_zero_after := count_in(after, DECORATIVE) + count_in(after, ENEMY_FILLERS)
	check(priority_zero_after == priority_zero_before - ADMITTED.size(),
		"each admission took one priority-0 voice (%d -> %d)" % [priority_zero_before, priority_zero_after])
	# The admitted voices are never evicted by decorative requests.
	var refused := 0
	for id: StringName in DECORATIVE:
		if not start(pa, id):
			refused += 1
	var settled := playing(pa)
	check(refused == DECORATIVE.size(), "every decorative request is refused on the full pool (%d)" % refused)
	check(count_in(settled, ADMITTED) == ADMITTED.size(), "all five weapon/UI/warning voices are still playing")
	check(settled == after, "the pool content is unchanged by the decorative requests")
	# Weapon-role cues keep the weapon's own stealing.
	pa.stop_all_sfx()
	check(start(pa, &"gun_shot") and start(pa, &"gun_shot") and start(pa, &"gun_shot"), "three pistol reports fill the gun group")
	check(start(pa, &"steady_shot") and int((pa.stats as Dictionary)["stolen"]) == 1 and pa.get_active_voice_count(&"gun") == 3,
		"steady_shot steals inside the full gun group (never dropped)")
	check(start(pa, &"scythe_swing") and start(pa, &"scythe_swing") and start(pa, &"harvest_swing")
		and pa.get_active_voice_count(&"melee") == 2, "harvest_swing steals inside the full melee group")
	# stop_gameplay_sfx cuts the new cues, not a UI blip.
	pa.stop_all_sfx()
	for id: StringName in NEW_IDS:
		start(pa, id)
	start(pa, &"ui_select")
	var started_new := count_in(playing(pa), NEW_IDS)
	check(started_new >= 9, "the new cues are playing before the cut (%d)" % started_new)
	pa.stop_gameplay_sfx()
	var survivors := playing(pa)
	check(count_in(survivors, NEW_IDS) == 0 and survivors.has(&"ui_select"),
		"stop_gameplay_sfx (pause/Restart/Title) cuts every new cue; the UI blip finishes")
	var unknown_before := int((pa.stats as Dictionary)["unknown"])
	for id: StringName in NEW_IDS:
		pa.play_sfx(id)
	check(int((pa.stats as Dictionary)["unknown"]) == unknown_before, "every new ID is a cached, known sound")
	pa.stop_all_sfx()
	root.remove_child(pa)
	pa.queue_free()
	await frames(3)
	check(not is_instance_valid(pa) and root.get_child_count() == children_before, "the private pool is freed")
	check(int(ga.debug_persistence_leases) >= 1, "the persistence lease is still held")


# ---------------------------------------------------------------- runtime --

func _test_runtime(bank: Variant, synth: Variant) -> void:
	begin("runtime")
	for id: StringName in NEW_IDS:
		var stream: AudioStreamWAV = ga.get_sfx_stream(id)
		var pcm: PackedByteArray = synth.to_pcm16(bank.render_sfx(id))
		check(stream != null and stream.data == pcm and stream.loop_mode == AudioStreamWAV.LOOP_DISABLED
			and stream.mix_rate == SAMPLE_RATE, "GameAudio cached %s byte for byte (one-shot, 22,050 Hz)" % id)


func _file_stamps() -> Dictionary:
	var result := {}
	for path: String in PERSISTED:
		result[path] = FileAccess.get_sha256(path) if FileAccess.file_exists(path) else "missing"
	return result
