extends SceneTree

# ---------------------------------------------------------------------------
# ABOMINATION ESCALATION - REAL ARENA GAMEPLAY: the composed scenes/run/
# arena.tscn with the real BossDirector, BossSchedule, SpawnDirector,
# CombatController contact poll, HazardField and the boss's own physics. All
# four persistence leases are taken BEFORE the first scene; autoloads are
# found at runtime; the real input/locale/audio/progress files are compared by
# SHA-256 at the end.
#
#   schedule    the REAL 300 / 600 / 900 / 1200 sequence with kills through the
#               kill pipeline: stage 1 plain, stage 2 escalated (3.22 / 5.75
#               m/s, +Grave Quake, HP/XP/recovery exactly as shipped), the
#               900 s Gravebound Pursuer untouched, stage 4 the SAME upgrade
#               (never compounded), the shared data untouched, safe arrival
#   survival    Timed Survival: the 5:00 finale and even a stage-2 retry after
#               a lost finale stay plain
#   identity    the Thirsting Saint and the Gravebound Pursuer (they EXTEND the
#               Abomination) never escalate, even at stage 20; wrong ids,
#               non-regular events, stage 1, a second call, a call in the tree
#   selection   300 real choose_pattern() decisions: no third repeat, quake
#               reliably chosen (bounded skips), charge and slam stay
#               meaningful; then a 45 s real state-machine fight
#   quake       one real Grave Quake: snapshot (no homing), six HazardField
#               pieces == the planned geometry == the hurt test, 1.4 s warning,
#               rings in order and never two at once, gap probes clear, band
#               probes hit, planted body, ATTACK ends only after the field's own
#               clocks resolved, no attack while a piece is unresolved, a stuck
#               field releases after the grace, rejected pieces never lock,
#               bounded cues, HUD hint, glow, pose
#   corridors   every base character WALKS (real input, real physics, contact
#               poll live, no immunity, no dash) out through the gaps while the
#               rings are active, without a hit
#   wall_clip   a bounded room passed through the director clips every band
#   cleanup     death / lost actor / result evict ONLY the quake id; another
#               owner's hazards survive; a stage-1 death never touches it
#   ownership   pending/live same-kind foreign sources survive death/loss/result
#   flow        pause and an upgrade choice freeze boss and bands; travel is
#               blocked; off-screen gate; planted under knockback; relocation
#               keeps the SAME bounded upgrade
#   judge       cures-first and Sand Step through the production judge
#   damage      all three characters' real weapons, Bleeding Edge bleed and all
#               six Ultimates damage the escalated boss (attributed hits); Last
#               Harvest's protection refuses a quake band. Crossfire (G revision
#               1): an AIMED primary takes its instant pellets as PROJECTILE and
#               is excluded from its own cluster (proven solo on the boss); its
#               ULTIMATE damage is the cross-line cluster, so the boss is staged
#               as a SECONDARY on the real 90-degree cross line beside a durable
#               aimed regular foe, under real activation and held fire
#
# Run (from the project root, after a fresh import):
#   <godot_console.exe> --headless --path . --audio-driver Dummy --fixed-fps 60 \
#       --script res://tests/regression/abomination_escalation_gameplay.gd
# Prints "SECTION <name>" markers, "SECTION <name> checks=N" totals, "info:"
# lines (diagnostics, never asserted) and "ABOMINATION ESCALATION GAMEPLAY
# checks=N failures=M sections=K/K"; exits 1 on any failure or incomplete
# section. The runner must also treat engine ERROR / SCRIPT ERROR lines as
# failures (a script cannot observe them).
# ---------------------------------------------------------------------------

const Catalog := preload("res://scripts/ultimates/ultimate_catalog.gd")
const DamageSource := preload("res://scripts/combat/damage_source.gd")
const ARENA_SCENE := "res://scenes/run/arena.tscn"
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const ESCALATION_PATH := "res://data/bosses/dune_abomination_escalation.tres"
const ABOMINATION_BOSS := "res://data/bosses/dune_abomination.tres"
const SAINT_BOSS := "res://data/bosses/thirsting_saint.tres"
const PURSUER_BOSS := "res://data/bosses/gravebound_pursuer.tres"
const QUAKE_ID := &"abomination_quake"
const TELL := &"abomination_quake_tell"
const STRIKE := &"abomination_quake_strike"
const QUAKE_HINT := "pursuer.grave_quake_walk_out_through"
const ENRAGED_HINT := "pursuer.enraged_faster_and_it_shakes"
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
const MOVE_ACTIONS: Array[StringName] = [&"move_left", &"move_right", &"move_forward", &"move_back"]
# BossState values of scripts/enemies/dune_abomination.gd.
const S_EMERGE := 0
const S_APPROACH := 1
const S_WINDUP := 2
const S_ATTACK := 3
const S_RECOVERY := 4
const S_BURROW := 5
const S_HIDDEN := 6
const SECTION_MINIMUMS := {
	"schedule": 30, "survival": 7, "identity": 16, "selection": 14, "quake": 32, "corridors": 15, "wall_clip": 6,
	"cleanup": 14, "ownership": 44, "flow": 15, "judge": 6, "damage": 20,
}

var checks := 0
var failures := 0
var section := ""
var section_counts := {}
var gi: Node
var gl: Node
var ga: Node
var gp: Node
var session: Node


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
	var saved_mode: int = session.selected_mode
	# All four persistence leases BEFORE the first scene.
	gi.begin_debug_lease()
	gl.begin_debug_lease()
	ga.debug_persistence_leases += 1
	gp.begin_debug_lease()
	gl.set_locale_now("en")
	await _test_schedule()
	await _test_survival()
	await _test_identity()
	await _test_selection()
	await _test_quake()
	await _test_corridors()
	await _test_wall_clip()
	await _test_cleanup()
	await _test_source_ownership()
	await _test_flow()
	await _test_judge()
	await _test_damage()
	_release_moves()
	Input.action_release(&"shoot")
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(6)
	session.selected_character = saved_character
	session.selected_mode = saved_mode
	session.selected_map_id = &"desert_dunes"
	gp.end_debug_lease()
	ga.debug_persistence_leases = maxi(0, int(ga.debug_persistence_leases) - 1)
	gl.end_debug_lease()
	gi.end_debug_lease()
	ga.stop_all_sfx()
	ga.stop_music(0.0)
	await create_timer(0.3, true, false, true).timeout
	# Accelerated simulation timers do not advance the real audio mixer.
	# Drain its references before exiting, as in the load fixture.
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
	print("ABOMINATION ESCALATION GAMEPLAY checks=%d failures=%d sections=%d/%d" % [checks, failures, complete,
		SECTION_MINIMUMS.size()])
	quit(0 if failures == 0 and complete == SECTION_MINIMUMS.size() else 1)


# ---------------------------------------------------------------- helpers --

func _file_stamps() -> Dictionary:
	var result := {}
	for path: String in PERSISTED:
		result[path] = FileAccess.get_sha256(path) if FileAccess.file_exists(path) else "missing"
	return result


func fresh_profile() -> void:
	gp.end_debug_lease()
	gp.begin_debug_lease()


func unlock_ultimate(ultimate_id: StringName) -> void:
	var profile: ProfileData = gp.get_profile()
	var character_id := Catalog.character_of(ultimate_id)
	if Catalog.unlock_rule(ultimate_id) == Catalog.UNLOCK_BOSS:
		# CHANGED CONTRACT (skill trees): the boss bridge is retired; an explicit
		# recorded grant fixture stands for an owned first option.
		profile.grant_unlock(Catalog.unlock_id(ultimate_id))
	else:
		profile.grant_unlock(Catalog.unlock_id(Catalog.for_character(character_id)[1]))


func make_arena(character: int, mode: int = 0, ultimate_id: StringName = &"") -> Node:
	paused = false
	_release_moves()
	Input.action_release(&"shoot")
	session.selected_character = character
	session.selected_mode = mode
	session.selected_map_id = &"desert_dunes"
	session.set_ultimate(character, ultimate_id)
	var arena: Node = (load(ARENA_SCENE) as PackedScene).instantiate()
	arena.set("travel_fade_seconds", 0.0)
	for property in ["upgrade_seed", "loot_seed", "spawn_seed", "boss_seed", "oasis_seed", "area_seed", "mutation_seed"]:
		arena.set(property, 4242)
	change_scene_to_node(arena)
	await frames(6)
	arena.director.spawning_enabled = false
	arena.run_state.immunity_remaining = 1.0e6
	arena.combat.clear_transient_actors(null)
	await physics(2)
	return arena


func spawn_regular_stage(arena: Node, stage: int) -> Node3D:
	# Fixture: the PURE schedule clock jumps to the stage's regular slot (the
	# real 300/600/900/1200 sequence WITH kills is the "schedule" section). The
	# event then starts, warns and spawns through the real director.
	var bosses: Node3D = arena.bosses
	var schedule: BossSchedule = bosses.schedule
	paused = true
	schedule.stage = stage - 1
	schedule.first_boss_defeated = stage > 1
	var slot := 300.0 * float(stage)
	schedule.next_event_time = slot
	arena.elapsed_time = slot - 0.05
	arena.advance_frame(0.1)
	if not bosses.is_event_active() or int(bosses.current_stage) != stage:
		paused = false
		return null
	bosses.advance(10.0, arena.elapsed_time)
	await frames(1)
	paused = false
	return bosses.get_boss()


func escalated_ready(arena: Node) -> Node3D:
	# A real stage-2 Abomination that walked out of EMERGE into APPROACH.
	var boss: Node3D = await spawn_regular_stage(arena, 2)
	if boss == null:
		return null
	await wait_state(boss, S_APPROACH, 400)
	return boss


func wait_state(boss: Node3D, wanted: int, max_frames: int) -> bool:
	for index in range(max_frames):
		if not is_instance_valid(boss):
			return false
		if int(boss.get("state")) == wanted:
			return true
		await physics_frame
	return is_instance_valid(boss) and int(boss.get("state")) == wanted


func force_quake(arena: Node, boss: Node3D, distance: float) -> bool:
	# Every real gate still applies (range, cooldown, on-screen time, the
	# unresolved-quake gate): the quake is only made due by the boss's own
	# skip rule at the next legal decision.
	var hero: Node3D = arena.player
	var toward := hero.global_position - boss.global_position
	toward.y = 0.0
	if toward.length_squared() < 0.01:
		toward = Vector3(0.0, 0.0, 1.0)
	hero.global_position = boss.global_position + toward.normalized() * distance
	boss.set("screen_check_override", 1)
	boss.set("cooldown_remaining", 0.0)
	boss.set("quake_skips", 99)
	var started: bool = await wait_state(boss, S_WINDUP, 240)
	return started and boss.get("active_pattern") != null \
		and int((boss.get("active_pattern") as BossAttackPattern).kind) == BossAttackPattern.Kind.QUAKE


func quake_nodes(arena: Node) -> Array[Node3D]:
	var result: Array[Node3D] = []
	for hazard: Node3D in arena.hazards.live_hazards():
		if (hazard.get("definition") as HazardDefinition).id == QUAKE_ID:
			result.append(hazard)
	return result


func hazards_of(arena: Node, id: StringName) -> Array[Node3D]:
	var result: Array[Node3D] = []
	for hazard: Node3D in arena.hazards.live_hazards():
		if (hazard.get("definition") as HazardDefinition).id == id:
			result.append(hazard)
	return result


func ring_of(node: Node3D, tune: AbominationEscalation) -> int:
	var shape: HazardShape = node.get("shape")
	if shape == null:
		return -1
	return roundi(shape.extra_warning / tune.quake_stagger_seconds)


func sfx_count(id: StringName) -> int:
	return int((ga.sfx_counts as Dictionary).get(id, 0))


func boss_speeds(boss: Node3D) -> Vector2:
	var definition: BossDefinition = boss.get("boss")
	return Vector2(definition.approach_speed, definition.catch_up_speed) if definition != null else Vector2.ZERO


func pattern_ids(boss: Node3D) -> Array[StringName]:
	var result: Array[StringName] = []
	var definition: BossDefinition = boss.get("boss")
	if definition != null:
		for pattern in definition.patterns:
			result.append(pattern.id)
	return result


func owned_ids(boss: Node3D) -> Array:
	return boss.call("owned_hazard_ids")


func kill(boss: Node3D) -> void:
	if is_instance_valid(boss):
		boss.take_attributed_hit(float(boss.get("health")) + 1.0, DamageSource.PROJECTILE)


func flat_distance(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()


func press_direction(direction: Vector3) -> void:
	# Analog strengths on the real move actions (GameInput.get_move_vector ->
	# Player walking): x -> move_right/left, z -> move_back/forward.
	_release_moves()
	if direction.x > 0.0:
		Input.action_press(&"move_right", direction.x)
	elif direction.x < 0.0:
		Input.action_press(&"move_left", -direction.x)
	if direction.z > 0.0:
		Input.action_press(&"move_back", direction.z)
	elif direction.z < 0.0:
		Input.action_press(&"move_forward", -direction.z)


func _release_moves() -> void:
	for action in MOVE_ACTIONS:
		Input.action_release(action)


func path_clear(arena: Node, from: Vector3, direction: Vector3, first: float, last: float) -> bool:
	# No world collider (desert cacti are random) on the straight path.
	var space: PhysicsDirectSpaceState3D = arena.player.get_world_3d().direct_space_state
	var query := PhysicsShapeQueryParameters3D.new()
	var sphere := SphereShape3D.new()
	sphere.radius = 0.6
	query.shape = sphere
	query.collision_mask = 1
	var distance := first
	while distance <= last:
		query.transform = Transform3D(Basis.IDENTITY, from + direction * distance + Vector3.UP)
		if not space.intersect_shape(query, 1).is_empty():
			return false
		distance += 0.75
	return true


func clear_direction(arena: Node, origin: Vector3) -> Vector3:
	for index in range(16):
		var angle := TAU * float(index) / 16.0
		var direction := Vector3(cos(angle), 0.0, sin(angle))
		if path_clear(arena, origin, direction, 1.8, 11.5) and path_clear(arena, origin, -direction, 1.8, 11.5):
			return direction
	return Vector3.RIGHT


# --------------------------------------------------------------- schedule --

func _test_schedule() -> void:
	begin("schedule")
	fresh_profile()
	var arena: Node = await make_arena(0)
	var bosses: Node3D = arena.bosses
	var schedule: BossSchedule = bosses.schedule
	var shared_definition: BossDefinition = bosses.get("boss_definition")
	var shared_escalation := load(ESCALATION_PATH) as AbominationEscalation
	var escalation_before := shared_escalation.snapshot()
	var tune := shared_escalation.sanitized()
	paused = true
	arena.elapsed_time = 299.9
	arena.advance_frame(0.2)
	check(bosses.is_event_active() and int(bosses.current_stage) == 1, "300 s: the first regular Abomination (stage 1)")
	bosses.advance(10.0, arena.elapsed_time)
	await frames(1)
	var first: Node3D = bosses.get_boss()
	check(first != null and not bool(first.call("is_escalated")) and bool(first.get("escalation_decided")),
		"stage 1: the director asked, the boss stayed PLAIN")
	if first != null:
		check(boss_speeds(first).is_equal_approx(Vector2(2.8, 5.0)), "stage 1 walks 2.8 / 5.0 m/s as shipped")
		check(pattern_ids(first) == [&"boss_charge", &"boss_slam"], "stage 1: charge + slam only")
		check(owned_ids(first).is_empty(), "stage 1 declares no hazard id")
		# x100 ENEMY-HEALTH UNIT (docs/ARCHITECTURE.md, "Enemy health unit x100"):
		# authored boss health x100 (180 -> 18000, 900 -> 90000); every stage
		# multiplier (x1.6, x2.8) and every hit count unchanged.
		check(is_equal_approx(float(first.get("max_health")), 18000.0), "stage 1 health 18000")
		check(int(bosses.get("_owned_hazard_ids").size()) == 0, "the director holds no owned id for it")
	kill(first)
	check(int(arena.boss_kills) == 1 and is_equal_approx(schedule.next_event_time, 600.0), "killed through the kill pipeline; next 600")
	arena.elapsed_time = 599.9
	arena.advance_frame(0.2)
	check(bosses.is_event_active() and int(bosses.current_stage) == 2 and not bosses.is_hunter_event_active(),
		"600 s: the second regular Abomination (stage 2)")
	var warning_point: Vector3 = bosses.warning_point
	check(flat_distance(warning_point, arena.player.global_position) >= 11.99 and float(bosses.warning_total) >= 3.0,
		"safe arrival: a 3 s marked warning 12 m away, as shipped")
	bosses.advance(10.0, arena.elapsed_time)
	await frames(1)
	var second: Node3D = bosses.get_boss()
	check(second != null and bool(second.call("is_escalated")), "stage 2 is ESCALATED")
	if second != null:
		check(boss_speeds(second).is_equal_approx(Vector2(2.8 * 1.15, 5.0 * 1.15)), "stage 2 walks 3.22 / 5.75 m/s (x1.15)")
		check(Vector2(second.get("escalation_base_speeds")).is_equal_approx(Vector2(2.8, 5.0)), "scaled from the shipped 2.8 / 5.0")
		check(pattern_ids(second) == [&"boss_charge", &"boss_slam", &"boss_quake"], "stage 2: charge + slam + Grave Quake")
		check(owned_ids(second) == [QUAKE_ID] and bosses.get("_owned_hazard_ids") == [QUAKE_ID],
			"stage 2 declares exactly its quake id, captured by the director")
		check((second.get("quake_resolution_query") as Callable).is_valid(), "the field's resolution query is bound")
		check(is_equal_approx(float(second.get("max_health")), 18000.0 * 1.6), "stage 2 health 28800 exactly as shipped")
		check(int(second.call("get_xp_reward")) == shared_definition.stage_xp(2), "stage 2 XP exactly as shipped")
		check(is_equal_approx(float(second.get("recovery_scale")), shared_definition.stage_recovery_scale(2)),
			"stage 2 recovery scale exactly as shipped")
		var definition: BossDefinition = second.get("boss")
		var charge := definition.patterns[0]
		check(is_equal_approx(charge.charge_speed, 11.0) and is_equal_approx(charge.charge_distance, 13.0)
			and is_equal_approx(definition.turn_rate_degrees, 110.0), "charge speed/distance and turn rate NEVER sped up")
		check(definition.patterns[1].pulse_count == 6 and is_equal_approx(definition.patterns[1].get_windup_seconds(),
			shared_definition.patterns[1].sanitized().get_windup_seconds()), "slam windup and pulse count unchanged")
		var emerge := flat_distance(second.global_position, arena.player.global_position)
		check(int(second.get("state")) == S_EMERGE and not bool(second.call("can_infect")) and emerge >= 8.99,
			"harmless EMERGE >= 9 m away (%.2f)" % emerge)
		paused = false
		await wait_state(second, S_APPROACH, 400)
		paused = true
		check(String(second.call("get_phase_text")) == ENRAGED_HINT and String(bosses.get_hud_state(arena.elapsed_time)
			.get("phase_text", "")) == ENRAGED_HINT and LocText.source(ENRAGED_HINT) == "ENRAGED - faster, and it shakes the ground", "HUD hint names the escalation while it walks")
		check(int(bosses.get_hud_state(arena.elapsed_time).get("stage", 0)) == 2, "HUD shows STAGE 2")
	kill(second)
	check(int(arena.boss_kills) == 2 and is_equal_approx(schedule.next_event_time, 1200.0), "next regular slot 1200 (900 reserved)")
	check((bosses.get("_owned_hazard_ids") as Array).is_empty(), "the director forgets the dead boss's ids")
	arena.advance_frame(0.1)
	arena.elapsed_time = 899.9
	arena.advance_frame(0.15)
	check(bosses.is_hunter_event_active() and int(bosses.current_stage) == 3, "900 s: the Gravebound Pursuer (third event)")
	bosses.advance(10.0, arena.elapsed_time)
	await frames(1)
	var hunter: Node3D = bosses.get_boss()
	check(hunter != null and bosses.is_hunter_boss(hunter) and not bool(hunter.call("is_escalated")),
		"the Pursuer never escalates")
	if hunter != null:
		check(is_equal_approx(boss_speeds(hunter).x, 3.2) and not pattern_ids(hunter).has(&"boss_quake"),
			"the Pursuer keeps 3.2 m/s and its own three moves")
		check(owned_ids(hunter) == [&"pursuer_cleave", &"pursuer_furrow", &"pursuer_ring"], "the Pursuer keeps its own ids")
		check(is_equal_approx(float(hunter.get("max_health")), 90000.0), "the Pursuer keeps 90000 HP")
	kill(hunter)
	arena.advance_frame(0.1)
	check(is_equal_approx(schedule.next_event_time, 1200.0), "after the hunter: 1200")
	arena.elapsed_time = 1199.9
	arena.advance_frame(0.2)
	check(bosses.is_event_active() and int(bosses.current_stage) == 4 and not bosses.is_hunter_event_active(),
		"1200 s: the regular Abomination again (stage 4)")
	bosses.advance(10.0, arena.elapsed_time)
	await frames(1)
	var fourth: Node3D = bosses.get_boss()
	check(fourth != null and bool(fourth.call("is_escalated")), "stage 4 is escalated too")
	if fourth != null:
		check(boss_speeds(fourth).is_equal_approx(Vector2(2.8 * 1.15, 5.0 * 1.15)),
			"stage 4: the SAME 3.22 / 5.75 m/s (no per-stage compounding)")
		check(pattern_ids(fourth).count(&"boss_quake") == 1 and pattern_ids(fourth).size() == 3, "exactly one quake pattern")
		check(is_equal_approx(float(fourth.get("max_health")), 18000.0 * 2.8), "stage 4 health x2.8 exactly as shipped")
	check(is_equal_approx(shared_definition.approach_speed, 2.8) and shared_definition.patterns.size() == 2
		and is_equal_approx((bosses.get("boss") as BossDefinition).approach_speed, 2.8),
		"the shared and the director's Abomination definitions are untouched")
	check(shared_escalation.snapshot() == escalation_before and is_equal_approx(tune.speed_multiplier, 1.15),
		"the shared escalation resource is untouched")
	check(schedule.start_history.size() == 4, "exactly four events, as shipped")
	paused = false


# --------------------------------------------------------------- survival --

func _test_survival() -> void:
	begin("survival")
	fresh_profile()
	var arena: Node = await make_arena(0, 1)
	var bosses: Node3D = arena.bosses
	check(bool(arena.is_survival) and is_equal_approx(bosses.schedule.next_event_time, 300.0), "Timed Survival: the finale at 5:00")
	paused = true
	arena.elapsed_time = 299.95
	arena.advance_frame(0.1)
	bosses.advance(10.0, arena.elapsed_time)
	await frames(1)
	var finale: Node3D = bosses.get_boss()
	check(finale != null and int(bosses.current_stage) == 1 and not bool(finale.call("is_escalated")),
		"the 5:00 finale is the plain stage-1 Abomination")
	if finale != null:
		check(boss_speeds(finale).is_equal_approx(Vector2(2.8, 5.0)) and pattern_ids(finale).size() == 2,
			"finale: 2.8 / 5.0 m/s, charge + slam")
		# A LOST finale (only a bug or a test) retries as the schedule's stage 2.
		finale.get_parent().remove_child(finale)
		finale.queue_free()
	arena.advance_frame(0.05)
	check(not bosses.is_event_active(), "the lost finale ends the event")
	arena.advance_frame(5.1)
	check(bosses.is_event_active() and int(bosses.current_stage) == 2, "Survival retries the finale as stage 2")
	bosses.advance(10.0, arena.elapsed_time)
	await frames(1)
	var retry: Node3D = bosses.get_boss()
	check(retry != null and bool(retry.get("escalation_decided")) and not bool(retry.call("is_escalated")),
		"even a stage-2 Survival retry stays PLAIN (Endless regular events only)")
	if retry != null:
		check(boss_speeds(retry).is_equal_approx(Vector2(2.8, 5.0)) and not pattern_ids(retry).has(&"boss_quake")
			and owned_ids(retry).is_empty(), "retry: shipped speeds, no quake, no owned id")
	paused = false


# --------------------------------------------------------------- identity --

func _instance_boss(boss_path: String) -> Node3D:
	var definition := load(boss_path) as BossDefinition
	var node := definition.enemy.scene.instantiate() as Node3D
	node.set("definition", definition.enemy)
	return node


func _test_identity() -> void:
	begin("identity")
	var abomination := load(ABOMINATION_BOSS) as BossDefinition
	var saint_definition := load(SAINT_BOSS) as BossDefinition
	var pursuer_definition := load(PURSUER_BOSS) as BossDefinition
	for stage in [2, 5, 20]:
		var saint := _instance_boss(SAINT_BOSS)
		saint.call("configure_boss", saint_definition, stage)
		var speeds := boss_speeds(saint)
		var patterns := pattern_ids(saint)
		check(not bool(saint.call("configure_stage_escalation", true)) and not bool(saint.call("is_escalated")),
			"the Thirsting Saint at stage %d (regular!) never escalates" % stage)
		check(boss_speeds(saint) == speeds and pattern_ids(saint) == patterns and owned_ids(saint).is_empty(),
			"the Saint at stage %d keeps its speeds, moves and no quake id" % stage)
		saint.free()
		var pursuer := _instance_boss(PURSUER_BOSS)
		pursuer.call("configure_boss", pursuer_definition, stage)
		speeds = boss_speeds(pursuer)
		patterns = pattern_ids(pursuer)
		check(not bool(pursuer.call("configure_stage_escalation", true)) and boss_speeds(pursuer) == speeds
			and pattern_ids(pursuer) == patterns and not patterns.has(&"boss_quake"),
			"the Gravebound Pursuer at stage %d never escalates" % stage)
		pursuer.free()
	# A Pursuer node handed the ABOMINATION data is still refused (script identity).
	var disguised := _instance_boss(PURSUER_BOSS)
	disguised.call("configure_boss", abomination, 5)
	check(not bool(disguised.call("configure_stage_escalation", true)), "a subclass with the Abomination's data is refused")
	disguised.free()
	# An Abomination node handed the Saint's data is refused (id identity).
	var wrong_data := _instance_boss(ABOMINATION_BOSS)
	wrong_data.call("configure_boss", saint_definition, 5)
	check(not bool(wrong_data.call("configure_stage_escalation", true)), "the Abomination script with another boss's data is refused")
	wrong_data.free()
	var plain := _instance_boss(ABOMINATION_BOSS)
	plain.call("configure_boss", abomination, 1)
	check(not bool(plain.call("configure_stage_escalation", true)), "the Abomination at stage 1 stays plain")
	plain.free()
	var optional := _instance_boss(ABOMINATION_BOSS)
	optional.call("configure_boss", abomination, 5)
	check(not bool(optional.call("configure_stage_escalation", false)), "a non-regular event (optional/hunter/Survival) stays plain")
	optional.free()
	var real := _instance_boss(ABOMINATION_BOSS)
	real.call("configure_boss", abomination, 5)
	check(bool(real.call("configure_stage_escalation", true)) and bool(real.call("is_escalated")),
		"the Abomination at regular stage 5 escalates")
	var once := boss_speeds(real)
	check(bool(real.call("configure_stage_escalation", true)) and boss_speeds(real) == once and pattern_ids(real).size() == 3,
		"a second call only reports the decision (no double scaling, no second quake)")
	real.free()
	var late := _instance_boss(ABOMINATION_BOSS)
	late.call("configure_boss", abomination, 2)
	root.add_child(late)
	check(not bool(late.call("configure_stage_escalation", true)) and is_equal_approx(boss_speeds(late).x, 2.8),
		"inside the tree the decision is refused (spawn setup only)")
	late.queue_free()
	await frames(1)
	check(is_equal_approx(abomination.approach_speed, 2.8) and abomination.patterns.size() == 2
		and is_equal_approx(pursuer_definition.approach_speed, 3.2), "no shared definition was touched")


# -------------------------------------------------------------- selection --

func _test_selection() -> void:
	begin("selection")
	fresh_profile()
	var arena: Node = await make_arena(0)
	var boss: Node3D = await escalated_ready(arena)
	check(boss != null, "fixture: an escalated boss")
	if boss == null:
		return
	boss.set_physics_process(false)
	(boss.get("behavior_rng") as RandomNumberGenerator).seed = 20261207
	var definition: BossDefinition = boss.get("boss")
	var distances := [3.0, 6.0, 6.5, 8.0, 9.5]
	var counts := {}
	var fits := {}
	var longest_run := 0
	var run := 0
	var last_id := &""
	var skip_run := 0
	var longest_skip := 0
	var decisions := 0
	for index in range(300):
		var distance := float(distances[index % distances.size()])
		var fitting: Array[StringName] = []
		for pattern in definition.patterns:
			if distance >= pattern.min_range and distance <= pattern.max_range:
				fitting.append(pattern.id)
				fits[pattern.id] = int(fits.get(pattern.id, 0)) + 1
		# The anti-repeat rule removes a quake that already ran twice in a row;
		# such a decision is not a "skip" for the reliability rule.
		var quake_filtered := StringName(boss.get("last_pattern_id")) == &"boss_quake" and int(boss.get("pattern_streak")) >= 2
		var chosen: BossAttackPattern = boss.call("choose_pattern", distance)
		if chosen == null:
			continue
		decisions += 1
		# The exact streak bookkeeping of _start_windup (the anti-repeat input).
		if chosen.id == StringName(boss.get("last_pattern_id")):
			boss.set("pattern_streak", int(boss.get("pattern_streak")) + 1)
		else:
			boss.set("pattern_streak", 1)
			boss.set("last_pattern_id", chosen.id)
		counts[chosen.id] = int(counts.get(chosen.id, 0)) + 1
		run = run + 1 if chosen.id == last_id else 1
		last_id = chosen.id
		longest_run = maxi(longest_run, run)
		if chosen.id == &"boss_quake":
			skip_run = 0
		elif fitting.has(&"boss_quake") and not quake_filtered:
			skip_run += 1
		longest_skip = maxi(longest_skip, skip_run)
	print("info: selection decisions=%d counts=%s fits=%s forced=%d" % [decisions, str(counts), str(fits),
		int(boss.get("quakes_forced_by_skip"))])
	check(decisions == 300, "every decision found a fitting move")
	check(longest_run <= 2, "never three of the same move in a row (longest %d)" % longest_run)
	check(longest_skip <= 2, "the quake never loses more than two fitting decisions in a row (%d)" % longest_skip)
	var quake_share := float(counts.get(&"boss_quake", 0)) / float(maxi(decisions, 1))
	check(quake_share >= 0.25, "the quake is reliably chosen (%.0f%%)" % (quake_share * 100.0))
	var charge_share := float(counts.get(&"boss_charge", 0)) / float(maxi(int(fits.get(&"boss_charge", 0)), 1))
	var slam_share := float(counts.get(&"boss_slam", 0)) / float(maxi(int(fits.get(&"boss_slam", 0)), 1))
	check(charge_share >= 0.15, "the charge stays meaningful where it fits (%.0f%%)" % (charge_share * 100.0))
	check(slam_share >= 0.15, "the slam stays meaningful where it fits (%.0f%%)" % (slam_share * 100.0))
	check(quake_share <= 0.7, "the quake does not crowd out the others (%.0f%%)" % (quake_share * 100.0))
	# Beyond the quake's range only the charge fits: the rule stays silent.
	var far: BossAttackPattern = boss.call("choose_pattern", 12.0)
	check(far != null and far.id == &"boss_charge", "at 12 m only the charge fits")
	# The real state machine: a 45 s fight with the player kept at 6.5 m.
	boss.set("last_pattern_id", &"")
	boss.set("pattern_streak", 0)
	boss.set("quake_skips", 0)
	boss.set_physics_process(true)
	boss.set("screen_check_override", 1)
	var sequence: Array[StringName] = []
	var previous_state := int(boss.get("state"))
	var steps := 45 * Engine.physics_ticks_per_second
	for step in range(steps):
		if not is_instance_valid(boss):
			break
		var state := int(boss.get("state"))
		if state == S_APPROACH:
			var toward: Vector3 = arena.player.global_position - boss.global_position
			toward.y = 0.0
			if toward.length_squared() < 0.01:
				toward = Vector3(1.0, 0.0, 0.0)
			arena.player.global_position = boss.global_position + toward.normalized() * 6.5
		if state == S_WINDUP and previous_state != S_WINDUP and boss.get("active_pattern") != null:
			sequence.append((boss.get("active_pattern") as BossAttackPattern).id)
		previous_state = state
		await physics_frame
	print("info: selection fight sequence=%s" % str(sequence))
	var fight_run := 0
	var fight_longest := 0
	var fight_last := &""
	for id in sequence:
		fight_run = fight_run + 1 if id == fight_last else 1
		fight_last = id
		fight_longest = maxi(fight_longest, fight_run)
	check(sequence.size() >= 5, "the real fight performs several attacks (%d)" % sequence.size())
	check(sequence.has(&"boss_quake"), "the Grave Quake is seen in a real 45 s stage-2 fight")
	check(fight_longest <= 2, "no third repeat in the real fight")
	var kinds := {}
	for id in sequence:
		kinds[id] = true
	check(kinds.size() >= 2, "the real fight mixes moves (%d kinds)" % kinds.size())
	check(int((boss.get("attacks_by_id") as Dictionary).get(&"boss_quake", 0)) >= 1, "the quake reached its ATTACK state")


# ------------------------------------------------------------------ quake --

func _test_quake() -> void:
	begin("quake")
	fresh_profile()
	var arena: Node = await make_arena(0)
	var boss: Node3D = await escalated_ready(arena)
	check(boss != null, "fixture: an escalated boss in APPROACH")
	if boss == null:
		return
	var tune: AbominationEscalation = boss.get("escalation_tune")
	var tell_before := sfx_count(TELL)
	var strikes_before := sfx_count(STRIKE)
	var cues_before: int = arena.hazards.activation_cues
	var started: bool = await force_quake(arena, boss, 8.0)
	check(started, "the real decision starts a Grave Quake")
	if not started:
		return
	check(is_equal_approx(float(boss.get("windup_seconds")), 1.4) and is_equal_approx(float(boss.get("last_windup_seconds")), 1.4),
		"the windup IS the 1.4 s first-band warning")
	check(String(boss.call("get_phase_text")) == QUAKE_HINT and String(arena.bosses.get_hud_state(arena.elapsed_time)
		.get("phase_text", "")) == QUAKE_HINT and LocText.source(QUAKE_HINT) == "GRAVE QUAKE - walk out through the gaps", "the HUD names the Grave Quake")
	var glow: Dictionary = boss.call("_base_glow")
	check(Color(glow.get("color", Color.BLACK)).is_equal_approx(tune.quake_glow), "the tell glows ash-green, not the orange slam glow")
	var shapes: Array = boss.call("get_quake_shapes")
	var center: Vector3 = boss.get("quake_center")
	var axis: float = boss.get("quake_gap_bearing")
	var aim: Vector3 = boss.get("aim_direction")
	var planted_at := boss.global_position
	check(shapes.size() == 6, "six planned pieces")
	check(flat_distance(center, boss.global_position) < 0.01, "the centre is the planted boss (snapshot)")
	check(absf(wrapf(axis - atan2(aim.z, aim.x), -PI, PI)) < 0.001, "the gap axis is the snapshotted player bearing")
	var snapshots: Array = []
	for shape_value: Variant in shapes:
		snapshots.append((shape_value as HazardShape).snapshot())
	await frames(1)
	var nodes := quake_nodes(arena)
	check(nodes.size() == 6, "every piece is a live HazardField hazard (%d)" % nodes.size())
	var nodes_ok := true
	var struck := 0
	var warnings_ok := true
	for node in nodes:
		var shape: HazardShape = node.get("shape")
		var definition: HazardDefinition = node.get("definition")
		var matched := false
		for snapshot_value: Variant in snapshots:
			var expected: Dictionary = snapshot_value
			if shape != null and is_equal_approx(shape.start_angle, float(expected["start_angle"])) \
					and is_equal_approx(shape.inner_radius, float(expected["inner_radius"])):
				matched = true
		if not matched or not is_zero_approx(definition.contact_margin) or definition.cap_priority != 2:
			nodes_ok = false
		if absf(definition.warning_seconds - (1.4 + shape.extra_warning)) > 0.001 or absf(definition.active_seconds - 0.35) > 0.001:
			warnings_ok = false
		if definition.activation_sound == STRIKE:
			struck += 1
		elif definition.activation_sound != &"":
			nodes_ok = false
	check(nodes_ok, "the hazards ARE the planned pieces (drawn edge == hurt edge, priority 2)")
	check(warnings_ok, "each band: warning 1.4 s + its stagger, ACTIVE 0.35 s (per-piece override)")
	check(struck == 3, "exactly one strike cue per ring (%d)" % struck)
	check(int(boss.get("quake_tell_cues")) == 1 and sfx_count(TELL) - tell_before == 1, "ONE tell cue reached GameAudio")
	var harmless := true
	for node in nodes:
		if bool(node.call("can_infect")):
			harmless = false
	check(harmless, "harmless during the warning")
	check(arena.hazards.get_child_count() <= 12, "the HazardField node cap holds")
	# Snapshot: moving the player changes nothing.
	arena.player.global_position += Vector3(4.0, 0.0, -3.0)
	await physics(3)
	var unchanged := true
	var after: Array = boss.call("get_quake_shapes")
	for index in range(mini(after.size(), snapshots.size())):
		if (after[index] as HazardShape).snapshot() != snapshots[index]:
			unchanged = false
	check(unchanged and is_equal_approx(float(boss.get("quake_gap_bearing")), axis), "no homing / re-aim after commitment")
	# Late in the tell (>= 0.8 s of the 1.4 s windup) the clubs are high.
	for frame in range(60):
		if int(boss.get("state")) != S_WINDUP or float(boss.get("state_time")) >= 0.8:
			break
		await physics_frame
	var sprite: Sprite3D = boss.visual_binding.model.get_node("Body")
	check(int(boss.get("state")) == S_WINDUP and sprite.frame_coords.y >= 8 and sprite.frame_coords.x in [25, 26],
		"the clubs are hauled up during the tell")
	# The timeline on the field's own clocks.
	var max_rings := 0
	var order: Array[int] = []
	var band_hits := 0
	var gap_clear := 0
	var planted := true
	var unresolved_at_recovery := true
	var seen_recovery := false
	var max_beat := -1
	var y: float = arena.player.global_position.y
	for frame in range(400):
		var state := int(boss.get("state"))
		if state == S_WINDUP or state == S_ATTACK:
			if flat_distance(boss.global_position, planted_at) > 0.01:
				planted = false
			max_beat = maxi(max_beat, int(boss.get("quake_pound_beat")))
		if state == S_RECOVERY and not seen_recovery:
			seen_recovery = true
			unresolved_at_recovery = bool(arena.hazards.has_unresolved_kind(QUAKE_ID))
			break
		var active := {}
		for node in quake_nodes(arena):
			if bool(node.call("can_infect")):
				active[ring_of(node, tune)] = true
		max_rings = maxi(max_rings, active.size())
		for ring: int in active:
			if not order.has(ring):
				order.append(ring)
				var radius := float(tune.quake_radii[ring])
				var side := Vector3(center.x, y, center.z) + Vector3(cos(axis + PI * 0.5), 0.0, sin(axis + PI * 0.5)) * radius
				var gap := Vector3(center.x, y, center.z) + Vector3(cos(axis), 0.0, sin(axis)) * radius
				var touched: Node3D = arena.hazards.find_touching(side)
				if touched != null and ring_of(touched, tune) == ring:
					band_hits += 1
				if arena.hazards.find_touching(gap) == null:
					gap_clear += 1
		await process_frame
	print("info: quake order=%s waits=%d" % [str(order), int(boss.get("quake_resolution_waits"))])
	check(order == [0, 1, 2], "the rings burst outwards in order (%s)" % str(order))
	check(max_rings == 1, "never two bands active at once")
	check(band_hits == 3, "the contact poll finds each ACTIVE band off the axis (%d / 3)" % band_hits)
	check(gap_clear == 3, "each ring's gap is clear while it is active (%d / 3)" % gap_clear)
	check(planted, "the body stays planted through windup and attack")
	check(max_beat == 2, "it pounds once per ring beat (last beat %d)" % max_beat)
	check(seen_recovery and not unresolved_at_recovery, "RECOVERY only after the field resolved every band")
	check(int(arena.hazards.activation_cues) - cues_before == 6, "six activations, routed through the field")
	var strikes := sfx_count(STRIKE) - strikes_before
	check(strikes >= 1 and strikes <= 3, "at most one strike voice per ring (%d)" % strikes)
	check(int((boss.get("attacks_by_id") as Dictionary).get(&"boss_quake", 0)) == 1, "the attack was counted once")
	var recovery_frames := 0
	while is_instance_valid(boss) and int(boss.get("state")) == S_RECOVERY and recovery_frames < 400:
		recovery_frames += 1
		await physics_frame
	var expected_recovery := 1.2 * float(boss.get("recovery_scale"))
	check(float(recovery_frames) / float(Engine.physics_ticks_per_second) >= expected_recovery - 0.05,
		"the punish window keeps the shipped recovery scaling (%d frames)" % recovery_frames)
	# No attack may START while a quake piece is unresolved (the field's clock).
	await wait_state(boss, S_APPROACH, 300)
	var probe := HazardShape.arc(Vector2(boss.global_position.x + 40.0, boss.global_position.z), 2.5, 3.5, 0.0, 1.0)
	probe.active_override = 0.35
	arena.hazards.request_hazard(boss.get("quake_hazard_quiet"), probe.anchor3(), boss.get_instance_id(), probe)
	arena.hazards.flush_now()
	boss.set("cooldown_remaining", 0.0)
	boss.set("visible_time", 5.0)
	check(not bool(boss.call("can_start_attack", 6.0)), "a live quake piece blocks the next attack")
	arena.hazards.evict_kind(QUAKE_ID)
	check(bool(boss.call("can_start_attack", 6.0)), "once resolved, the next attack may start")
	boss.set("cooldown_remaining", 0.5)
	# A stuck field (query always unresolved) releases after the grace.
	await wait_state(boss, S_APPROACH, 300)
	started = await force_quake(arena, boss, 8.0)
	boss.set("quake_resolution_query", func(_id: StringName) -> bool: return true)
	await wait_state(boss, S_ATTACK, 200)
	var held := 0
	while is_instance_valid(boss) and int(boss.get("state")) == S_ATTACK and held < 600:
		held += 1
		await physics_frame
	var held_seconds := float(held) / float(Engine.physics_ticks_per_second)
	check(started and int(boss.get("state")) == S_RECOVERY and int(boss.get("quake_grace_expiries")) == 1,
		"a stuck field never locks the fight: one grace expiry")
	check(held_seconds >= tune.attack_hold_seconds() + tune.quake_resolve_grace_seconds - 0.1
		and held_seconds <= tune.attack_hold_seconds() + tune.quake_resolve_grace_seconds + 0.2,
		"bounded wait: %.2f s (hold + grace)" % held_seconds)
	boss.set("quake_resolution_query", Callable(arena.hazards, "has_unresolved_kind").bind(boss.get_instance_id()))
	# A fresh encounter isolates rejection from the separate anti-repeat rule.
	fresh_profile()
	arena = await make_arena(0)
	boss = await escalated_ready(arena)
	check(boss != null, "rejection fixture: a fresh escalated boss")
	if boss == null:
		return
	arena.hazards.accepting = false
	var rejected_before: int = arena.hazards.requests_rejected
	var waits_before: int = boss.get("quake_resolution_waits")
	started = await force_quake(arena, boss, 8.0)
	await wait_state(boss, S_RECOVERY, 400)
	check(started and int(arena.hazards.requests_rejected) - rejected_before == 6 and quake_nodes(arena).is_empty(),
		"a closed field rejects all six pieces")
	check(int(boss.get("state")) == S_RECOVERY and int(boss.get("quake_resolution_waits")) == waits_before,
		"rejected pieces never hold the boss (no waits)")
	arena.hazards.accepting = true


# -------------------------------------------------------------- corridors --

func _test_corridors() -> void:
	begin("corridors")
	for character in range(3):
		fresh_profile()
		var arena: Node = await make_arena(character)
		var boss: Node3D = await escalated_ready(arena)
		check(boss != null, "character %d: an escalated boss" % character)
		if boss == null:
			continue
		var tune: AbominationEscalation = boss.get("escalation_tune")
		# Aim the snapshot along a corridor free of random cacti.
		var corridor := clear_direction(arena, boss.global_position)
		arena.player.global_position = Vector3(boss.global_position.x, arena.player.global_position.y, boss.global_position.z) \
			+ corridor * 8.0
		var started: bool = await force_quake(arena, boss, 8.0)
		if not started:
			check(false, "character %d: the quake started" % character)
			continue
		var center: Vector3 = boss.get("quake_center")
		var axis: float = boss.get("quake_gap_bearing")
		var walk := Vector3(cos(axis), 0.0, sin(axis))
		var origin := Vector3(center.x, arena.player.global_position.y, center.z)
		if not path_clear(arena, origin, walk, 1.8, 11.0):
			walk = -walk
		# Stand right next to the boss inside the first ring, on the corridor.
		arena.player.global_position = origin + walk * 2.0
		var first_active := false
		for frame in range(240):
			for node in quake_nodes(arena):
				if bool(node.call("can_infect")) and ring_of(node, tune) == 0:
					first_active = true
			if first_active:
				break
			await process_frame
		check(first_active, "character %d: ring 1 is ACTIVE when the walk starts" % character)
		var speed: float = arena.player.get_walk_speed()
		arena.run_state.immunity_remaining = 0.0
		arena.run_state.cures = 0
		var hits_before: int = arena.run_state.hits_taken
		var dash_before: float = arena.player.dash_cooldown_remaining
		var touched := false
		var crossed := {}
		var distance := 0.0
		press_direction(walk)
		for step in range(ceili(3.0 * float(Engine.physics_ticks_per_second))):
			await physics_frame
			var position: Vector3 = arena.player.global_position
			distance = flat_distance(position, center)
			for node in quake_nodes(arena):
				if bool(node.call("can_infect")):
					if bool(node.call("contains_point", position)):
						touched = true
					var shape: HazardShape = node.get("shape")
					if distance >= shape.inner_radius and distance <= shape.outer_radius:
						crossed[ring_of(node, tune)] = true
			if distance > 10.4:
				break
		_release_moves()
		print("info: corridor character=%d speed=%.2f end=%.2f crossed=%s" % [character, speed, distance, str(crossed.keys())])
		check(not touched and int(arena.run_state.hits_taken) == hits_before,
			"character %d: walked out through the gaps without a hit (no immunity)" % character)
		check(distance >= 9.6, "character %d: out of the outer ring (%.2f m)" % [character, distance])
		check(crossed.size() >= 1, "character %d: passed a ring WHILE it was active" % character)
		check(is_equal_approx(float(arena.player.dash_cooldown_remaining), dash_before), "character %d: no Sand Step used" % character)
		arena.run_state.immunity_remaining = 1.0e6


# --------------------------------------------------------------- wall clip --

func _test_wall_clip() -> void:
	begin("wall_clip")
	fresh_profile()
	var arena: Node = await make_arena(0)
	var boss: Node3D = await escalated_ready(arena)
	check(boss != null, "fixture: an escalated boss")
	if boss == null:
		return
	var heading: Vector3 = arena.player.global_position - boss.global_position
	heading.y = 0.0
	heading = heading.normalized() if heading.length_squared() > 0.01 else Vector3(1.0, 0.0, 0.0)
	# A room whose wall stands 7 m BEHIND the boss (away from the player).
	var wall := boss.global_position - heading * 7.0
	var room := Rect2(Vector2(boss.global_position.x - 40.0, boss.global_position.z - 40.0), Vector2(80.0, 80.0))
	if absf(heading.x) >= absf(heading.z):
		if heading.x > 0.0:
			room.size.x = room.end.x - wall.x
			room.position.x = wall.x
		else:
			room.size.x = wall.x - room.position.x
	else:
		if heading.z > 0.0:
			room.size.y = room.end.y - wall.z
			room.position.y = wall.z
		else:
			room.size.y = wall.z - room.position.y
	# Through the director's real area path (it forwards to the live boss).
	arena.bosses.set_area_context(&"cistern_ambience", room, &"cistern")
	check(Rect2(boss.get("arena_bounds")) == room, "the director passes the room to the live boss")
	var started: bool = await force_quake(arena, boss, 6.0)
	check(started, "a quake starts in the bounded room")
	await frames(1)
	var nodes := quake_nodes(arena)
	var clip_ok := nodes.size() == 6
	var beyond_free := true
	var center: Vector3 = boss.get("quake_center")
	for node in nodes:
		if (node.get("shape") as HazardShape).clip != room:
			clip_ok = false
	for spoke in range(36):
		var angle := TAU * float(spoke) / 36.0
		for radius in [8.6, 9.0, 9.4, 6.0]:
			var point := center + Vector3(cos(angle), 0.0, sin(angle)) * float(radius)
			if not AreaBounds.contains(room, point):
				for node in nodes:
					if bool(node.call("contains_point", point)):
						beyond_free = false
	check(clip_ok, "all six pieces carry the room's walls")
	check(beyond_free, "nothing beyond the wall can hurt")
	var inside := 0
	for node in nodes:
		var shape: HazardShape = node.get("shape")
		var probe := Vector2(center.x, center.z) + Vector2(cos(shape.start_angle + shape.sweep * 0.5),
			sin(shape.start_angle + shape.sweep * 0.5)) * (shape.inner_radius + 0.5)
		if AreaBounds.contains(room, Vector3(probe.x, 0.0, probe.y)) and shape.contains_xz(probe):
			inside += 1
	check(inside >= 3, "inside the room the bands still hurt (%d arcs)" % inside)
	check(arena.travel_block_reason() == AreaTravelModel.BLOCK_BOSS, "travel stays blocked during the fight")
	arena.bosses.set_area_context(arena.areas.get_music_cue(), arena.areas.get_bounds(), arena.areas.get_current_id())


# ---------------------------------------------------------------- cleanup --

func _test_cleanup() -> void:
	begin("cleanup")
	fresh_profile()
	var arena: Node = await make_arena(0)
	var boss: Node3D = await escalated_ready(arena)
	check(boss != null, "fixture: an escalated boss")
	if boss == null:
		return
	var foreign := HazardDefinition.new()
	foreign.id = &"test_foreign_puddle"
	foreign.active_seconds = 20.0
	foreign.warning_seconds = 0.5
	arena.hazards.request_hazard(foreign, arena.player.global_position + Vector3(14.0, 0.0, 14.0))
	var other_owner := HazardDefinition.new()
	other_owner.id = &"pursuer_ring"
	other_owner.warning_seconds = 3.0
	other_owner.active_seconds = 20.0
	arena.hazards.request_hazard(other_owner, arena.player.global_position + Vector3(-14.0, 0.0, 14.0))
	var started: bool = await force_quake(arena, boss, 8.0)
	await frames(1)
	check(started and quake_nodes(arena).size() == 6, "a quake is marked")
	kill(boss)
	await frames(2)
	check(quake_nodes(arena).is_empty(), "death evicts every quake band at once")
	check(hazards_of(arena, &"test_foreign_puddle").size() == 1, "an ordinary hazard is untouched")
	check(hazards_of(arena, &"pursuer_ring").size() == 1, "another owner's id is untouched")
	check((arena.bosses.get("_owned_hazard_ids") as Array).is_empty(), "the director forgets the ids")
	check(int(arena.flow.state) == RunFlow.State.PLAYING and not arena.bosses.is_event_active(), "Endless continues")
	# Lost actor mid-quake.
	fresh_profile()
	arena = await make_arena(0)
	boss = await escalated_ready(arena)
	if boss != null:
		started = await force_quake(arena, boss, 8.0)
		await frames(1)
		var marked := quake_nodes(arena).size()
		var kills: int = arena.kill_count
		boss.get_parent().remove_child(boss)
		boss.queue_free()
		paused = true
		arena.advance_frame(0.05)
		check(marked == 6 and quake_nodes(arena).is_empty(), "a lost actor's bands are evicted")
		check(int(arena.bosses.bosses_lost) == 1 and not arena.bosses.is_event_active() and int(arena.kill_count) == kills,
			"no kill, the event ends as lost")
		check((arena.bosses.get("_owned_hazard_ids") as Array).is_empty(), "the lost actor's ids are settled")
		paused = false
	# Result mid-quake.
	fresh_profile()
	arena = await make_arena(0)
	boss = await escalated_ready(arena)
	if boss != null:
		arena.hazards.request_hazard(foreign, arena.player.global_position + Vector3(14.0, 0.0, -14.0))
		started = await force_quake(arena, boss, 8.0)
		await frames(1)
		var marked := quake_nodes(arena).size()
		arena.finish_run(false, &"hit")
		await frames(3)
		check(marked == 6 and quake_nodes(arena).is_empty(), "a result evicts its pending bands")
		check(hazards_of(arena, &"test_foreign_puddle").size() == 1, "the result leaves other hazards alone")
	paused = false
	# A stage-1 Abomination declares nothing: its death never touches a quake id.
	fresh_profile()
	arena = await make_arena(0)
	var plain: Node3D = await spawn_regular_stage(arena, 1)
	check(plain != null and owned_ids(plain).is_empty(), "stage 1 declares no id")
	if plain != null:
		var planted := HazardShape.arc(Vector2(arena.player.global_position.x + 20.0, arena.player.global_position.z), 2.5, 3.5, 0.0, 1.0)
		var recipe := HazardDefinition.new()
		recipe.id = QUAKE_ID
		recipe.warning_seconds = 3.0
		recipe.active_seconds = 10.0
		arena.hazards.request_hazard(recipe, planted.anchor3(), 0, planted)
		arena.hazards.flush_now()
		kill(plain)
		await frames(2)
		check(quake_nodes(arena).size() == 1, "a plain boss's death evicts only its own slam/pulse ids")



# Actor ownership is separate from kind: a second source may use the same id.
# Test pending/live pieces and retain the captured identity after actor loss.
func _test_source_ownership() -> void:
	begin("ownership")
	for scenario: StringName in [&"pending_death", &"live_death", &"lost", &"result"]:
		fresh_profile()
		var arena: Node = await make_arena(0)
		var boss: Node3D = await escalated_ready(arena)
		check(boss != null, "%s: real stage-2 actor" % scenario)
		if boss == null:
			continue
		boss.set_physics_process(false)
		arena.hazards.clear_all()
		await frames(2)
		var owner_id := boss.get_instance_id()
		var foreign_id := owner_id + 1000000000
		var definition: HazardDefinition = boss.get("quake_hazard_quiet")
		var own := HazardShape.arc(Vector2(50.0, 50.0), 2.5, 3.5, 0.0, 1.0)
		var other := HazardShape.arc(Vector2(60.0, 50.0), 2.5, 3.5, 0.0, 1.0)
		arena.hazards.request_hazard(definition, own.anchor3(), owner_id, own)
		arena.hazards.request_hazard(definition, other.anchor3(), foreign_id, other)
		check(int(arena.hazards.pending_count()) == 2, "%s: both sources queued" % scenario)
		check(bool(arena.hazards.has_unresolved_kind(QUAKE_ID, owner_id)), "%s: own pending piece found" % scenario)
		check(bool(arena.hazards.has_unresolved_kind(QUAKE_ID, foreign_id)), "%s: foreign pending piece found" % scenario)
		check(not bool(arena.hazards.has_unresolved_kind(QUAKE_ID, owner_id + 42)), "%s: no fabricated source match" % scenario)
		if scenario != &"pending_death":
			arena.hazards.flush_now()
			check(arena.hazards.live_hazards().size() == 2, "%s: two live pieces" % scenario)
			check(bool(arena.hazards.has_unresolved_kind(QUAKE_ID, owner_id)), "%s: own identity survives flush" % scenario)
			check(bool(arena.hazards.has_unresolved_kind(QUAKE_ID, foreign_id)), "%s: foreign identity survives flush" % scenario)
		match scenario:
			&"pending_death", &"live_death":
				kill(boss)
			&"lost":
				boss.queue_free()
				await frames(4)
			&"result":
				arena.finish_run(false, &"hit")
		check(not bool(arena.hazards.has_unresolved_kind(QUAKE_ID, owner_id)), "%s: only own pieces settled" % scenario)
		check(bool(arena.hazards.has_unresolved_kind(QUAKE_ID, foreign_id)), "%s: same-kind foreign source survives" % scenario)
		arena.hazards.flush_now()
		check(bool(arena.hazards.has_unresolved_kind(QUAKE_ID)), "%s: legacy unscoped query sees retained source" % scenario)
		check(int(arena.hazards.evict_kind(QUAKE_ID)) == 1, "%s: legacy whole-kind eviction still works" % scenario)
		check(not bool(arena.hazards.has_unresolved_kind(QUAKE_ID)), "%s: legacy eviction settles all remaining pieces" % scenario)
		paused = false


# ------------------------------------------------------------------- flow --

func _test_flow() -> void:
	begin("flow")
	fresh_profile()
	var arena: Node = await make_arena(0)
	var boss: Node3D = await escalated_ready(arena)
	check(boss != null, "fixture: an escalated boss")
	if boss == null:
		return
	var started: bool = await force_quake(arena, boss, 8.0)
	await frames(1)
	var pieces := quake_nodes(arena)
	check(started and pieces.size() == 6, "a quake is marked")
	check(arena.travel_block_reason() == AreaTravelModel.BLOCK_BOSS, "travel is blocked while it fights")
	var boss_time: float = boss.get("state_time")
	var piece_time := float(pieces[0].get("phase_time")) if not pieces.is_empty() else -1.0
	arena.toggle_pause()
	await frames(20)
	check(paused and is_equal_approx(boss_time, float(boss.get("state_time"))), "pause freezes the boss")
	check(not pieces.is_empty() and is_equal_approx(piece_time, float(pieces[0].get("phase_time"))), "pause freezes the bands")
	arena.toggle_pause()
	await frames(2)
	arena.run_state.grant_bonus_level()
	arena.check_level_up()
	await frames(3)
	check(int(arena.flow.state) == RunFlow.State.UPGRADE, "an upgrade choice opens mid-quake")
	boss_time = boss.get("state_time")
	piece_time = float(pieces[0].get("phase_time")) if not pieces.is_empty() and is_instance_valid(pieces[0]) else -1.0
	await frames(20)
	check(is_equal_approx(boss_time, float(boss.get("state_time"))), "the choice freezes the boss")
	check(not pieces.is_empty() and is_instance_valid(pieces[0]) and is_equal_approx(piece_time, float(pieces[0].get("phase_time"))),
		"the choice freezes the bands")
	arena.flow.request(RunFlow.State.PLAYING)
	arena.run_state.pending_level_ups = 0
	await frames(2)
	await wait_state(boss, S_ATTACK, 200)
	var resting := boss.global_position
	var ignored_before: int = boss.get("knockback_ignored")
	boss.call("apply_knockback", Vector3.LEFT, 60.0)
	check(int(boss.get("knockback_ignored")) == ignored_before + 1 and not bool(boss.call("accepts_body_shove")),
		"knockback and shoves are refused while it pounds")
	await physics(6)
	check(flat_distance(boss.global_position, resting) < 0.01, "the planted body never moves")
	await wait_state(boss, S_APPROACH, 400)
	# Off-screen gate.
	boss.set("screen_check_override", 0)
	boss.set("cooldown_remaining", 0.0)
	boss.set("quake_skips", 99)
	arena.player.global_position = boss.global_position + Vector3(0.0, 0.0, 7.0)
	await physics(30)
	check(int(boss.get("state")) == S_APPROACH and not bool(boss.call("can_start_attack", 7.0)), "off screen: no quake may start")
	boss.set("screen_check_override", 1)
	boss.set("cooldown_remaining", 3.0)
	# Relocation keeps the same bounded upgrade.
	var speeds := boss_speeds(boss)
	boss.call("_set_state", S_BURROW)
	await wait_state(boss, S_HIDDEN, 200)
	await frames(2)
	check(int(arena.bosses.phase) == 1 and bool(arena.bosses.warning_is_relocation) and float(arena.bosses.warning_total) >= 1.6,
		"relocation: a marked re-emerge warning >= 1.6 s")
	arena.bosses.advance(5.0, arena.elapsed_time)
	await physics(2)
	check(int(boss.get("state")) == S_EMERGE and flat_distance(boss.global_position, arena.player.global_position) >= 8.99,
		"the SAME boss re-emerges >= 9 m away")
	check(bool(boss.call("is_escalated")) and boss_speeds(boss) == speeds and pattern_ids(boss).count(&"boss_quake") == 1,
		"still the same single upgrade after relocation")
	check(int(arena.bosses.bosses_spawned) == 1, "never a second boss")


# ------------------------------------------------------------------ judge --

func _quake_piece_under_player(arena: Node, boss: Node3D) -> Node3D:
	# A REAL quake piece (the boss's own recipe) whose band lies under the
	# player, activated on the field's clock.
	var hero: Vector3 = arena.player.global_position
	var piece := HazardShape.arc(Vector2(hero.x - 6.0, hero.z), 5.5, 6.5, -0.3, 0.6)
	piece.style = HazardShape.Style.QUAKE
	piece.active_override = 0.35
	arena.hazards.request_hazard(boss.get("quake_hazard_quiet"), piece.anchor3(), 0, piece)
	arena.hazards.flush_now()
	arena.hazards.advance(1.41)
	return arena.hazards.find_touching(hero)


func _test_judge() -> void:
	begin("judge")
	fresh_profile()
	var arena: Node = await make_arena(1)
	var boss: Node3D = await escalated_ready(arena)
	check(boss != null, "fixture: an escalated boss")
	if boss == null:
		return
	boss.set_physics_process(false)
	arena.player.global_position = boss.global_position + Vector3(0.0, 0.0, 12.0)
	await physics(2)
	var under := _quake_piece_under_player(arena, boss)
	check(under != null and bool(under.call("can_infect")), "an ACTIVE quake band lies under the player")
	arena.run_state.cures = 1
	arena.run_state.immunity_remaining = 0.0
	var cures_used: int = arena.run_state.cures_used
	var hp_before: float = arena.run_state.hp
	var judged: bool = under != null and bool(arena.combat.judge_contact(under))
	# CHANGED CONTRACT (explicit hostile hit profiles, boss hazards):
	# OLD every quake hit was an infection hit (the carried Cure was used
	# first); NEW the quake band has its explicit profile abomination_grave_quake
	# = 40 HP, infects false: the hit lands, the Cure is KEPT, no infection.
	check(judged and int(arena.run_state.cures_used) == cures_used and int(arena.run_state.cures) == 1
		and is_equal_approx(float(arena.run_state.hp), hp_before - 40.0) and not arena.run_state.is_infected(),
		"a quake hit deals its explicit 40 HP and never infects (the carried Cure is kept)")
	arena.run_state.immunity_remaining = 1.0e6
	arena.hazards.evict_kind(QUAKE_ID)
	await frames(1)
	var dash_hazard := _quake_piece_under_player(arena, boss)
	arena.run_state.immunity_remaining = 0.0
	var hits_before: int = arena.run_state.hits_taken
	var dash_started: bool = arena.player.request_dash(Vector3.RIGHT)
	check(dash_started and arena.player.is_contact_protected() and dash_hazard != null,
		"the baseline Sand Step starts over an ACTIVE quake band")
	check(dash_hazard != null and not arena.combat.judge_contact(dash_hazard) and int(arena.run_state.hits_taken) == hits_before,
		"Sand Step refuses quake damage through the production judge")
	arena.run_state.immunity_remaining = 1.0e6
	check(arena.run_state.immunity_remaining > 0.0 and int(arena.run_state.hits_taken) == hits_before,
		"sustained immunity is untouched by the quake")


# ----------------------------------------------------------------- damage --

func _attack_with_weapon(arena: Node, boss: Node3D, distance: float, seconds: float) -> float:
	var hero: Node3D = arena.player
	hero.global_position = boss.global_position + Vector3(0.0, 0.0, distance)
	gi._on_pad_activity(4)
	var toward := boss.global_position - hero.global_position
	toward.y = 0.0
	hero.set("stick_aim_direction", toward.normalized())
	var before: float = boss.get("health")
	Input.action_press(&"shoot")
	await physics(int(seconds * float(Engine.physics_ticks_per_second)))
	Input.action_release(&"shoot")
	await physics(2)
	return before - float(boss.get("health"))


func _test_damage() -> void:
	begin("damage")
	var builds := {0: [&"quickdraw", &"heavy_rounds"], 2: [&"fast_pump", &"extra_pellets"], 1: [&"sharpened_edge", &"bleeding_edge"]}
	for character: int in builds:
		fresh_profile()
		var arena: Node = await make_arena(character)
		for skill: StringName in builds[character]:
			check(bool(arena.player.apply_upgrade(skill)), "character %d: required skill %s granted" % [character, skill])
		var boss: Node3D = await spawn_regular_stage(arena, 2)
		check(boss != null and bool(boss.call("is_escalated")), "character %d: an escalated boss" % character)
		if boss == null:
			continue
		await wait_state(boss, S_APPROACH, 400)
		boss.set_physics_process(false)
		var hits_before: int = arena.combat.direct_hits
		var dealt: float = await _attack_with_weapon(arena, boss, 3.0 if character == 1 else 6.0, 2.0)
		check(dealt > 0.0 and int(arena.combat.direct_hits) > hits_before,
			"character %d: the real weapon deals accepted damage (%.1f)" % [character, dealt])
		if character == 1:
			boss.set_physics_process(true)
			boss.set("screen_check_override", 0)
			await physics(90)
			check(float(boss.get("bleed_damage_taken")) > 0.0, "Bleeding Edge bleed ticks on the escalated boss (%.1f)"
				% float(boss.get("bleed_damage_taken")))
		check(is_equal_approx(float(boss.get("max_health")), 28800.0), "character %d: against the shipped stage-2 28800 HP" % character)
	for ultimate_id: StringName in Catalog.ids():
		fresh_profile()
		unlock_ultimate(ultimate_id)
		var index := 0
		if Catalog.character_of(ultimate_id) == &"desert_reaper":
			index = 1
		elif Catalog.character_of(ultimate_id) == &"scattergunner":
			index = 2
		var arena: Node = await make_arena(index, 0, ultimate_id)
		check(arena.ultimate_loadout == ultimate_id, "%s equipped" % ultimate_id)
		var boss: Node3D = await spawn_regular_stage(arena, 2)
		if boss == null:
			check(false, "%s: escalated boss spawned" % ultimate_id)
			continue
		await wait_state(boss, S_APPROACH, 400)
		boss.set_physics_process(false)
		arena.player.global_position = boss.global_position + Vector3(0.0, 0.0, 3.0 if index == 1 else 5.0)
		gi._on_pad_activity(4)
		arena.player.set("stick_aim_direction", Vector3(0.0, 0.0, -1.0))
		var controller: Node = arena.ultimates
		controller.charge.add_active_time(Catalog.CHARGE_SECONDS)
		var before: float = boss.get("health")
		var hits_before := int(controller.context.hits_dealt)
		var titan_before: int = int(arena.combat.titan_bonus_hits) + int(arena.combat.titan_only_hits)
		var activated: bool = controller.request_activation()
		var cross_stage := {}
		if ultimate_id == Catalog.CROSSFIRE:
			# Solo primary semantics first, then the real cross-line cluster; the
			# general measurement below starts AFTER the solo phase, so it counts
			# only what the boss takes as a cluster secondary.
			cross_stage = await _crossfire_stage(arena, boss, controller, activated)
			before = boss.get("health")
			hits_before = int(controller.context.hits_dealt)
		Input.action_press(&"shoot")
		await physics(2)
		if ultimate_id == Catalog.LAST_HARVEST:
			arena.run_state.immunity_remaining = 0.0
			var protected_before: int = arena.combat.ultimate_protected_contacts
			var touching := _quake_piece_under_player(arena, boss)
			var protected_now: bool = bool(arena.player.call("is_ultimate_protected"))
			if touching != null:
				arena.combat.judge_contact(touching)
			check(protected_now and touching != null and int(arena.combat.ultimate_protected_contacts) == protected_before + 1
				and int(arena.run_state.hits_taken) == 0, "Last Harvest's protection refuses a quake band through the same judge")
			arena.run_state.immunity_remaining = 1.0e6
		await physics(178)
		Input.action_release(&"shoot")
		await physics(2)
		var dealt := before - float(boss.get("health"))
		var ultimate_hits := int(controller.context.hits_dealt) - hits_before
		if ultimate_id == Catalog.TITAN_SCYTHE:
			ultimate_hits += int(arena.combat.titan_bonus_hits) + int(arena.combat.titan_only_hits) - titan_before
		check(activated and dealt > 0.0 and ultimate_hits > 0,
			"%s: accepted ULTIMATE-attributed damage on the escalated boss (%.1f, %d hits)" % [ultimate_id, dealt, ultimate_hits])
		if ultimate_id == Catalog.CROSSFIRE:
			_check_crossfire_cluster(cross_stage, controller, dealt, ultimate_hits)


func _crossfire_stage(arena: Node, boss: Node3D, controller: Node, activated: bool) -> Dictionary:
	# Crossfire impact-cluster semantics (crossfire_effect.gd): the AIMED body
	# takes the trigger's instant pellets (DamageSource.PROJECTILE) and is
	# EXCLUDED from its own impact cluster; the cluster's cross lines strike
	# OTHER bodies with ULTIMATE hits.
	var cross: RefCounted = controller.get("effect")
	var ctx: RefCounted = controller.get("context")
	var hero: Node3D = arena.player
	# 1) SOLO: the escalated boss as the aimed primary (the legacy layout).
	var solo_health: float = boss.get("health")
	var solo_hits := int(ctx.get("hits_dealt"))
	var solo_damage := float(ctx.get("damage_dealt"))
	var solo_primaries := int(cross.get("primary_hits")) if cross != null else 0
	Input.action_press(&"shoot")
	await physics(60)
	Input.action_release(&"shoot")
	await physics(2)
	var solo_lost := solo_health - float(boss.get("health"))
	var solo_impact: Dictionary = cross.call("last_impact") if cross != null else {}
	check(activated and cross != null and solo_lost > 0.0 and int(cross.get("primary_hits")) > solo_primaries
		and int(solo_impact.get("target", 0)) == boss.get_instance_id() and bool(solo_impact.get("primary", false)),
		"crossfire solo: the escalated boss as the AIMED primary takes the instant pellets (%.1f PROJECTILE)" % solo_lost)
	check(int(ctx.get("hits_dealt")) == solo_hits and is_equal_approx(float(ctx.get("damage_dealt")), solo_damage),
		"crossfire solo: the aimed primary is excluded from its own cluster (no ULTIMATE hit with no other body near)")
	if cross == null:
		return {}
	# 2) CLUSTER: a durable regular foe is the aimed primary; the boss stands
	# ON the cluster's 90-degree cross line, `lateral` m beside the REAL impact
	# point (the foe's near surface). The nearest side pellet ray (+-25 degrees
	# of the shotgun fan) passes > 2 m from the boss centre, so the boss can
	# only be reached by the cluster. A bearing free of random cacti is chosen
	# for the aim corridor and the cross line (independent probes; the
	# gameplay code is never told the result).
	var foe_definition := load("res://data/enemies/tank.tres") as EnemyDefinition
	var radius := foe_definition.radius
	var standoff := 5.0
	var lateral := 4.5
	var y := hero.global_position.y
	var centre := Vector3(boss.global_position.x, y, boss.global_position.z)
	var aim := Vector3.ZERO
	var side := Vector3.ZERO
	for index in range(16):
		var candidate := Vector3.RIGHT.rotated(Vector3.UP, TAU * float(index) / 16.0)
		var normal := candidate.cross(Vector3.UP).normalized()
		var impact_point := centre - normal * lateral
		var hero_point := impact_point - candidate * (standoff - radius)
		if path_clear(arena, hero_point, candidate, 0.0, standoff + radius) and path_clear(arena, impact_point, normal, 0.0, lateral):
			aim = candidate
			side = normal
			break
	check(aim != Vector3.ZERO, "crossfire staging: a cactus-free aim corridor and cross line around the boss")
	if aim == Vector3.ZERO:
		return {}
	var impact_at := centre - side * lateral
	hero.global_position = impact_at - aim * (standoff - radius)
	var foe := arena.director.spawn_definition(foe_definition, {"health_multiplier": 500.0, "xp_reward": 0, "elite": false},
		impact_at + aim * radius) as Node3D
	check(foe != null, "crossfire staging: a durable regular foe spawned through the SpawnDirector")
	if foe == null:
		return {}
	foe.set("movement_speed", 0.0)
	gi._on_pad_activity(4)
	hero.set("stick_aim_direction", aim)
	await physics(2)
	return {"cross": cross, "foe": foe, "primaries": int(cross.get("primary_hits")),
		"ultimate_damage": float(ctx.get("damage_dealt"))}


func _check_crossfire_cluster(stage: Dictionary, controller: Node, dealt: float, ultimate_hits: int) -> void:
	if stage.is_empty():
		check(false, "crossfire cluster: staged")
		return
	var cross: RefCounted = stage["cross"]
	var ctx: RefCounted = controller.get("context")
	var impact: Dictionary = cross.call("last_impact")
	var foe_ok := is_instance_valid(stage["foe"])
	var foe: Node3D = stage["foe"] if foe_ok else null
	foe_ok = foe_ok and not bool(foe.get("is_dead"))
	var foe_lost := float(foe.get("max_health")) - float(foe.get("health")) if foe_ok else 0.0
	check(foe_ok and foe_lost > 0.0 and int(cross.get("primary_hits")) > int(stage["primaries"])
		and int(impact.get("target", 0)) == foe.get_instance_id() and bool(impact.get("primary", false)),
		"crossfire cluster: the durable regular foe is the AIMED primary, struck by the instant pellets (%.1f)" % foe_lost)
	var hit := float(cross.get("hit_damage"))
	var ultimate_damage := float(ctx.get("damage_dealt")) - float(stage["ultimate_damage"])
	check(hit > 0.0 and absf(dealt - float(ultimate_hits) * hit) <= 0.01 * float(maxi(ultimate_hits, 1))
		and absf(ultimate_damage - dealt) <= 0.01 * float(maxi(ultimate_hits, 1)),
		"crossfire cluster: ALL boss damage is ULTIMATE cross-line hits (%d x %.2f = %.1f), none on the aimed primary"
		% [ultimate_hits, hit, dealt])
