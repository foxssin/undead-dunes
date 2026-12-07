extends SceneTree

# ---------------------------------------------------------------------------
# REWARD PRESENTATION AUDIO: PCM checks + listening fixture for the four
# original synthesized reveal cues (scripts/audio/sound_bank.gd REWARD
# PRESENTATION) and their use of the EXISTING GameAudio voice pool.
#
#   pcm        every cue renders finite, non-silent, never clipping (peak <=
#              SFX_PEAK), with its designed length; distinct one-voice groups,
#              gameplay = true (a new arena / the title cuts a tail)
#   pool       through the real GameAudio: the cues play on the SFX bus voices,
#              repeated requests inside min_interval are throttled (no stacking),
#              a muted SFX bus (Options gain 0) keeps them silent, and
#              stop_gameplay_sfx (new arena / title) ends them
#   audition   one_shot_<id>.wav, reference_<id>.wav (the replaced legacy
#              claim chime, the following upgrade jingle) and mix_<name>.wav
#              built from the REAL RewardPresentationModel.cue_plan (2- and
#              4-card chest reveals, a skip at t = 0, two unlock notices, a
#              reveal followed by the upgrade modal) + manifest.json. Numeric
#              checks are not a subjective listening approval.
# All four persistence leases are taken (the Options gain is changed and
# restored under the audio lease; no settings file is written).
#
# Run (from the project root, after a fresh import):
#   <godot_console.exe> --headless --path . --audio-driver Dummy \
#       --script res://tests/audio/reward_presentation_audio.gd [-- --out=<absolute folder>]
# Prints "WROTE <path> ...", "MANIFEST <path>", "SECTION <name> checks=N" and
# "REWARD PRESENTATION AUDIO files=N checks=N failures=M sections=K/K"; exits
# 1 on any failure, a missing file or an incomplete section.
# ---------------------------------------------------------------------------

const Paths := preload("res://tests/support/test_paths.gd")
const Model := preload("res://scripts/rewards/reward_presentation_model.gd")
const Queue := preload("res://scripts/rewards/reward_presentation_queue.gd")
const BANK_PATH := "res://scripts/audio/sound_bank.gd"
const SYNTH_PATH := "res://scripts/audio/retro_synth.gd"
const SUBFOLDER := "reward_presentation_audio"
const SAMPLE_RATE := 22050
const CLIP_LIMIT := 0.99
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
# id -> [min seconds, max seconds]
const LENGTHS := {
	&"reward_chest_open": [0.5, 0.8], &"reward_reveal": [0.6, 0.95], &"reward_card": [0.08, 0.2],
	&"reward_unlock": [1.0, 1.4],
}
const REFERENCES: Array[StringName] = [&"insight_claim", &"upgrade_unlock"]
const SECTION_MINIMUMS := {"pcm": 36, "pool": 12, "audition": 10}

var checks := 0
var failures := 0
var section := ""
var section_counts := {}
var files := 0
var bank: Variant
var synth: Variant
var sfx: Dictionary = {}


func check(value: bool, label: String) -> void:
	checks += 1
	section_counts[section] = int(section_counts.get(section, 0)) + 1
	if not value:
		failures += 1
		print("FAIL: [", section, "] ", label)


func begin(name_value: String) -> void:
	section = name_value
	section_counts[name_value] = int(section_counts.get(name_value, 0))
	print("SECTION ", name_value)


func _initialize() -> void:
	_run_suite.call_deferred()


func _run_suite() -> void:
	var gi: Node = root.get_node("GameInput")
	var gl: Node = root.get_node("GameLocale")
	var ga: Node = root.get_node("GameAudio")
	var gp: Node = root.get_node("GameProgress")
	var stamps := _file_stamps()
	gi.begin_debug_lease()
	gl.begin_debug_lease()
	ga.debug_persistence_leases += 1
	gp.begin_debug_lease()
	bank = load(BANK_PATH)
	synth = load(SYNTH_PATH)
	sfx = (bank as Script).get_script_constant_map().get("SFX", {})
	_test_pcm()
	await _test_pool(ga)
	_test_audition()
	gp.end_debug_lease()
	ga.debug_persistence_leases = maxi(0, int(ga.debug_persistence_leases) - 1)
	gl.end_debug_lease()
	gi.end_debug_lease()
	ga.stop_all_sfx()
	await create_timer(0.2, true, false, true).timeout
	section = "teardown"
	check(_file_stamps() == stamps, "the real input/locale/audio/progress files are byte-identical (SHA-256)")
	var complete := 0
	for name_value: String in SECTION_MINIMUMS:
		var count := int(section_counts.get(name_value, 0))
		print("SECTION %s checks=%d" % [name_value, count])
		if count < int(SECTION_MINIMUMS[name_value]):
			failures += 1
			print("FAIL: SECTION INCOMPLETE %s (%d < %d)" % [name_value, count, int(SECTION_MINIMUMS[name_value])])
		else:
			complete += 1
	print("REWARD PRESENTATION AUDIO files=%d checks=%d failures=%d sections=%d/%d" % [files, checks, failures, complete,
		SECTION_MINIMUMS.size()])
	quit(0 if failures == 0 and complete == SECTION_MINIMUMS.size() else 1)


func _file_stamps() -> Dictionary:
	var result := {}
	for path: String in PERSISTED:
		result[path] = FileAccess.get_sha256(path) if FileAccess.file_exists(path) else "missing"
	return result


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
	var rms := sqrt(energy / float(maxi(1, samples.size())))
	return {"peak": peak, "rms": rms, "finite": finite}


# -------------------------------------------------------------------- pcm --

func _test_pcm() -> void:
	begin("pcm")
	var groups := {}
	for id: StringName in Model.CUE_IDS:
		check(bool(bank.has_sfx(id)), "%s exists in the SoundBank" % id)
		var spec: Dictionary = sfx.get(id, {})
		var samples: PackedFloat32Array = bank.render_sfx(id)
		var measured := _measure(samples)
		var seconds := float(samples.size()) / SAMPLE_RATE
		var bounds: Array = LENGTHS[id]
		print("info: pcm %s seconds=%.3f peak=%.3f rms=%.3f" % [id, seconds, float(measured.peak), float(measured.rms)])
		check(bool(measured.finite) and not samples.is_empty(), "%s renders finite samples" % id)
		check(float(measured.peak) > 0.1 and float(measured.peak) <= 0.8001, "%s peak within (0.1, SFX_PEAK]" % id)
		check(float(measured.rms) > 0.01, "%s is not near-silent" % id)
		check(seconds >= float(bounds[0]) and seconds <= float(bounds[1]), "%s length %.2f s within its design" % [id, seconds])
		check(int(spec.get("max_voices", 0)) == 1 and bool(spec.get("gameplay", false)), "%s: one voice, gameplay (cut on scene change)" % id)
		check(float(spec.get("min_interval", 0.0)) > 0.0, "%s is throttled" % id)
		check(not groups.has(spec.get("group", &"")), "%s has its own group" % id)
		groups[spec.get("group", &"")] = true
		check(int(spec.get("priority", 0)) >= 2, "%s has UI/stinger priority" % id)
	check(not groups.has(&"upgrade") and not groups.has(&"ui") and not groups.has(&"oasis_reward"),
		"no reveal cue shares the upgrade, UI or oasis jingle groups")
	check(int((sfx.get(&"reward_card", {}) as Dictionary).get("priority", 0)) <= int((sfx.get(&"reward_unlock", {}) as Dictionary).get("priority", 0)),
		"the card tick never outranks the stinger")
	# The cue plan only names these four.
	var plan_ids := {}
	for count in range(0, 8):
		for item: Dictionary in Model.cue_plan(Queue.KIND_CHEST, count):
			plan_ids[item.id] = true
	for item: Dictionary in Model.cue_plan(Queue.KIND_WORLD, 0):
		plan_ids[item.id] = true
	var known := true
	for id: Variant in plan_ids:
		known = known and Model.CUE_IDS.has(StringName(id))
	check(known and plan_ids.size() == 4, "the plans use exactly the four reveal cues")


# ------------------------------------------------------------------- pool --

func _test_pool(ga: Node) -> void:
	begin("pool")
	ga.stop_all_sfx()
	ga.reset_stats()
	check(bool(ga.play_sfx(&"reward_reveal")), "the reveal chime starts on a pool voice")
	check(not bool(ga.play_sfx(&"reward_reveal")), "a second chime inside min_interval is throttled (no stacking)")
	check((ga.get_playing_sfx() as Array).count(&"reward_reveal") == 1, "exactly one chime voice")
	check(bool(ga.play_sfx(&"reward_card")) and not bool(ga.play_sfx(&"reward_card")), "card ticks are throttled too")
	check(bool(ga.play_sfx(&"reward_unlock")) and int(ga.get_active_voice_count(&"reward_unlock")) == 1, "one stinger voice")
	check(bool(ga.play_sfx(&"upgrade_unlock")) and (ga.get_playing_sfx() as Array).has(&"reward_unlock"),
		"the following upgrade jingle does not steal the stinger (different groups)")
	var buses: Array = ga.get_sfx_voice_buses()
	var all_sfx := true
	for bus: Variant in buses:
		all_sfx = all_sfx and StringName(bus) == &"SFX"
	check(all_sfx and buses.size() == 16, "the existing 16-voice SFX pool is used (no new player)")
	ga.stop_gameplay_sfx()
	var playing: Array = ga.get_playing_sfx()
	check(not playing.has(&"reward_reveal") and not playing.has(&"reward_unlock") and not playing.has(&"reward_card"),
		"stop_gameplay_sfx (new arena / title) ends every reveal cue")
	check(playing.has(&"upgrade_unlock"), "UI jingles are untouched by it (existing rule)")
	var volume: float = ga.sfx_volume
	ga.sfx_volume = 0.0
	var bus_index := AudioServer.get_bus_index(&"SFX")
	check(bus_index >= 0 and (AudioServer.is_bus_mute(bus_index) or AudioServer.get_bus_volume_db(bus_index) <= -60.0),
		"Options SFX gain 0 silences the bus the cues play on")
	ga.sfx_volume = volume
	check(is_equal_approx(float(ga.sfx_volume), volume), "the gain is restored")
	# A timer created after expensive PCM rendering can consume the whole
	# preceding frame delta immediately. The pool throttle uses wall time.
	var repeat_after := Time.get_ticks_msec() + 350
	while Time.get_ticks_msec() < repeat_after:
		await process_frame
	check(bool(ga.play_sfx(&"reward_reveal")), "after min_interval the next reveal chime may play")
	ga.stop_all_sfx()


# --------------------------------------------------------------- audition --

func _render(id: StringName) -> PackedFloat32Array:
	var samples: PackedFloat32Array = bank.render_sfx(id)
	var gain := db_to_linear(float((sfx.get(id, {}) as Dictionary).get("volume_db", 0.0)))
	for index in range(samples.size()):
		samples[index] *= gain
	return samples


func _mix(events: Array) -> Dictionary:
	# events: [[at seconds, id], ...]; applies min_interval throttling offline.
	var last := {}
	var played: Array = []
	var length := 0
	for event: Array in events:
		var id := StringName(event[1])
		var spec: Dictionary = sfx.get(id, {})
		var group := StringName(spec.get("group", id))
		var at := float(event[0])
		var throttled := last.has(group) and at - float(last[group]) < float(spec.get("min_interval", 0.0))
		played.append({"at": at, "id": String(id), "result": "throttled" if throttled else "played"})
		if throttled:
			continue
		last[group] = at
		length = maxi(length, roundi(at * SAMPLE_RATE) + _render(id).size())
	var mixed := PackedFloat32Array()
	mixed.resize(maxi(1, length + roundi(0.05 * SAMPLE_RATE)))
	mixed.fill(0.0)
	for item: Dictionary in played:
		if String(item.result) != "played":
			continue
		var samples := _render(StringName(item.id))
		var start := roundi(float(item.at) * SAMPLE_RATE)
		for offset in range(samples.size()):
			mixed[start + offset] += samples[offset]
	return {"samples": mixed, "events": played}


func _plan_events(kind: StringName, count: int, offset: float = 0.0, until: float = 99.0) -> Array:
	var events: Array = []
	for item: Dictionary in Model.cue_plan(kind, count):
		if float(item.at) <= until:
			events.append([offset + float(item.at), item.id])
	return events


func _write(folder: String, file_name: String, samples: PackedFloat32Array, entries: Array, extra: Dictionary) -> void:
	var measured := _measure(samples)
	var ok := bool(measured.finite) and float(measured.peak) > 0.0 and float(measured.peak) < CLIP_LIMIT
	check(ok, "%s is finite, audible and does not clip (peak %.3f)" % [file_name, float(measured.peak)])
	var path := folder.path_join(file_name)
	var stream: AudioStreamWAV = synth.make_stream(synth.to_pcm16(samples), false)
	var error: Error = stream.save_to_wav(path)
	if error == OK and FileAccess.file_exists(path):
		files += 1
		print("WROTE ", path, " seconds=%.3f peak=%.3f" % [float(samples.size()) / SAMPLE_RATE, float(measured.peak)])
	else:
		check(false, "could not write " + path)
	var entry := {"file": file_name, "seconds": float(samples.size()) / SAMPLE_RATE, "peak": float(measured.peak),
		"peak_dbfs": linear_to_db(maxf(float(measured.peak), 0.000001))}
	entry.merge(extra)
	entries.append(entry)


func _test_audition() -> void:
	begin("audition")
	var folder := Paths.output_dir(SUBFOLDER)
	var marker := FileAccess.open(folder.path_join(".gdignore"), FileAccess.WRITE)
	if marker != null:
		marker.close()
	var entries: Array = []
	for id: StringName in Model.CUE_IDS:
		_write(folder, "one_shot_%s.wav" % id, _render(id), entries, {"kind": "one_shot", "id": String(id)})
	for id: StringName in REFERENCES:
		_write(folder, "reference_%s.wav" % id, _render(id), entries, {"kind": "reference", "id": String(id)})
	var two := _mix(_plan_events(Queue.KIND_CHEST, 2))
	_write(folder, "mix_chest_two_cards.wav", two.samples, entries, {"kind": "mix", "events": two.events,
		"description": "A level + Cure chest: open, the light burst chime, one card tick (the first card lands on the chime)"})
	var four := _mix(_plan_events(Queue.KIND_CHEST, 4))
	_write(folder, "mix_chest_four_cards.wav", four.samples, entries, {"kind": "mix", "events": four.events,
		"description": "Slot + level + Cure + blessing: open, chime, three bounded ticks"})
	var skipped := _mix(_plan_events(Queue.KIND_CHEST, 3, 0.0, 0.0))
	_write(folder, "mix_chest_skip_at_once.wav", skipped.samples, entries, {"kind": "mix", "events": skipped.events,
		"description": "Skip at t = 0: only the open cue that was already due; no backlog replay"})
	var unlocks := _mix(_plan_events(Queue.KIND_WORLD, 0) + _plan_events(Queue.KIND_ULTIMATE, 0, 0.55))
	_write(folder, "mix_two_unlocks.wav", unlocks.samples, entries, {"kind": "mix", "events": unlocks.events,
		"description": "Two unlock notices in a row at the fastest real pace (arming + Skip + re-arm >= 0.5 s)"})
	var follow := _mix(_plan_events(Queue.KIND_CHEST, 2) + [[1.45, &"upgrade_unlock"]])
	_write(folder, "mix_chest_then_upgrade.wav", follow.samples, entries, {"kind": "mix", "events": follow.events,
		"description": "A chest reveal, Continue, then the existing level-up jingle"})
	var throttled := false
	for event: Dictionary in skipped.events + unlocks.events:
		throttled = throttled or String(event.result) == "throttled"
	check(not throttled, "the representative sequences are never throttled away")
	var manifest := {"generator": "tests/audio/reward_presentation_audio.gd", "sample_rate": SAMPLE_RATE,
		"format": "16-bit PCM mono WAV", "notes": [
			"one_shot = an isolated reveal cue at its configured volume_db; reference = an existing cue it replaces/meets.",
			"Mixes use the REAL RewardPresentationModel.cue_plan timings and GameAudio's min_interval rule offline; the SFX bus level and limiter are not applied.",
			"The legacy chest claim chime (insight_claim) is NOT played while the reveal presents a chest (no layering).",
			"Numeric checks are not a subjective listening approval."],
		"files": entries}
	var manifest_path := folder.path_join("manifest.json")
	var handle := FileAccess.open(manifest_path, FileAccess.WRITE)
	check(handle != null, "the manifest can be written")
	if handle != null:
		handle.store_string(JSON.stringify(manifest, "  "))
		handle.close()
		print("MANIFEST ", manifest_path)
	check(files == Model.CUE_IDS.size() + REFERENCES.size() + 5, "every audition file was written (%d)" % files)
