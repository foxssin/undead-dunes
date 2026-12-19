extends SceneTree

# ---------------------------------------------------------------------------
# ABOMINATION ESCALATION - BOUNDED LOAD (real arena, real attacks).
#
#   stress     a CONSTANT 240 live enemies (the shipped hard cap, never raised:
#              topped up every physics step against the boss event's thinning)
#              around a genuine stage-2 escalated Abomination that is driven to
#              quake again and again (its own skip rule made due each APPROACH
#              frame; the anti-repeat rule still forces a different move after
#              two quakes) for STRESS_SECONDS of active play. FUNCTIONAL budget
#              assertions on every physics step: live <= 240, HazardField nodes
#              <= 12, live quake pieces <= 6, field queue <= 16, quake pieces ==
#              6 per quake, ONE tell per quake, at most one strike recipe per
#              ring, resolution-query calls per physics step <= 2 (counted
#              through the real bound Callable), no attack overlapping an
#              unresolved quake, nonzero quakes / hazards / motion queries.
#   lifecycle  under the same load: death mid-quake evicts only the quake id,
#              the crowd is untouched, nothing is left behind after the fade.
#   timing     MACHINE-DEPENDENT wall-clock samples of the stress steps,
#              printed as "info:" lines only (never asserted beyond "samples
#              were collected"); no performance claim is made from them.
#
# Run (from the project root, after a fresh import; --fixed-fps 60 keeps the
# 60 Hz simulation and runs it faster than real time):
#   <godot_console.exe> --headless --path . --audio-driver Dummy --fixed-fps 60 \
#       --script res://tests/regression/abomination_escalation_load.gd
# Prints "STRESS ..." and "info:" lines, "SECTION <name> checks=N" and
# "ABOMINATION ESCALATION LOAD checks=N failures=M sections=K/K"; exits 1 on any
# failure or incomplete section.
# ---------------------------------------------------------------------------

const DamageSource := preload("res://scripts/combat/damage_source.gd")
const ARENA_SCENE := "res://scenes/run/arena.tscn"
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const WALKER := "res://data/enemies/walker.tres"
const QUAKE_ID := &"abomination_quake"
const TELL := &"abomination_quake_tell"
const STRIKE := &"abomination_quake_strike"
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
const STRESS_SECONDS := 24.0
const S_APPROACH := 1
const S_WINDUP := 2
const SECTION_MINIMUMS := {"stress": 16, "lifecycle": 6, "timing": 2}

var checks := 0
var failures := 0
var section := ""
var section_counts := {}
var gi: Node
var gl: Node
var ga: Node
var gp: Node
var session: Node
var step_samples: Array[int] = []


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


func physics(count: int) -> void:
	for index in range(maxi(count, 0)):
		await physics_frame


func _initialize() -> void:
	_run_suite.call_deferred()


func _run_suite() -> void:
	gi = root.get_node("GameInput")
	gl = root.get_node("GameLocale")
	ga = root.get_node("GameAudio")
	gp = root.get_node("GameProgress")
	session = root.get_node("RunSession")
	var stamps := _file_stamps()
	var saved_character: int = session.selected_character
	gi.begin_debug_lease()
	gl.begin_debug_lease()
	ga.debug_persistence_leases += 1
	gp.begin_debug_lease()
	await _test_stress()
	_test_timing()
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(6)
	session.selected_character = saved_character
	gp.end_debug_lease()
	ga.debug_persistence_leases = maxi(0, int(ga.debug_persistence_leases) - 1)
	gl.end_debug_lease()
	gi.end_debug_lease()
	ga.stop_all_sfx()
	ga.stop_music(0.0)
	await create_timer(0.3, true, false, true).timeout
	# --fixed-fps accelerates simulation timers, but the audio mixer releases
	# playback references on its real-time thread: let it drain (not gameplay).
	for drain_step in range(5):
		OS.delay_msec(100)
		await process_frame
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
	print("ABOMINATION ESCALATION LOAD checks=%d failures=%d sections=%d/%d" % [checks, failures, complete,
		SECTION_MINIMUMS.size()])
	quit(0 if failures == 0 and complete == SECTION_MINIMUMS.size() else 1)


func _file_stamps() -> Dictionary:
	var result := {}
	for path: String in PERSISTED:
		result[path] = FileAccess.get_sha256(path) if FileAccess.file_exists(path) else "missing"
	return result


func make_arena(character: int) -> Node:
	gp.end_debug_lease()
	gp.begin_debug_lease()
	paused = false
	session.selected_character = character
	session.selected_mode = 0
	session.selected_map_id = &"desert_dunes"
	session.set_ultimate(character, &"")
	var arena: Node = (load(ARENA_SCENE) as PackedScene).instantiate()
	arena.set("travel_fade_seconds", 0.0)
	for property in ["upgrade_seed", "loot_seed", "spawn_seed", "boss_seed", "oasis_seed", "area_seed", "mutation_seed"]:
		arena.set(property, 6161)
	change_scene_to_node(arena)
	await frames(6)
	arena.director.spawning_enabled = false
	arena.run_state.immunity_remaining = 1.0e6
	arena.combat.clear_transient_actors(null)
	await physics(2)
	return arena


func spawn_stage2(arena: Node) -> Node3D:
	# The genuine regular stage-2 event through the director (pure clock jump to
	# the 600 s slot; the warning and spawn run on real frames).
	var schedule: BossSchedule = arena.bosses.schedule
	schedule.stage = 1
	schedule.first_boss_defeated = true
	schedule.next_event_time = 600.0
	arena.elapsed_time = 599.95
	for step in range(600):
		if arena.bosses.get_boss() != null:
			break
		await physics_frame
	return arena.bosses.get_boss()


func _top_up(arena: Node, definition: EnemyDefinition, cursor: int) -> int:
	# Fill the live crowd back to the SHIPPED cap (spawn_definition refuses
	# anything above max_enemies). Deterministic ring positions.
	var hero: Vector3 = arena.player.global_position
	var placed := 0
	var guard := 0
	while arena.director.live_enemy_count() < int(arena.director.max_enemies) and guard < 300:
		guard += 1
		var index := cursor + placed
		var angle := float(index) * 2.399963
		var distance := 14.0 + float(index % 17)
		var enemy: Node3D = arena.director.spawn_definition(definition, {"xp_reward": 0},
			hero + Vector3(cos(angle) * distance, 0.0, sin(angle) * distance))
		if enemy == null:
			break
		placed += 1
	return placed


func quake_live(arena: Node) -> int:
	var count := 0
	for hazard: Node3D in arena.hazards.live_hazards():
		if (hazard.get("definition") as HazardDefinition).id == QUAKE_ID:
			count += 1
	return count


# ----------------------------------------------------------------- stress --

func _test_stress() -> void:
	begin("stress")
	var arena: Node = await make_arena(0)
	var boss: Node3D = await spawn_stage2(arena)
	check(boss != null and bool(boss.call("is_escalated")), "a genuine escalated stage-2 Abomination is on the field")
	if boss == null:
		return
	var walker: EnemyDefinition = load(WALKER)
	var cap: int = arena.director.max_enemies
	check(cap == DirectorRules.SHIPPED_MAX_LIVE_ENEMIES and cap == 240, "the shipped 240 cap, unchanged")
	var cursor := _top_up(arena, walker, 0)
	check(int(arena.director.live_enemy_count()) == 240, "240 live actors including the boss")
	# Count every resolution query through the REAL bound Callable.
	var real_query: Callable = boss.get("quake_resolution_query")
	var query_calls := [0]
	var counting := func(id: StringName) -> bool:
		query_calls[0] += 1
		return bool(real_query.call(id))
	boss.set("quake_resolution_query", counting)
	boss.set("screen_check_override", 1)
	var tell_before := int((ga.sfx_counts as Dictionary).get(TELL, 0))
	var strike_before := int((ga.sfx_counts as Dictionary).get(STRIKE, 0))
	var created_before: int = arena.hazards.hazards_created
	var steps := int(STRESS_SECONDS * float(Engine.physics_ticks_per_second))
	var over_cap := 0
	var low_count := 240
	# live_enemy_count counts children until the death animation ends.
	# Attribute casualty exits on the frame they leave, not the hit frame.
	var casualties := [0]
	var count_deaths := func(enemy: Node) -> void:
		if enemy.get("is_dead"):
			casualties[0] += 1
	arena.enemies.child_exiting_tree.connect(count_deaths)
	var low_before_casualties := 240
	var underfilled_steps := 0
	var hazard_peak := 0
	var quake_peak := 0
	var pending_peak := 0
	var query_peak := 0
	var topped := 0
	var overlap := 0
	var previous_state := int(boss.get("state"))
	step_samples.clear()
	for step in range(steps):
		var calls_before := int(query_calls[0])
		var started := Time.get_ticks_usec()
		await physics_frame
		step_samples.append(Time.get_ticks_usec() - started)
		if not is_instance_valid(boss) or bool(boss.get("is_dead")):
			break
		query_peak = maxi(query_peak, int(query_calls[0]) - calls_before)
		var state := int(boss.get("state"))
		if state == S_APPROACH:
			# Keep the quake in range and due at every legal decision.
			var toward: Vector3 = arena.player.global_position - boss.global_position
			toward.y = 0.0
			if toward.length_squared() < 0.01:
				toward = Vector3(1.0, 0.0, 0.0)
			arena.player.global_position = boss.global_position + toward.normalized() * 6.5
			boss.set("quake_skips", 99)
		if state == S_WINDUP and previous_state != S_WINDUP and bool(arena.hazards.has_unresolved_kind(QUAKE_ID)) \
				and int((boss.get("active_pattern") as BossAttackPattern).kind) != BossAttackPattern.Kind.QUAKE:
			# A NEW non-quake windup while an older quake band is unresolved.
			overlap += 1
		previous_state = state
		var live: int = arena.director.live_enemy_count()
		low_count = mini(low_count, live)
		low_before_casualties = mini(low_before_casualties, live + int(casualties[0]))
		casualties[0] = 0
		if live > cap:
			over_cap += 1
		hazard_peak = maxi(hazard_peak, arena.hazards.get_child_count())
		quake_peak = maxi(quake_peak, quake_live(arena))
		pending_peak = maxi(pending_peak, int(arena.hazards.pending_count()))
		var added := _top_up(arena, walker, cursor)
		if arena.director.live_enemy_count() != cap:
			underfilled_steps += 1
		cursor += added
		topped += added
	var queries := 0
	for enemy: Node in arena.enemies.get_children():
		queries += int(enemy.get("crowd_motion_queries"))
	var quakes: int = boss.get("quakes_planned")
	var pieces: int = boss.get("quake_pieces_requested")
	var tells: int = boss.get("quake_tell_cues")
	var tell_voices := int((ga.sfx_counts as Dictionary).get(TELL, 0)) - tell_before
	var strike_voices := int((ga.sfx_counts as Dictionary).get(STRIKE, 0)) - strike_before
	var attacks: Dictionary = boss.get("attacks_by_id")
	print("STRESS seconds=%.1f live_min=%d over_cap_steps=%d topped_up=%d thinned=%d quakes=%d pieces=%d attacks=%s hazard_nodes_peak=%d quake_live_peak=%d pending_peak=%d query_calls=%d query_peak_per_step=%d waits=%d tells=%d tell_voices=%d strike_voices=%d motion_queries=%d overlap=%d"
		% [STRESS_SECONDS, low_count, over_cap, topped, int(arena.director.enemies_thinned), quakes, pieces, str(attacks),
		hazard_peak, quake_peak, pending_peak, int(query_calls[0]), query_peak, int(boss.get("quake_resolution_waits")), tells,
		tell_voices, strike_voices, queries, overlap])
	check(over_cap == 0 and int(arena.director.max_enemies) == 240, "never above the 240 cap")
	arena.enemies.child_exiting_tree.disconnect(count_deaths)
	print("CROWD before_casualties_min=%d charge_kills=%d underfilled_steps=%d" % [low_before_casualties, boss.get("charge_enemy_kills"), underfilled_steps])
	check(low_before_casualties >= 230, "at most ten removals per step outside confirmed deaths")
	check(underfilled_steps == 0, "every step starts with 240 live actors after replenishment")
	check(quakes >= 3, "the escalated boss kept quaking under load (%d quakes)" % quakes)
	check(int(attacks.size()) >= 2, "the anti-repeat rule still mixed in another move (%s)" % str(attacks))
	check(pieces == quakes * 6, "exactly six pieces per quake (%d for %d)" % [pieces, quakes])
	check(int(arena.hazards.hazards_created) - created_before > 0, "nonzero hazard budget use")
	check(hazard_peak <= 12, "HazardField node cap held (peak %d)" % hazard_peak)
	check(quake_peak <= 6 and quake_peak > 0, "at most six live quake pieces at any step (peak %d)" % quake_peak)
	check(pending_peak <= 16, "the field queue stayed bounded (peak %d)" % pending_peak)
	check(int(query_calls[0]) > 0 and query_peak <= 2, "resolution queries: nonzero, <= 2 per physics step (peak %d)" % query_peak)
	check(tells == quakes and tell_voices <= quakes, "ONE tell per quake (%d tells, %d voices)" % [tells, tell_voices])
	check(strike_voices <= quakes * 3, "at most one strike voice per ring (%d for %d quakes)" % [strike_voices, quakes])
	check(overlap == 0, "no later attack started over an unresolved quake")
	check(queries > 0, "nonzero crowd motion queries (real moves)")
	check(int(arena.director.enemies_thinned) > 0 and topped > 0, "the event's bounded thinning ran and was refilled")
	check(bool(boss.is_inside_tree()) and not bool(boss.get("is_dead")) and int(arena.bosses.bosses_spawned) == 1,
		"the boss is never thinned or capped away; one boss")
	# ---- lifecycle under the same load
	begin("lifecycle")
	var foreign := HazardDefinition.new()
	foreign.id = &"test_load_foreign"
	foreign.warning_seconds = 0.5
	foreign.active_seconds = 20.0
	arena.hazards.request_hazard(foreign, arena.player.global_position + Vector3(16.0, 0.0, 0.0))
	boss.set("quake_skips", 99)
	boss.set("cooldown_remaining", 0.0)
	var marked := false
	for step in range(600):
		if not is_instance_valid(boss):
			break
		if int(boss.get("state")) == S_APPROACH:
			var toward: Vector3 = arena.player.global_position - boss.global_position
			toward.y = 0.0
			arena.player.global_position = boss.global_position + (toward.normalized() if toward.length_squared() > 0.01
				else Vector3.RIGHT) * 6.5
			boss.set("quake_skips", 99)
		if int(boss.get("state")) == S_WINDUP and quake_live(arena) == 6:
			marked = true
			break
		await physics_frame
	check(marked, "a quake is marked under load")
	var crowd_before: int = arena.director.live_enemy_count()
	boss.take_attributed_hit(float(boss.get("health")) + 1.0, DamageSource.PROJECTILE)
	await frames(2)
	check(quake_live(arena) == 0, "death mid-quake evicts every band under load")
	var foreign_live := 0
	for hazard: Node3D in arena.hazards.live_hazards():
		if (hazard.get("definition") as HazardDefinition).id == &"test_load_foreign":
			foreign_live += 1
	check(foreign_live == 1, "another hazard survives")
	check(int(arena.director.live_enemy_count()) >= crowd_before - 3, "the crowd is untouched by the cleanup")
	await physics(30)
	var leftovers := 0
	for hazard: Node in arena.hazards.get_children():
		if (hazard.get("definition") as HazardDefinition).id == QUAKE_ID and not hazard.is_queued_for_deletion():
			leftovers += 1
	check(leftovers == 0, "no quake node is left behind after the fade (%d)" % leftovers)
	check(arena.hazards.get_child_count() <= 12, "the node cap still holds")
	check(int(arena.flow.state) == RunFlow.State.PLAYING, "Endless continues")


# ----------------------------------------------------------------- timing --

func _test_timing() -> void:
	begin("timing")
	# MACHINE-DEPENDENT, informational only (see the header).
	var total := 0
	var worst := 0
	var sorted := step_samples.duplicate()
	sorted.sort()
	for sample in step_samples:
		total += sample
		worst = maxi(worst, sample)
	var count := step_samples.size()
	var p95: int = sorted[mini(count - 1, int(float(count) * 0.95))] if count > 0 else 0
	print("info: stress physics-step wall time avg_usec=%d p95_usec=%d peak_usec=%d samples=%d (machine dependent, not asserted)"
		% [roundi(float(total) / float(maxi(count, 1))), p95, worst, count])
	check(count > 0, "timing samples were collected")
	check(count >= int(STRESS_SECONDS * float(Engine.physics_ticks_per_second)) - 2, "every stress step was sampled (%d)" % count)
