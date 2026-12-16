extends SceneTree

# ---------------------------------------------------------------------------
# NECROPOLIS PROCESSION HORDE: data, gating, timing, boss exclusivity, a real
# full wave and reset of the Endless horde in the REAL arena
# (scenes/run/arena.tscn) serving the Necropolis, MemoryProfileStore leases
# only. The tree stays paused and every run frame is an explicit
# Arena.advance_frame() step, so no body moves.
#
#   data         the plan on the Necropolis map only, its sanitized numbers
#                (600 s, 30 s, 10 % + 5 points up to 40 %, >= 120 s cooldown,
#                <= 12 s pressure), the authored standard and the file-backed
#                bell (the synth SFX table is unchanged), EN/DE/PL strings
#   gating       Endless Necropolis only (Desert and both Timed modes compose
#                none); no roll before 600 s, none while the schedule is
#                disabled; one horde at a time
#   timing       the first roll at 600 s with 10 %, one roll per 30 eligible
#                seconds; blocked time is not credited
#   exclusivity  the regular boss at 600 s: no roll while it is due or
#                running, nor during the relief after it
#   wave         a full wave of 100 at the room centre: one side, safe
#                points, standards in the camera view with stepped heights,
#                localized HUD, one bell, Necromancers / Reapers / ordinary
#                arrivals paused and resumed, 12 per frame, rewarding kills,
#                reservation released, cooldown and re-arm
#   reset        teardown releases the hold and reservation; Restart composes
#                a fresh controller; a foreign area ends a warning
#
# Run (from the project root, after a fresh import):
#   <godot_console.exe> --headless --path . --audio-driver Dummy \
#       --script res://tests/regression/necropolis_horde.gd
# Prints "SECTION <name> checks=N" and "NECROPOLIS HORDE checks=N failures=M
# sections=K/K"; exits 1 on any failure or incomplete section.
# ---------------------------------------------------------------------------

const DamageSource := preload("res://scripts/combat/damage_source.gd")
const HitProvenance := preload("res://scripts/combat/hit_provenance.gd")
const CombatTeam := preload("res://scripts/combat/combat_team.gd")
const PlanScript := preload("res://scripts/definitions/necropolis_horde_plan.gd")
const ARENA_SCENE := "res://scenes/run/arena.tscn"
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const NECROPOLIS := "res://data/maps/necropolis.tres"
const WALKER := "res://data/enemies/walker.tres"
const STANDARD := "res://scenes/areas/necropolis/procession_standard.tscn"
const BELL_PATH := "res://assets/audio/sfx/procession_bell.wav"
const SOUND_BANK := "res://scripts/audio/sound_bank.gd"
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
const FLOW_PLAYING := 0
const ROOM := Rect2(-48, -43, 96, 86)
const SEED := 7177
const STEP := 0.1
const CENTER := Vector3(0, 0.05, 0)
const OWNER := &"necropolis_horde"
const TEST_OWNER := &"horde_test"
const WAVE_META := &"procession_wave"
const BELL := &"procession_bell"
const IDLE := 0
const MUSTER := 1
const WARNING := 2
const RUSH := 3
# Exactly the unconditional checks of each section (no section may pass short).
const SECTION_MINIMUMS := {"data": 17, "gating": 11, "timing": 10, "exclusivity": 7, "wave": 30, "reset": 9}

var checks := 0
var failures := 0
var section := ""
var section_counts := {}
var gi: Node
var gl: Node
var ga: Node
var gp: Node
var session: Node
var store: MemoryProfileStore
var _shot_serial := 700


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


func frames(count: int = 3) -> void:
	for index in range(count):
		await process_frame


func _initialize() -> void:
	_run_suite.call_deferred()


func _run_suite() -> void:
	gi = root.get_node("GameInput")
	gl = root.get_node("GameLocale")
	ga = root.get_node("GameAudio")
	gp = root.get_node("GameProgress")
	session = root.get_node("RunSession")
	var stamps := _file_stamps()
	var saved := {"mode": int(session.selected_mode), "character": int(session.selected_character), "map": session.selected_map_id}
	gi.begin_debug_lease()
	gl.begin_debug_lease()
	ga.debug_persistence_leases += 1
	gp.begin_debug_lease()
	gl.set_locale_now("en")
	_test_data()
	await _test_gating()
	await _test_timing()
	await _test_exclusivity()
	await _test_wave()
	await _test_reset()
	paused = false
	session.selected_map_id = &"desert_dunes"
	change_scene_to_file(TITLE_SCENE)
	await frames(6)
	session.selected_mode = int(saved.mode)
	session.selected_character = int(saved.character)
	session.selected_map_id = saved.map
	gp.end_debug_lease()
	ga.debug_persistence_leases = maxi(0, int(ga.debug_persistence_leases) - 1)
	gl.end_debug_lease()
	gi.end_debug_lease()
	ga.stop_all_sfx()
	ga.stop_music(0.0)
	await create_timer(0.3, true, false, true).timeout
	section = "teardown"
	check(_file_stamps() == stamps, "the real input/locale/audio/progress files are byte-identical (SHA-256)")
	var complete := 0
	for name_value: String in SECTION_MINIMUMS:
		var count := int(section_counts.get(name_value, 0))
		print("SECTION %s checks=%d" % [name_value, count])
		if count >= int(SECTION_MINIMUMS[name_value]):
			complete += 1
		else:
			failures += 1
			print("FAIL: SECTION INCOMPLETE %s (%d < %d)" % [name_value, count, int(SECTION_MINIMUMS[name_value])])
	print("NECROPOLIS HORDE checks=%d failures=%d sections=%d/%d" % [checks, failures, complete, SECTION_MINIMUMS.size()])
	quit(0 if failures == 0 and complete == SECTION_MINIMUMS.size() else 1)


# ---------------------------------------------------------------- helpers --

func _file_stamps() -> Dictionary:
	var result := {}
	for path: String in PERSISTED:
		result[path] = FileAccess.get_sha256(path) if FileAccess.file_exists(path) else "missing"
	return result


func lease_earned() -> void:
	# An earned Necropolis (the verified Gravebound Pursuer path, as necropolis_run).
	gp.end_debug_lease()
	store = MemoryProfileStore.new(ProfileOwner.local_owner())
	gp.begin_debug_lease({"store": store})
	var run: ProgressRun = gp.begin_run({"character_id": &"gunslinger", "mode": &"endless", "starting_map_id": &"desert_dunes"})
	run.record_kill(&"gravebound_pursuer", 61)
	run.record_scheduled_boss(61)
	run.record_hunter_victory(61, &"gravebound_pursuer")
	run.abandon()


func new_arena(map_id: StringName, mode: int = 0) -> Node:
	paused = false
	session.selected_character = 0
	session.selected_mode = mode
	session.selected_map_id = map_id
	var arena: Node = (load(ARENA_SCENE) as PackedScene).instantiate()
	arena.set("travel_fade_seconds", 0.0)
	for property in ["upgrade_seed", "loot_seed", "spawn_seed", "boss_seed", "oasis_seed", "area_seed", "mutation_seed"]:
		arena.set(property, SEED)
	change_scene_to_node(arena)
	await frames(6)
	if is_instance_valid(arena) and arena.get("director") != null and not bool(arena.get("entry_refused")):
		arena.director.spawning_enabled = false
		arena.run_state.immunity_remaining = 1.0e6
	root.gui_release_focus()
	return arena


func horde_arena(elapsed: float = 700.0, at: Vector3 = CENTER) -> Node:
	# A paused Endless Necropolis arena: the boss schedule pushed far away,
	# the director's schedule ON (the horde's eligibility) with zero ordinary
	# income, the player standing at `at`.
	var arena: Node = await new_arena(&"necropolis", 0)
	paused = true
	arena.bosses.schedule.next_event_time = 1.0e6
	arena.director.spawning_enabled = true
	arena.director.set_timeline_pressure(false, 0.0)
	arena.elapsed_time = elapsed
	place(arena, at)
	return arena


func place(arena: Node, at: Vector3) -> void:
	arena.player.global_position = Vector3(at.x, CENTER.y, at.z)


func to_title() -> void:
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(6)


func run_for(arena: Node, seconds: float) -> void:
	for index in range(roundi(seconds / STEP)):
		if int(arena.flow_state) != FLOW_PLAYING:
			return
		arena.advance_frame(STEP)


func run_while_state(arena: Node, wanted: int, limit: int) -> int:
	# Frames advanced while the horde stays in `wanted` (at most `limit`).
	var count := 0
	while int(arena.horde.state) == wanted and count < limit and int(arena.flow_state) == FLOW_PLAYING:
		arena.advance_frame(STEP)
		count += 1
	return count


func horde_walkers(arena: Node) -> Array[Node3D]:
	var found: Array[Node3D] = []
	for enemy in arena.enemies.get_children():
		if enemy.has_meta(WAVE_META) and not bool(enemy.get("is_dead")):
			found.append(enemy)
	return found


func ordinary_count(arena: Node) -> int:
	# Ordinary schedule arrivals: no horde stamp, no raised minion, no
	# Necromancer caster, no Reaper.
	var count := 0
	for enemy in arena.enemies.get_children():
		if enemy.has_meta(WAVE_META) or enemy.is_in_group(&"raised_minions") or enemy.definition == null:
			continue
		if enemy.definition.id == &"necromancer" or enemy.definition.id == &"demi_reaper":
			continue
		count += 1
	return count


func in_view(arena: Node, point: Vector3) -> bool:
	var camera: Camera3D = arena.camera
	if camera.is_position_behind(point):
		return false
	return camera.get_viewport().get_visible_rect().has_point(camera.unproject_position(point))


func require(nodes: Array, label: String) -> bool:
	for node: Variant in nodes:
		if node == null or not is_instance_valid(node):
			check(false, label)
			return false
	return true


func shot(arena: Node) -> HitProvenance:
	_shot_serial += 1
	var id: int = arena.player.get_instance_id()
	return HitProvenance.new(CombatTeam.PLAYER, id, DamageSource.PROJECTILE, &"pistol", &"primary_shot", _shot_serial,
		_shot_serial, CombatTeam.PLAYER, id)


func shoot_dead(arena: Node, enemy: Node3D) -> bool:
	if not is_instance_valid(enemy) or bool(enemy.get("is_dead")):
		return false
	enemy.take_provenanced_hit(float(enemy.get("health")) + 1.0, shot(arena))
	return bool(enemy.get("is_dead"))


# ------------------------------------------------------------------- data --

func _test_data() -> void:
	begin("data")
	var necropolis := load(NECROPOLIS) as MapDefinition
	var source: Resource = necropolis.horde_plan
	check(source != null and source.get_script() == PlanScript and bool(source.call(&"is_usable")),
		"the Necropolis map carries a usable NecropolisHordePlan")
	var desert := load("res://data/maps/desert_dunes.tres") as MapDefinition
	var cistern := load("res://data/maps/sunken_cistern.tres") as MapDefinition
	check(desert.horde_plan == null and cistern.horde_plan == null, "Necropolis-exclusive: no other world has a plan")
	var plan: Resource = source.call(&"sanitized") if source != null else PlanScript.new()
	var timing: EncounterTimingPolicy = plan.get(&"timing")
	check(timing != null and timing.kind == EncounterTimingPolicy.Kind.ODDS and timing.clock == EncounterTimingPolicy.Clock.CALLER
		and is_equal_approx(timing.earliest_seconds, 600.0) and is_equal_approx(timing.roll_interval_seconds, 30.0),
		"ODDS on the Arena clock from 600 s, one roll per 30 s")
	check(timing != null and is_equal_approx(timing.chance_after(0), 0.10) and is_equal_approx(timing.chance_after(1), 0.15)
		and is_equal_approx(timing.chance_after(6), 0.40) and is_equal_approx(timing.chance_after(9), 0.40),
		"10 %, +5 points per miss, capped at 40 %")
	check(float(plan.get(&"cooldown_seconds")) >= 120.0 and float(plan.call(&"pressure_bound")) <= 12.0 + 0.001,
		"cooldown >= 120 s, pressure window <= 12 s (%.1f)" % float(plan.call(&"pressure_bound")))
	check(int(plan.get(&"max_walkers")) == 100 and int(plan.get(&"min_walkers")) >= 1
		and int(plan.get(&"min_walkers")) <= 100 and is_equal_approx(float(plan.get(&"warning_seconds")), 3.0),
		"up to 100 Walkers, a 3 s warning")
	var walker := load(WALKER) as EnemyDefinition
	check(plan.get(&"walker") == walker and not walker.is_boss_definition(), "the plain ordinary Walker definition")
	var standard: Variant = plan.get(&"standard")
	check(standard is PackedScene and (standard as PackedScene).resource_path == STANDARD, "the authored procession standard")
	var probe: Node = (load(STANDARD) as PackedScene).instantiate()
	var meshes := probe.find_children("*", "MeshInstance3D", true, false).size()
	var particles := probe.find_children("*", "GPUParticles3D", true, false).size() \
		+ probe.find_children("*", "CPUParticles3D", true, false).size()
	check(meshes >= 5 and particles == 0, "the standard is chunky meshes only, no particles (%d meshes)" % meshes)
	probe.free()
	var bank: Script = load(SOUND_BANK)
	var file_table: Dictionary = bank.get_script_constant_map().get("FILE_SFX", {})
	var synth_table: Dictionary = bank.get_script_constant_map().get("SFX", {})
	check(StringName(plan.get(&"warning_sound")) == BELL and file_table.has(BELL)
		and String(file_table[BELL].get("path", "")) == BELL_PATH, "the bell is the user's file through SoundBank.FILE_SFX")
	check(not synth_table.has(BELL) and not bool(bank.call(&"has_sfx", BELL)) and bool(bank.call(&"has_file_sfx", BELL))
		and int(bank.call(&"get_sfx_spec", BELL).get("priority", -1)) == 2, "the synth table is unchanged; the spec is shared")
	check(ResourceLoader.exists(BELL_PATH) and ga.get_sfx_stream(BELL) != null, "GameAudio cached the imported bell")
	var broken: Resource = PlanScript.new()
	broken.set(&"max_walkers", 500)
	broken.set(&"min_walkers", 900)
	broken.set(&"cooldown_seconds", 5.0)
	var clean: Resource = broken.call(&"sanitized")
	check(not bool(broken.call(&"is_usable")) and int(clean.get(&"max_walkers")) == 100 and int(clean.get(&"min_walkers")) == 100
		and is_equal_approx(float(clean.get(&"cooldown_seconds")), 120.0), "a plan without data is unusable; numbers are bounded")
	var texts := {
		"PROCESSION FROM ABOVE  {seconds}s\nBreak away downward!": ["PROZESSION VON OBEN  {seconds}s\nWeiche nach unten aus!",
			"PROCESJA Z GÓRY  {seconds}s\nUciekaj w dół!"],
		"PROCESSION FROM BELOW  {seconds}s\nBreak away upward!": ["PROZESSION VON UNTEN  {seconds}s\nWeiche nach oben aus!",
			"PROCESJA Z DOŁU  {seconds}s\nUciekaj w górę!"],
		"The procession marches: keep moving!": ["Die Prozession marschiert: bleib in Bewegung!",
			"Procesja nadciąga: nie zatrzymuj się!"],
	}
	for locale_index: int in range(3):
		var locale: String = ["en", "de", "pl"][locale_index]
		gl.set_locale_now(locale)
		var all := true
		for source_text: String in texts:
			var expected: String = source_text if locale_index == 0 else String(texts[source_text][locale_index - 1])
			if TranslationServer.translate(source_text) != expected:
				all = false
		check(all, "%s: the horde banner and line are translated" % locale)
	gl.set_locale_now("en")
	check(TranslationServer.translate("A procession is marching. Survive it first.") != "", "the encounter block reason exists")


# ----------------------------------------------------------------- gating --

func _test_gating() -> void:
	begin("gating")
	lease_earned()
	var desert: Node = await new_arena(&"desert_dunes", 0)
	check(desert.get("horde") == null, "the Desert Dunes compose no horde")
	for mode: int in [1, 2]:
		var timed: Node = await new_arena(&"necropolis", mode)
		check(timed.get("horde") == null, "Timed mode %d on the Necropolis composes no horde" % mode)
	var arena: Node = await horde_arena(560.0)
	var controllers: Node = arena.get_node("Controllers")
	check(arena.horde != null and bool(arena.horde.enabled) and arena.horde.get_parent() == controllers
		and controllers.get_child(controllers.get_child_count() - 1) == arena.reward_chests,
		"Endless Necropolis hosts it; the reward chests stay the last controller")
	run_for(arena, 30.0)
	check(int(arena.horde.timer.rolls) == 0 and int(arena.horde.hordes_started) == 0, "no roll before 600 s")
	arena.director.spawning_enabled = false
	arena.elapsed_time = 700.0
	run_for(arena, 40.0)
	check(int(arena.horde.timer.rolls) == 0 and int(arena.horde.state) == IDLE, "no roll while the director's schedule is off")
	check(bool(arena.horde.debug_force_ready()) and int(arena.horde.state) == IDLE, "a forced chance waits while ineligible")
	run_for(arena, 1.0)
	check(int(arena.horde.hordes_started) == 0 and int(arena.director.reserved_slots(OWNER)) == 0,
		"nothing is placed or reserved while ineligible")
	arena.director.spawning_enabled = true
	arena.advance_frame(STEP)
	check(int(arena.horde.state) == WARNING and int(arena.horde.hordes_started) == 1, "eligible again: the warning starts")
	check(not bool(arena.horde.debug_force_ready()), "no second chance while a horde runs")
	run_for(arena, 1.0)
	check(int(arena.horde.hordes_started) == 1 and int(arena.director.reserved_slots(OWNER)) == int(arena.horde.points.size()),
		"no double horde: one start, one reservation")
	await to_title()


# ----------------------------------------------------------------- timing --

func _test_timing() -> void:
	begin("timing")
	lease_earned()
	var arena: Node = await horde_arena(590.0)
	var horde: Node = arena.horde
	run_for(arena, 9.5)
	check(int(horde.timer.rolls) == 0, "no roll at 599.5 s")
	run_for(arena, 1.0)
	check(int(horde.timer.rolls) == 1 and is_equal_approx(float(horde.timer.last_chance), 0.10),
		"the first roll at 600 s uses 10 %")
	check(int(horde.timer.failures()) == (1 if horde.timer.is_waiting() else 0),
		"a miss is counted towards the next chance; an acceptance is not")
	if not horde.timer.is_waiting():
		# Seed-dependent extra: an accepted roll is placed at once.
		check(int(horde.state) != IDLE or int(horde.hordes_started) == 1, "the accepted roll is placed at once")
	await to_title()
	# Cadence: a second arena whose timer keeps its private policy copy but
	# can never accept, so every roll is observable (the chance numbers are
	# the data section's and the roll above).
	var paced: Node = await horde_arena(590.0)
	var timer: Variant = paced.horde.timer
	var copy: EncounterTimingPolicy = timer.policy
	copy.base_chance = 0.0
	copy.chance_step = 0.0
	var times: Array[float] = []
	var last := 0
	for index in range(1200):
		# Frames 750..849 (about 665..675 s) are held by another owner.
		if index == 750:
			paced.director.set_arrival_hold(TEST_OWNER, true)
		if index == 850:
			paced.director.release_owner(TEST_OWNER)
		paced.advance_frame(STEP)
		if int(timer.rolls) > last:
			last = int(timer.rolls)
			times.append(float(paced.elapsed_time))
	check(times.size() == 4, "four rolls between 600 and 710 s (%d)" % times.size())
	var at := times[0] if times.size() > 0 else -1.0
	check(at > 599.9 and at < 600.2, "the first at 600 s (%.2f)" % at)
	var first_gap := times[1] - times[0] if times.size() > 1 else -1.0
	check(first_gap > 29.8 and first_gap < 30.3, "the next 30 eligible seconds later (%.2f)" % first_gap)
	var second_gap := times[2] - times[1] if times.size() > 2 else -1.0
	check(second_gap > 29.8 and second_gap < 30.3, "and another 30 s later (%.2f)" % second_gap)
	var third_gap := times[3] - times[2] if times.size() > 3 else -1.0
	check(third_gap > 39.8 and third_gap < 40.3, "10 s of a foreign arrival hold are not credited (%.2f)" % third_gap)
	check(int(timer.blocked_ticks) >= 99 and int(paced.horde.hordes_started) == 0 and int(paced.horde.musters) == 0,
		"the held frames were counted as blocked; nothing started")
	check(String(paced.horde.last_block) == "" and not bool(paced.director.is_arrival_held()), "no hold is left behind")
	await to_title()


# ------------------------------------------------------------ exclusivity --

func _test_exclusivity() -> void:
	begin("exclusivity")
	lease_earned()
	var arena: Node = await horde_arena(585.0)
	var horde: Node = arena.horde
	arena.bosses.schedule.next_event_time = 600.0
	run_for(arena, 14.5)
	check(int(horde.timer.rolls) == 0 and String(horde.last_block) == "boss_due",
		"the regular boss at 600 s is announced: no roll ahead of it")
	run_for(arena, 1.0)
	check(bool(arena.bosses.is_event_active()) and int(horde.timer.rolls) == 0 and String(horde.last_block) == "boss",
		"the boss event starts at 600 s; the horde does not stack on it")
	var boss: Node3D = null
	for index in range(200):
		arena.advance_frame(STEP)
		boss = arena.bosses.get_boss()
		if boss != null:
			break
	if not require([boss], "staging: the regular boss emerged"):
		await to_title()
		return
	check(int(horde.timer.rolls) == 0 and int(horde.hordes_started) == 0 and not bool(arena.director.is_arrival_held(OWNER)),
		"no roll, horde or hold during the live boss")
	boss.get_parent().remove_child(boss)
	boss.queue_free()
	arena.advance_frame(STEP)
	check(not bool(arena.bosses.is_event_active()) and not bool(arena.bosses.is_boss_alive()), "staging: the boss window ended")
	run_for(arena, 18.5)
	check(int(horde.timer.rolls) == 0 and String(horde.last_block) == "boss_relief", "no roll during the boss relief")
	run_for(arena, 2.0)
	check(int(horde.timer.rolls) == 1 and is_equal_approx(float(horde.timer.last_chance), 0.10),
		"the first roll follows the relief with 10 %")
	check(float(arena.bosses.next_boss_time(float(arena.elapsed_time))) - float(arena.elapsed_time) >= 20.0,
		"the next boss slot is beyond the look-ahead")
	await to_title()


# ------------------------------------------------------------------- wave --

func _test_wave() -> void:
	begin("wave")
	lease_earned()
	var arena: Node = await horde_arena(700.0)
	var horde: Node = arena.horde
	var director: Node = arena.director
	var blocked: Array = arena.areas.get_blocked_zones()
	check(int(horde.free_ordinary_slots()) >= 100, "staging: >= 100 free ordinary slots at the centre")
	ga.reset_stats()
	var necro_pauses: int = arena.necromancers.pressure_pauses
	var reaper_pauses: int = arena.demi_reapers.pressure_pauses
	check(bool(horde.debug_force_ready()), "the authorized fixture hook accepts the chance")
	arena.advance_frame(STEP)
	check(int(horde.state) == WARNING and int(director.reserved_slots(OWNER)) == 100 and horde.points.size() == 100,
		"a full wave of 100 is reserved at the centre (%d)" % horde.points.size())
	var side := int(horde.side)
	var anchor: Vector3 = horde.anchor
	var one_side := side == -1 or side == 1
	var safe := true
	var unique := {}
	for point: Vector3 in horde.points:
		unique[Vector2i(roundi(point.x * 10.0), roundi(point.z * 10.0))] = true
		if signf(point.z - anchor.z) != float(side):
			one_side = false
		if not AreaBounds.contains(ROOM, point, 1.5) or not AreaBounds.is_clear(blocked, point, 1.2) \
				or Vector2(point.x - anchor.x, point.z - anchor.z).length() < 17.9:
			safe = false
	check(one_side, "every point lies on ONE side (%d)" % side)
	check(safe and unique.size() == 100, "inside the walls, off the scenery, off-screen distance, all distinct")
	check(bool(director.is_arrival_held(OWNER)) and int(horde.walkers_spawned) == 0, "arrivals are held; no Walker yet")
	check(int(ga.sfx_counts.get(BELL, 0)) == 1, "the bell tolls once through GameAudio")
	var text := String(arena.hud.get_timed_text())
	check(text.contains("PROCESSION FROM " + ("ABOVE" if side == -1 else "BELOW")) and text.contains("3s"),
		"the HUD names the side and counts 3 s: %s" % text.replace("\n", " | "))
	check(int(horde.visible_standards()) == 3, "three procession standards stand")
	var standards: Array = arena.horde.find_children("ProcessionStandard*", "Node3D", false, false)
	var viewed := true
	var toward := true
	for position: Vector3 in horde.standard_positions():
		if not in_view(arena, position) or not in_view(arena, position + Vector3.UP * 2.6):
			viewed = false
		if signf(position.z - float(arena.player.global_position.z)) != float(side):
			toward = false
	check(viewed and toward, "standards stand on the arrival side inside the camera view")
	check(String(arena.call("_necromancer_pause_reason")) == "arrival_hold" and int(arena.necromancers.pressure_pauses) == necro_pauses + 1
		and int(arena.demi_reapers.pressure_pauses) == reaper_pauses + 1, "Necromancers and Reapers share the pause")
	# The whole warning: stepped standard heights and a bar in sixths, with
	# full ordinary income restored (only the hold keeps arrivals out).
	var heights := {}
	var bars := {}
	var ordinary_before := ordinary_count(arena)
	director.set_timeline_pressure(false, 1.0)
	var warning_frames := 1
	while int(horde.state) == WARNING and warning_frames < 40:
		for standard: Node3D in standards:
			heights[snappedf(standard.scale.y, 0.001)] = true
		bars[snappedf(float(arena.hud.event_progress.value) * 6.0, 0.001)] = true
		arena.advance_frame(STEP)
		warning_frames += 1
	var stepped := true
	for value: float in heights:
		if not (is_equal_approx(value, 0.333) or is_equal_approx(value, 0.667) or is_equal_approx(value, 1.0)):
			stepped = false
	for value: float in bars:
		if not is_equal_approx(value, roundf(value)):
			stepped = false
	check(stepped and heights.size() == 3 and bars.size() >= 5, "standards plant in three steps; the bar moves in sixths")
	check(warning_frames >= 30 and warning_frames <= 33, "the warning lasts about 3 s (%d frames)" % warning_frames)
	check(int(horde.state) == RUSH and horde_walkers(arena).size() == 12 and int(horde.visible_standards()) == 0,
		"the rush starts with 12 Walkers; the standards are gone")
	check(String(arena.hud.get_timed_text()).contains("The procession marches"), "the HUD shows the rush line")
	var most := 12
	var batches := 1
	var within := int(director.live_enemy_count()) <= int(director.max_enemies)
	while int(horde.walkers_spawned) < 100 and batches < 20:
		var before := horde_walkers(arena).size()
		arena.advance_frame(STEP)
		most = maxi(most, horde_walkers(arena).size() - before)
		batches += 1
		within = within and int(director.live_enemy_count()) <= int(director.max_enemies)
	check(within, "every rush frame stays within the hard cap")
	var walkers := horde_walkers(arena)
	check(walkers.size() == 100 and int(horde.walkers_spawned) == 100 and int(horde.spawns_skipped) == 0
		and int(horde.spawns_refused) == 0, "all 100 Walkers arrived (%d)" % walkers.size())
	check(batches >= 9 and most <= 12, "spread over %d frames, at most %d per frame" % [batches, most])
	check(int(director.reserved_slots(OWNER)) == 0 and bool(director.is_arrival_held(OWNER)),
		"the reservation is used up; the hold lasts through the rush")
	var regular := true
	var cleared := true
	var feet: Vector3 = arena.player.global_position
	for walker in walkers:
		if StringName(walker.get_meta(DamageSource.PROVENANCE_META, &"")) != DamageSource.PROVENANCE_REGULAR \
				or walker.definition.id != &"walker" or walker.is_in_group(&"summoned_enemies"):
			regular = false
		if Vector2(walker.global_position.x - feet.x, walker.global_position.z - feet.z).length() < 9.0:
			cleared = false
	check(regular and cleared, "ordinary regular Walkers, none within 9 m of the player")
	check(ordinary_count(arena) == ordinary_before, "no ordinary arrival during the warning and rush")
	var target: Node3D = walkers[0] if not walkers.is_empty() else null
	if not require([target], "a horde Walker stands for the kill check"):
		await to_title()
		return
	var kills: int = arena.kill_count
	var dropped: int = arena.shards.model.dropped_total
	var xp := int(target.get_xp_reward())
	check(shoot_dead(arena, target) and int(arena.kill_count) == kills + 1 and xp > 0
		and int(arena.shards.model.dropped_total) == dropped + xp, "a horde Walker is an ordinary rewarded kill")
	run_while_state(arena, RUSH, 60)
	check(int(horde.state) == IDLE and int(horde.hordes_completed) == 1 and int(horde.last_wave_size) == 100,
		"the horde completes with 100")
	check(not bool(director.is_arrival_held()) and int(director.reserved_slots(OWNER)) == 0
		and String(arena.hud.get_timed_text()) == "", "hold, reservation and HUD are released")
	check(float(horde.longest_hold) <= 12.0 + 0.2, "the pressure window stayed bounded (%.1f s)" % float(horde.longest_hold))
	check(String(arena.call("_necromancer_pause_reason")) == "", "the Necromancers' window closed")
	run_for(arena, 5.0)
	check(ordinary_count(arena) > ordinary_before, "ordinary arrivals resume afterwards")
	check(bool(horde.timer.is_consumed()) and not bool(horde.debug_force_ready()), "no new chance during the cooldown")
	arena.elapsed_time += 110.0
	run_for(arena, 1.0)
	check(int(horde.timer.rearms) == 0 and int(horde.hordes_started) == 1, "still cooling down at ~115 s")
	arena.elapsed_time += 10.0
	run_for(arena, 0.5)
	check(int(horde.timer.rearms) == 1, "re-armed once the 120 s cooldown passed")
	director.set_timeline_pressure(false, 0.0)
	await to_title()


# ------------------------------------------------------------------ reset --

func _test_reset() -> void:
	begin("reset")
	lease_earned()
	var arena: Node = await horde_arena(700.0)
	var horde: Node = arena.horde
	horde.debug_force_ready()
	arena.advance_frame(STEP)
	check(int(horde.state) == WARNING and int(arena.director.reserved_slots(OWNER)) > 0, "staging: a warning holds slots")
	horde.get_parent().remove_child(horde)
	check(int(arena.director.reserved_slots(OWNER)) == 0 and not bool(arena.director.is_arrival_held(OWNER)),
		"leaving the tree releases the hold and the reservation")
	# The Arena must not advance a freed controller on its way out.
	arena.set("horde", null)
	horde.free()
	await to_title()
	var second: Node = await horde_arena(700.0)
	second.horde.debug_force_ready()
	second.advance_frame(STEP)
	check(int(second.horde.state) == WARNING, "staging: a second warning")
	var desert := load("res://data/maps/desert_dunes.tres") as MapDefinition
	second.horde.set_area_context(ROOM, [], desert)
	check(int(second.horde.state) == IDLE and not bool(second.horde.enabled) and int(second.director.reserved_slots(OWNER)) == 0
		and int(second.horde.visible_standards()) == 0 and String(second.hud.get_timed_text()) == "",
		"a foreign area ends the warning and frees everything")
	second.horde.set_area_context(ROOM, second.areas.get_blocked_zones(), second.areas.get_map())
	check(bool(second.horde.enabled), "back home the horde is enabled again")
	second.horde.timer.rearm()
	second.horde.set("_cooldown_until", 0.0)
	second.horde.debug_force_ready()
	second.advance_frame(STEP)
	var old_arena := second.get_instance_id()
	var old_controller: int = second.horde.get_instance_id()
	check(int(second.horde.state) == WARNING, "staging: a warning before Restart")
	paused = false
	second.call("toggle_pause")
	await frames(2)
	second.call("leave_paused_run", true)
	await frames(8)
	var fresh: Node = current_scene
	check(fresh != null and fresh.get_instance_id() != old_arena and fresh.get("horde") != null
		and fresh.horde.get_instance_id() != old_controller, "Restart composes a fresh controller")
	check(int(fresh.horde.hordes_started) == 0 and int(fresh.horde.timer.rolls) == 0
		and int(fresh.director.reserved_slots(OWNER)) == 0 and not bool(fresh.director.is_arrival_held()),
		"with no state, hold or reservation carried over")
	var desert_arena: Node = await new_arena(&"desert_dunes", 0)
	paused = true
	var kills: int = desert_arena.kill_count
	var walker: Node3D = desert_arena.director.spawn_definition(load(WALKER) as EnemyDefinition, {}, Vector3(6, 0.05, 6))
	check(walker != null and shoot_dead(desert_arena, walker) and int(desert_arena.kill_count) == kills + 1
		and desert_arena.get("horde") == null, "the Desert keeps ordinary Walker kills and has no horde")
	paused = false
	await to_title()
