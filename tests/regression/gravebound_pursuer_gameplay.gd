extends SceneTree

# ---------------------------------------------------------------------------
# GRAVEBOUND PURSUER - REAL ARENA GAMEPLAY: the composed scenes/run/arena.tscn
# (Endless, Desert Dunes) with the real BossDirector, BossSchedule, HazardField,
# CombatController contact poll, Arena kill pipeline and the boss's own
# physics. All four persistence leases are taken BEFORE the first scene; the
# progress lease uses a MemoryProfileStore. Autoloads are found at runtime.
#
#   schedule     real 300 / 600 Abominations killed through the kill
#                pipeline, nothing at 899.9, the HUNTER (not the old third
#                boss) at 900, one event at a time
#   arrival      >= 3 s warning at a FIXED off-screen point >= 16 m away,
#                emergence >= 9.5 m, harmless EMERGE, HUD hunter banner,
#                relocation with a >= 1.6 s re-emerge warning
#   pending      a live regular boss at 900 keeps it pending (no stacking);
#                the Cistern area keeps it pending until the surface; pause
#                and an UPGRADE choice never advance it
#   attacks      Grave Cleave / Death Furrow / Burial Ring: snapshot, exact
#                planned geometry == the HazardField pieces == the hurt test,
#                warnings, stagger, walking escape, wall clipping, recovery
#   phase2       50% HP: 3.8 m/s, raise delay, the cleave->furrow combo with a
#                fresh full warning and no overlap
#   no_push      knockback, shoves and Ultimate pulls never move it; the
#                on-screen gate refuses off-screen attacks
#   pause_clean  pause freezes the boss, hazards and director; death evicts
#                ONLY its own hazards; music returns; result shutdown evicts
#                its pending telegraphs
#   lost_retry   a removed actor and an impossible spawn end the attempt
#                without reward and re-arm it; a broken definition FAILS
#                visibly
#   damage       all three characters' real weapons, Bleeding Edge bleed and
#                all six Ultimates damage the real boss (attributed hits;
#                Crossfire impact cluster: a REAL cross line of the cluster on
#                a live aimed anchor runs through the hunter, outside the
#                pellet fan); cures-first and Last Harvest protection on its
#                hazards
#   survival     Timed Survival: no hunter, finale unchanged at 5:00
#
# Run (from the project root, after a fresh import):
#   <godot_console.exe> --headless --path . --audio-driver Dummy \
#       --script res://tests/regression/gravebound_pursuer_gameplay.gd
# (optionally add --fixed-fps 60 to run the physics waits faster than real
# time). Prints "SECTION <name> checks=N" and "GRAVEBOUND PURSUER GAMEPLAY
# checks=N failures=M sections=K/K"; exits 1 on any failure or incomplete
# section. The runner must also treat engine ERROR / SCRIPT ERROR lines as
# failures (a script cannot observe them).
# ---------------------------------------------------------------------------

const Catalog := preload("res://scripts/ultimates/ultimate_catalog.gd")
const DamageSource := preload("res://scripts/combat/damage_source.gd")
const ARENA_SCENE := "res://scenes/run/arena.tscn"
const DEBUG_ARENA_SCENE := "res://scenes/debug/debug_arena.tscn"
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const ABOMINATION := "res://data/enemies/dune_abomination.tres"
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
# BossState values of scripts/enemies/dune_abomination.gd.
const S_EMERGE := 0
const S_APPROACH := 1
const S_WINDUP := 2
const S_ATTACK := 3
const S_RECOVERY := 4
const S_BURROW := 5
const S_HIDDEN := 6
# BossDirector.HunterStatus values.
const H_DISABLED := 0
const H_WAITING := 1
const H_PENDING := 2
const H_ACTIVE := 4
const H_RETRY := 6
const H_FAILED := 7
const SECTION_MINIMUMS := {
	"schedule": 14, "arrival": 14, "pending": 14, "attacks": 34, "phase2": 10, "no_push": 8,
	"pause_clean": 12, "lost_retry": 16, "damage": 22, "survival": 8,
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
	gi.begin_debug_lease()
	gl.begin_debug_lease()
	ga.debug_persistence_leases += 1
	gp.begin_debug_lease()
	gl.set_locale_now("en")
	await _test_schedule()
	await _test_arrival()
	await _test_pending()
	await _test_attacks()
	await _test_phase2()
	await _test_no_push()
	await _test_pause_clean()
	await _test_lost_retry()
	await _test_damage()
	await _test_survival()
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
	print("GRAVEBOUND PURSUER GAMEPLAY checks=%d failures=%d sections=%d/%d" % [checks, failures, complete,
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


func make_arena(character: int, mode: int = 0, ultimate_id: StringName = &"", setup: Callable = Callable()) -> Node:
	paused = false
	Input.action_release(&"shoot")
	session.selected_character = character
	session.selected_mode = mode
	session.selected_map_id = &"desert_dunes"
	session.set_ultimate(character, ultimate_id)
	var arena: Node = (load(ARENA_SCENE) as PackedScene).instantiate()
	arena.set("travel_fade_seconds", 0.0)
	for property in ["upgrade_seed", "loot_seed", "spawn_seed", "boss_seed", "oasis_seed", "area_seed", "mutation_seed"]:
		arena.set(property, 9191)
	if setup.is_valid():
		setup.call(arena)
	change_scene_to_node(arena)
	await frames(6)
	arena.director.spawning_enabled = false
	arena.run_state.immunity_remaining = 1.0e6
	arena.combat.clear_transient_actors(null)
	await physics(2)
	return arena


func reach_hunter_warning(arena: Node) -> bool:
	# Fast-forward of the PURE clock only (the regular 300/600 fights are
	# exercised by the schedule section): the 600 boss is over, next slot 1200.
	var schedule: BossSchedule = arena.bosses.schedule
	schedule.next_event_time = 1200.0
	arena.elapsed_time = 899.95
	arena.advance_frame(0.1)
	return arena.bosses.is_hunter_event_active() and int(arena.bosses.phase) == 1


func spawn_hunter(arena: Node) -> Node3D:
	if not reach_hunter_warning(arena):
		return null
	arena.bosses.advance(10.0, arena.elapsed_time)
	await frames(2)
	return arena.bosses.get_boss()


func hunter_ready(arena: Node) -> Node3D:
	# The hunter spawned and walked out of EMERGE into APPROACH (real physics).
	var boss: Node3D = await spawn_hunter(arena)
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


func force_attack(arena: Node, boss: Node3D, pattern_id: StringName, distance: float) -> bool:
	# Every real gate still applies (range, cooldown, on-screen time): the
	# pattern is only PREFERRED at the next legal decision.
	var hero: Node3D = arena.player
	var toward := hero.global_position - boss.global_position
	toward.y = 0.0
	if toward.length_squared() < 0.01:
		toward = Vector3(0.0, 0.0, 1.0)
	hero.global_position = boss.global_position + toward.normalized() * distance
	boss.set("screen_check_override", 1)
	boss.set("cooldown_remaining", 0.0)
	boss.set("debug_next_pattern", pattern_id)
	return await wait_state(boss, S_WINDUP, 240)


func pursuer_hazards(arena: Node, id: StringName) -> Array[Node3D]:
	var result: Array[Node3D] = []
	for hazard: Node3D in arena.hazards.live_hazards():
		if (hazard.get("definition") as HazardDefinition).id == id:
			result.append(hazard)
	return result


func wait_active(node: Node3D, max_frames: int) -> bool:
	# A hazard node turns harmful on its own clock (HazardField.advance).
	for index in range(max_frames):
		if not is_instance_valid(node):
			return false
		if bool(node.call("can_infect")):
			return true
		await process_frame
	return is_instance_valid(node) and bool(node.call("can_infect"))


func escape_distance(shape: HazardShape, from: Vector2) -> float:
	# The shortest straight walk (16 headings, 5 cm steps) that leaves the
	# shape from `from`; INF if none within 12 m.
	var best := INF
	for heading in range(16):
		var angle := TAU * float(heading) / 16.0
		var step := Vector2(cos(angle), sin(angle))
		var walked := 0.0
		while walked <= 12.0:
			if not shape.contains_xz(from + step * walked):
				best = minf(best, walked)
				break
			walked += 0.05
	return best


# --------------------------------------------------------------- schedule --

func _test_schedule() -> void:
	begin("schedule")
	fresh_profile()
	var arena: Node = await make_arena(0)
	var bosses: Node3D = arena.bosses
	var schedule: BossSchedule = bosses.schedule
	check(schedule.is_hunter_enabled() and int(bosses.hunter_status) == H_WAITING,
		"Endless on the Desert Dunes arms the hunter")
	paused = true
	arena.elapsed_time = 299.8
	arena.advance_frame(0.1)
	check(not bosses.is_event_active(), "299.9 s: nothing")
	arena.advance_frame(0.2)
	check(bosses.is_event_active() and not bosses.is_hunter_event_active() and int(bosses.current_stage) == 1,
		"300 s: the regular Abomination warning (stage 1)")
	bosses.advance(10.0, arena.elapsed_time)
	await frames(1)
	var first: Node3D = bosses.get_boss()
	check(first != null and not bosses.is_hunter_boss(first), "the first boss is the regular Abomination")
	if first != null:
		first.take_attributed_hit(float(first.get("health")) + 1.0, DamageSource.PROJECTILE)
	check(int(arena.boss_kills) == 1 and is_equal_approx(schedule.next_event_time, 600.0), "killed through the kill pipeline; next 600")
	arena.elapsed_time = 599.9
	arena.advance_frame(0.2)
	check(bosses.is_event_active() and int(bosses.current_stage) == 2 and not bosses.is_hunter_event_active(),
		"600 s: the second regular Abomination (stage 2)")
	bosses.advance(10.0, arena.elapsed_time)
	await frames(1)
	var second: Node3D = bosses.get_boss()
	# x100 ENEMY-HEALTH UNIT (docs/ARCHITECTURE.md, "Enemy health unit x100"):
	# authored boss health x100 (180 -> 18000, 900 -> 90000).
	check(second != null and is_equal_approx(float(second.get("max_health")), 18000.0 * 1.6), "stage 2 health 28800 as shipped")
	if second != null:
		second.take_attributed_hit(float(second.get("health")) + 1.0, DamageSource.PROJECTILE)
	check(int(arena.boss_kills) == 2 and is_equal_approx(schedule.next_event_time, 1200.0),
		"after the 600 boss the next REGULAR slot is 1200 (900 reserved)")
	arena.advance_frame(0.1)
	arena.elapsed_time = 899.8
	arena.advance_frame(0.1)
	check(not bosses.is_event_active() and arena.elapsed_time < 900.0, "899.9 s: nothing")
	arena.advance_frame(0.15)
	check(bosses.is_hunter_event_active() and int(bosses.current_stage) == 3, "900 s: the HUNTER starts as the third event")
	check(String(bosses.get_event_display_name()) == "pursuer.gravebound_pursuer_caps" and LocText.source("pursuer.gravebound_pursuer_caps") == "THE GRAVEBOUND PURSUER", "the event is the Gravebound Pursuer")
	check(bosses.schedule.start_history.size() == 3, "exactly three events (no old third Abomination)")
	var hud_state: Dictionary = bosses.get_hud_state(arena.elapsed_time)
	check(bool(hud_state.get("hunter", false)) and int(hud_state.get("stage", 0)) == 1, "HUD: hunter banner, no stage number")
	check(not schedule.is_regular_due(arena.elapsed_time) and schedule.due_kind(arena.elapsed_time) == BossSchedule.DueKind.NONE,
		"no second event can start during the hunter")
	paused = false


# ---------------------------------------------------------------- arrival --

func _test_arrival() -> void:
	begin("arrival")
	fresh_profile()
	var arena: Node = await make_arena(0)
	var bosses: Node3D = arena.bosses
	check(reach_hunter_warning(arena), "the hunter warning starts at 900")
	check(float(bosses.warning_total) >= 3.0, "arrival warning >= 3 s (%.2f)" % float(bosses.warning_total))
	var point: Vector3 = bosses.warning_point
	var feet: Vector3 = arena.player.global_position
	check(Vector2(point.x - feet.x, point.z - feet.z).length() >= 15.99, "the marked point is >= 16 m away")
	check(not bool(bosses.is_point_on_screen(point)), "the marked point is OFF SCREEN when the warning starts")
	check(bosses.get_locator_point() is Vector3, "the HUD edge arrow follows the marked point")
	arena.advance_frame(1.0)
	check(Vector3(bosses.warning_point).is_equal_approx(point), "the point stays FIXED during the warning")
	# The player walks towards the mark: emergence is pushed to >= 9.5 m.
	arena.player.global_position = point.lerp(feet, 0.1)
	bosses.advance(10.0, arena.elapsed_time)
	await frames(2)
	var boss: Node3D = bosses.get_boss()
	check(boss != null and bosses.is_hunter_boss(boss), "the hunter spawned through the real director")
	if boss == null:
		return
	var hero: Vector3 = arena.player.global_position
	var offset := Vector2(boss.global_position.x - hero.x, boss.global_position.z - hero.z).length()
	check(offset >= 9.49 and float(bosses.hunter_last_emerge_distance) >= 9.49, "emergence >= 9.5 m (%.2f)" % offset)
	check(int(boss.get("state")) == S_EMERGE and not bool(boss.call("can_infect")) and not bool(boss.call("is_grounded")),
		"EMERGE is harmless (no contact, no body)")
	check(is_equal_approx(float(boss.get("max_health")), 90000.0), "90000 effective HP (no stage or director scaling)")
	check(boss.is_in_group(&"bosses") and DamageSource.is_reward_target(boss), "a real scheduled boss (regular reward provenance)")
	check(int(bosses.hunter_status) == H_ACTIVE, "hunter status ACTIVE")
	await wait_state(boss, S_APPROACH, 400)
	check(int(boss.get("state")) == S_APPROACH, "it rises into APPROACH")
	# Relocation: the real BURROW -> HIDDEN -> marked re-emerge warning.
	boss.call("_set_state", S_BURROW)
	await wait_state(boss, S_HIDDEN, 200)
	await frames(2)
	check(int(bosses.phase) == 1 and bool(bosses.warning_is_relocation) and float(bosses.warning_total) >= 1.6,
		"relocation: a marked re-emerge warning >= 1.6 s")
	bosses.advance(5.0, arena.elapsed_time)
	await physics(2)
	hero = arena.player.global_position
	check(int(boss.get("state")) == S_EMERGE and Vector2(boss.global_position.x - hero.x, boss.global_position.z - hero.z).length() >= 9.49,
		"the SAME boss re-emerges >= 9.5 m away")
	check(int(bosses.bosses_spawned) == 1, "never a second hunter")


# ---------------------------------------------------------------- pending --

func _test_pending() -> void:
	begin("pending")
	fresh_profile()
	var arena: Node = await make_arena(0)
	var bosses: Node3D = arena.bosses
	var schedule: BossSchedule = bosses.schedule
	# A slow regular fight across 900 s.
	schedule.next_event_time = 600.0
	paused = true
	arena.elapsed_time = 599.95
	arena.advance_frame(0.1)
	bosses.advance(10.0, arena.elapsed_time)
	await frames(1)
	var slow: Node3D = bosses.get_boss()
	check(slow != null and not bosses.is_hunter_boss(slow), "the 600 boss is alive")
	arena.elapsed_time = 899.95
	arena.advance_frame(0.2)
	check(not bosses.is_hunter_event_active() and bosses.is_hunter_pending(arena.elapsed_time),
		"900 s with the 600 boss alive: hunter PENDING")
	var hud_state: Dictionary = bosses.get_hud_state(arena.elapsed_time)
	check(bool(hud_state.get("hunter_pending", false)), "the HUD knows it is pending")
	arena.advance_frame(30.0)
	check(int(bosses.bosses_spawned) == 1 and schedule.start_history.size() == 1, "no stacked boss during the slow fight")
	if slow != null:
		slow.take_attributed_hit(float(slow.get("health")) + 1.0, DamageSource.PROJECTILE)
	arena.advance_frame(0.05)
	check(bosses.is_hunter_event_active(), "the first eligible frame after the fight starts the hunter")
	check(arena.elapsed_time > 900.0 and schedule.hunter_started_at > 900.0, "started after 900 by active time")
	# Cistern: the director's area gate keeps it pending until the surface.
	fresh_profile()
	arena = await make_arena(0)
	bosses = arena.bosses
	schedule = bosses.schedule
	paused = true
	bosses.set_area_context(&"cistern_ambience", Rect2(Vector2(-48.0, -36.0), Vector2(96.0, 72.0)), &"cistern")
	schedule.next_event_time = 1200.0
	arena.elapsed_time = 1100.0
	arena.advance_frame(0.1)
	check(not bosses.is_event_active() and int(bosses.hunter_status) == H_PENDING,
		"in the Cistern the hunter stays PENDING")
	arena.advance_frame(200.0)
	check(not bosses.is_event_active() and not schedule.is_regular_due(arena.elapsed_time),
		"a long Cistern stay: still pending, and the overdue 1200 slot waits behind it")
	check(arena.areas.get_current_id() == &"surface" and int(arena.flow.state) == RunFlow.State.PLAYING,
		"no forced travel, nothing cancelled")
	bosses.set_area_context(arena.areas.get_music_cue(), arena.areas.get_bounds(), arena.areas.get_current_id())
	arena.advance_frame(0.05)
	check(bosses.is_hunter_event_active(), "back on the surface it starts on the first eligible frame")
	# Pause and a choice never advance a pending hunter or its warning.
	fresh_profile()
	arena = await make_arena(0)
	bosses = arena.bosses
	paused = false
	arena.bosses.schedule.next_event_time = 1200.0
	arena.elapsed_time = 899.0
	arena.toggle_pause()
	await frames(2)
	arena.advance_frame(5.0)
	check(int(arena.flow.state) == RunFlow.State.PAUSED and is_equal_approx(arena.elapsed_time, 899.0)
		and not bosses.is_event_active(), "PAUSED: the clock and the hunter do not advance")
	arena.toggle_pause()
	await frames(2)
	arena.run_state.grant_bonus_level()
	arena.check_level_up()
	await frames(3)
	var choice_time: float = arena.elapsed_time
	arena.advance_frame(5.0)
	check(int(arena.flow.state) == RunFlow.State.UPGRADE and is_equal_approx(arena.elapsed_time, choice_time)
		and not bosses.is_event_active(), "an UPGRADE choice freezes it too")
	arena.flow.request(RunFlow.State.PLAYING)
	# Fixture: drop the queued test level so the next frame cannot reopen it.
	arena.run_state.pending_level_ups = 0
	await frames(2)
	paused = true
	arena.advance_frame(1.1)
	check(bosses.is_hunter_event_active(), "after the choice it starts by active time")
	var remaining: float = bosses.warning_remaining
	paused = false
	arena.toggle_pause()
	await frames(10)
	check(is_equal_approx(remaining, float(bosses.warning_remaining)), "pause freezes the arrival countdown")
	arena.toggle_pause()
	paused = false


# ---------------------------------------------------------------- attacks --

func _test_attacks() -> void:
	begin("attacks")
	fresh_profile()
	var arena: Node = await make_arena(0)
	var boss: Node3D = await hunter_ready(arena)
	check(boss != null, "fixture: a live hunter in APPROACH")
	if boss == null:
		return
	var tune: PursuerTuning = boss.get("tune")
	var speed: float = arena.player.get_walk_speed()
	# ---- GRAVE CLEAVE
	var started: bool = await force_attack(arena, boss, &"pursuer_cleave", 3.0)
	check(started and int((boss.get("active_pattern") as BossAttackPattern).kind) == BossAttackPattern.Kind.CLEAVE,
		"the real decision starts a Grave Cleave")
	var shapes: Array = boss.get("planned_shapes")
	check(shapes.size() == 1, "one blade sector")
	var sector: HazardShape = shapes[0] if shapes.size() == 1 else HazardShape.new()
	check(sector.kind == HazardShape.Kind.SECTOR and is_equal_approx(sector.radius, 5.0)
		and is_equal_approx(rad_to_deg(sector.half_angle) * 2.0, 150.0), "150 deg, 5 m sector")
	var apex := Vector2(boss.global_position.x, boss.global_position.z)
	check(sector.anchor.distance_to(apex) < 0.05, "the sector is anchored at the planted boss")
	var aim: Vector3 = boss.get("aim_direction")
	check(absf(wrapf(sector.facing - atan2(aim.z, aim.x), -PI, PI)) < 0.01, "it faces the SNAPSHOTTED aim")
	check(float(boss.get("windup_seconds")) >= 1.2, "windup >= 1.2 s")
	# Snapshot: moving the player now changes nothing.
	arena.player.global_position += Vector3(4.0, 0.0, 4.0)
	await physics(3)
	check(is_equal_approx(sector.facing, (boss.get("planned_shapes")[0] as HazardShape).facing), "no tracking after commitment")
	await frames(1)
	var cleave_nodes := pursuer_hazards(arena, &"pursuer_cleave")
	check(cleave_nodes.size() == 1, "exactly one sector hazard in the HazardField")
	if cleave_nodes.size() == 1:
		var node: Node3D = cleave_nodes[0]
		var piece: HazardShape = node.get("shape")
		check(piece != null and piece.contains_xz(apex + sector.direction() * 4.9) and not piece.contains_xz(apex + sector.direction() * 5.1),
			"the hazard's hurt shape is the marked sector")
		check((node.get("definition") as HazardDefinition).warning_seconds >= 1.2 and is_zero_approx(
			(node.get("definition") as HazardDefinition).contact_margin), "full warning, drawn edge == hurt edge")
		check(not bool(node.call("can_infect")), "harmless during the warning")
		var worst := 0.0
		for ring in range(1, 10):
			for spoke in range(-7, 8):
				var angle := sector.facing + sector.half_angle * float(spoke) / 7.0
				var sample := apex + Vector2(cos(angle), sin(angle)) * (5.0 * float(ring) / 10.0)
				if piece.contains_xz(sample):
					worst = maxf(worst, escape_distance(piece, sample))
		check(worst < speed * 1.2 - 0.5, "every marked point can WALK out in time (worst %.2f m, %.2f m possible)" % [worst, speed * 1.2])
		await wait_active(node, 200)
		var inside_point := Vector3(apex.x, 0.0, apex.y) + Vector3(sector.direction().x, 0.0, sector.direction().y) * 3.0
		check(bool(node.call("can_infect")) and arena.hazards.find_touching(inside_point) == node,
			"ACTIVE: the contact poll finds the sector at a marked point")
		var behind := Vector3(apex.x, 0.0, apex.y) - Vector3(sector.direction().x, 0.0, sector.direction().y) * 2.0
		check(arena.hazards.find_touching(behind) == null, "behind the blade is safe")
	await wait_state(boss, S_RECOVERY, 200)
	var recovery_frames := 0
	while is_instance_valid(boss) and int(boss.get("state")) == S_RECOVERY and recovery_frames < 400:
		recovery_frames += 1
		await physics_frame
	check(float(recovery_frames) / float(Engine.physics_ticks_per_second) >= 0.98, "a punish window >= 1.0 s (%d frames)" % recovery_frames)
	# ---- DEATH FURROW (open desert: full length)
	started = await force_attack(arena, boss, &"pursuer_furrow", 8.0)
	check(started and int((boss.get("active_pattern") as BossAttackPattern).kind) == BossAttackPattern.Kind.FURROW, "Death Furrow starts")
	shapes = boss.get("planned_shapes")
	check(shapes.size() == tune.furrow_segments, "%d lane pieces" % tune.furrow_segments)
	var total := 0.0
	var contiguous := true
	var staggered := true
	for index in range(shapes.size()):
		var piece: HazardShape = shapes[index]
		total += piece.length
		if index > 0:
			var previous: HazardShape = shapes[index - 1]
			if previous.anchor.distance_to(piece.anchor - piece.direction() * piece.length) > 0.01:
				contiguous = false
		if not is_equal_approx(piece.extra_warning, tune.furrow_stagger_seconds * float(index)) or not is_equal_approx(piece.half_width, 0.75):
			staggered = false
	check(is_equal_approx(total, 14.0) and contiguous, "one straight 14 m lane (%.2f m)" % total)
	check(staggered, "1.5 m wide pieces, staggered by %.2f s" % tune.furrow_stagger_seconds)
	check(float(boss.get("windup_seconds")) >= 1.3, "lane warning >= 1.3 s")
	await frames(1)
	var furrow_nodes := pursuer_hazards(arena, &"pursuer_furrow")
	check(furrow_nodes.size() == shapes.size(), "every piece is a HazardField hazard")
	var warnings_ok := true
	for node: Node3D in furrow_nodes:
		var piece: HazardShape = node.get("shape")
		var expected := 1.3 + piece.extra_warning
		if absf((node.get("definition") as HazardDefinition).warning_seconds - expected) > 0.001:
			warnings_ok = false
	check(warnings_ok, "each eruption's own warning = 1.3 s + its stagger")
	var lane0: HazardShape = shapes[0]
	var lateral := 0.0
	for along in [0.5, 4.0, 9.0, 13.5]:
		var point := lane0.anchor + lane0.direction() * float(along)
		lateral = maxf(lateral, escape_distance(shapes[mini(int(float(along) / 2.8), shapes.size() - 1)], point))
	check(lateral <= 0.80001, "a sidestep of <= 0.8 m leaves the lane anywhere (%.2f m)" % lateral)
	await wait_state(boss, S_RECOVERY, 300)
	# ---- DEATH FURROW in a bounded room: clipped at the wall.
	var heading := Vector3(arena.player.global_position - boss.global_position)
	heading.y = 0.0
	heading = heading.normalized() if heading.length_squared() > 0.01 else Vector3(0.0, 0.0, 1.0)
	var wall_point := boss.global_position + heading * 9.0
	var room := Rect2(Vector2(minf(boss.global_position.x, wall_point.x) - 40.0, minf(boss.global_position.z, wall_point.z) - 40.0),
		Vector2(80.0, 80.0))
	# Shrink the rect so the wall stands 9 m ahead along the heading.
	if absf(heading.x) >= absf(heading.z):
		if heading.x > 0.0:
			room.size.x = wall_point.x - room.position.x
		else:
			room.size.x = room.end.x - wall_point.x
			room.position.x = wall_point.x
	else:
		if heading.z > 0.0:
			room.size.y = wall_point.z - room.position.y
		else:
			room.size.y = room.end.y - wall_point.z
			room.position.y = wall_point.z
	boss.call("set_arena_bounds", room)
	await wait_state(boss, S_APPROACH, 300)
	started = await force_attack(arena, boss, &"pursuer_furrow", 7.0)
	shapes = boss.get("planned_shapes")
	var clipped_length: float = boss.get("furrow_length_snapshot")
	var origin: Vector3 = boss.get("aim_origin")
	var expected_length := AreaBounds.distance_to_wall(room, origin, boss.get("aim_direction")) - 0.1
	check(started and clipped_length < 14.0 and absf(clipped_length - minf(expected_length, 14.0)) < 0.01,
		"bounded room: the lane ends 0.1 m before the wall (%.2f m)" % clipped_length)
	var inside_room := true
	for piece_value: Variant in shapes:
		var piece: HazardShape = piece_value
		var tip := piece.anchor + piece.direction() * piece.length
		if not AreaBounds.contains(room, Vector3(tip.x, 0.0, tip.y)) or piece.clip != room:
			inside_room = false
	check(inside_room and shapes.size() > 0, "every piece ends inside the walls and carries the clip rect")
	boss.call("set_arena_bounds", Rect2())
	await wait_state(boss, S_RECOVERY, 300)
	# ---- BURIAL RING
	await wait_state(boss, S_APPROACH, 300)
	started = await force_attack(arena, boss, &"pursuer_ring", 6.0)
	check(started and int((boss.get("active_pattern") as BossAttackPattern).kind) == BossAttackPattern.Kind.RING, "Burial Ring starts")
	shapes = boss.get("planned_shapes")
	check(shapes.size() == tune.ring_pieces(), "%d broken arcs (3 rings x %d)" % [tune.ring_pieces(), tune.ring_gaps_per_ring])
	check(float(boss.get("windup_seconds")) >= 1.4, "ring warning >= 1.4 s")
	var center := Vector2(boss.global_position.x, boss.global_position.z)
	var gaps_ok := true
	var stagger_ok := true
	for piece_value: Variant in shapes:
		var piece: HazardShape = piece_value
		if piece.anchor.distance_to(center) > 0.05:
			gaps_ok = false
		var ring_radius := (piece.inner_radius + piece.outer_radius) * 0.5
		var gap := TAU / float(tune.ring_gaps_per_ring) - piece.sweep
		if 2.0 * piece.inner_radius * sin(gap * 0.5) < 3.0 - 0.001:
			gaps_ok = false
		var ring_index := tune.ring_radii.find(roundf(ring_radius))
		if ring_index < 0 or not is_equal_approx(piece.extra_warning, tune.ring_stagger_seconds * float(ring_index)):
			stagger_ok = false
	check(gaps_ok, "every gap >= 3 m at the band's inner edge, centred on the planted boss")
	check(stagger_ok, "rings erupt outwards, staggered")
	var bearing: float = boss.get("ring_route_bearing")
	var route_clear := true
	for step in range(0, 121):
		var walk := center + Vector2(cos(bearing), sin(bearing)) * (float(step) * 0.1)
		for piece_value: Variant in shapes:
			if (piece_value as HazardShape).contains_xz(walk):
				route_clear = false
	check(route_clear, "an ordinary straight walk along the route bearing escapes through every ring")
	await frames(1)
	check(pursuer_hazards(arena, &"pursuer_ring").size() == shapes.size(), "every arc is a HazardField hazard")
	check(arena.hazards.get_child_count() <= 12, "the HazardField node cap holds")
	await wait_state(boss, S_RECOVERY, 400)
	var planned: Dictionary = boss.get("attacks_planned")
	check(int(planned.get("pursuer_cleave", 0)) >= 1 and int(planned.get("pursuer_furrow", 0)) >= 2
		and int(planned.get("pursuer_ring", 0)) >= 1, "all three moves were performed by the real state machine")
	check(int(boss.get("max_pieces_in_attack")) <= PursuerTuning.MAX_LIVE_PIECES, "<= 24 pieces per attack")
	# The ONE contact pipeline: an active piece under the player is judged
	# like a bite (cures first).
	await wait_state(boss, S_APPROACH, 300)
	started = await force_attack(arena, boss, &"pursuer_cleave", 2.5)
	shapes = boss.get("planned_shapes")
	await frames(1)
	var blades := pursuer_hazards(arena, &"pursuer_cleave")
	if not blades.is_empty():
		await wait_active(blades[blades.size() - 1], 200)
	var blade: HazardShape = shapes[0] if not shapes.is_empty() else HazardShape.new()
	var victim := Vector3(blade.anchor.x, arena.player.global_position.y, blade.anchor.y) + Vector3(blade.direction().x, 0.0, blade.direction().y) * 2.5
	var under: Node3D = arena.hazards.find_touching(victim)
	# Synchronously (no physics step in between): carry one Cure, drop the
	# fixture immunity, stand in the blade and ask the production judge.
	arena.run_state.cures = 1
	arena.run_state.immunity_remaining = 0.0
	var cures_used: int = arena.run_state.cures_used
	var hp_before: float = arena.run_state.hp
	arena.player.global_position = victim
	var judged: bool = under != null and bool(arena.combat.judge_contact(under))
	# CHANGED CONTRACT (explicit hostile hit profiles, boss hazards):
	# OLD every blade hit was an infection hit (Cure first); NEW the Grave Cleave
	# piece (hazard id pursuer_cleave) carries attack_key pursuer_grave_cleave
	# (gravebound_pursuer.gd _configure_tuning) = 30 HP, infects false.
	check(judged and int(arena.run_state.cures_used) == cures_used and int(arena.run_state.cures) == 1
		and is_equal_approx(float(arena.run_state.hp), hp_before - 30.0) and not arena.run_state.is_infected(),
		"a hit by the blade deals its explicit 30 HP and never infects (the carried Cure is kept)")
	arena.run_state.immunity_remaining = 1.0e6


# ----------------------------------------------------------------- phase2 --

func _test_phase2() -> void:
	begin("phase2")
	fresh_profile()
	var arena: Node = await make_arena(0)
	var boss: Node3D = await hunter_ready(arena)
	check(boss != null, "fixture: a live hunter")
	if boss == null:
		return
	check(not bool(boss.call("is_phase2")) and is_equal_approx(float((boss.get("boss") as BossDefinition).approach_speed), 3.2),
		"phase 1 approaches at 3.2 m/s")
	boss.take_attributed_hit(float(boss.get("max_health")) * 0.5 + 1.0, DamageSource.PROJECTILE)
	await physics(2)
	check(bool(boss.call("is_phase2")) and is_equal_approx(float((boss.get("boss") as BossDefinition).approach_speed), 3.8),
		"at 50% HP: phase 2, 3.8 m/s")
	check(float((boss.get("boss") as BossDefinition).catch_up_speed) <= 6.0, "catch-up stays under the 6 m/s cap")
	check(float(boss.get("cooldown_remaining")) > 0.0 and int(boss.get("phase2_switches")) == 1, "the blade raise delays the next attack")
	var started: bool = await force_attack(arena, boss, &"pursuer_cleave", 3.0)
	check(started and bool(boss.get("combo_pending")), "a phase-2 cleave queues ONE furrow follow-up")
	await wait_state(boss, S_ATTACK, 200)
	var cleave_end_frames := 0
	while is_instance_valid(boss) and int(boss.get("state")) == S_ATTACK and cleave_end_frames < 120:
		cleave_end_frames += 1
		await physics_frame
	check(int(boss.get("state")) == S_WINDUP and int((boss.get("active_pattern") as BossAttackPattern).kind) == BossAttackPattern.Kind.FURROW,
		"the follow-up is a Death Furrow")
	check(int(boss.get("combos_started")) == 1 and float(boss.get("windup_seconds")) >= 1.3, "with its own FULL warning (>= 1.3 s)")
	await frames(3)
	var overlap := false
	for node: Node3D in pursuer_hazards(arena, &"pursuer_cleave"):
		if bool(node.call("can_infect")):
			overlap = true
	var furrow_active := false
	var furrow_marked := pursuer_hazards(arena, &"pursuer_furrow")
	for node: Node3D in furrow_marked:
		if bool(node.call("can_infect")):
			furrow_active = true
	check(not overlap and not furrow_active, "the cleave is over and the furrow is only marked (no overlapping hurt)")
	check(not furrow_marked.is_empty(), "the furrow lane is marked")
	await wait_state(boss, S_RECOVERY, 300)
	check(int(boss.get("state")) == S_RECOVERY and int(boss.get("combos_started")) == 1, "one combo, then the punish window")


# ---------------------------------------------------------------- no push --

func _test_no_push() -> void:
	begin("no_push")
	fresh_profile()
	var arena: Node = await make_arena(0)
	var boss: Node3D = await hunter_ready(arena)
	check(boss != null, "fixture: a live hunter")
	if boss == null:
		return
	boss.set("screen_check_override", 0)
	boss.set("cooldown_remaining", 0.0)
	arena.player.global_position = boss.global_position + Vector3(0.0, 0.0, 3.0)
	await physics(30)
	check(int(boss.get("state")) == S_APPROACH and not bool(boss.call("can_start_attack", 3.0)),
		"off screen: no attack may start")
	var knocked_before: int = boss.get("knockback_ignored")
	boss.call("apply_knockback", Vector3.RIGHT, 40.0)
	check(int(boss.get("knockback_ignored")) == knocked_before + 1 and Vector3(boss.get("knockback_velocity")).is_zero_approx(),
		"knockback ignored in APPROACH")
	check(is_zero_approx(float(boss.call("receive_body_shove", Vector3(5.0, 0.0, 0.0)))), "walking shoves refused")
	check(is_zero_approx(float(boss.call("receive_ultimate_pull", Vector3(3.0, 0.0, 0.0)))), "Ultimate pulls refused")
	boss.set("screen_check_override", 1)
	boss.set("debug_next_pattern", &"pursuer_ring")
	await wait_state(boss, S_RECOVERY, 400)
	var resting := boss.global_position
	boss.call("apply_knockback", Vector3.LEFT, 60.0)
	boss.call("receive_body_shove", Vector3(0.0, 0.0, 6.0))
	await physics(6)
	check(boss.global_position.distance_to(resting) < 0.01 or int(boss.get("state")) != S_RECOVERY,
		"in RECOVERY it stays planted under knockback/shoves")
	check(int(boss.get("state")) != S_BURROW and boss.is_inside_tree(), "never displaced into a relocation by pushes")
	check(bool(boss.call("_is_despawn_exempt")), "exempt from distance cleanup")


# ------------------------------------------------------------ pause/clean --

func _test_pause_clean() -> void:
	begin("pause_clean")
	fresh_profile()
	var arena: Node = await make_arena(0)
	var boss: Node3D = await hunter_ready(arena)
	check(boss != null, "fixture: a live hunter")
	if boss == null:
		return
	check(arena.bosses.music_history.has(&"boss_battle"), "the existing boss music plays")
	var foreign := HazardDefinition.new()
	foreign.id = &"test_foreign_puddle"
	foreign.active_seconds = 20.0
	arena.hazards.request_hazard(foreign, arena.player.global_position + Vector3(6.0, 0.0, 6.0))
	var started: bool = await force_attack(arena, boss, &"pursuer_furrow", 8.0)
	check(started, "a furrow is marked")
	await frames(1)
	var pieces := pursuer_hazards(arena, &"pursuer_furrow")
	check(not pieces.is_empty(), "its pieces exist")
	var boss_time: float = boss.get("state_time")
	var piece_time: float = float(pieces[0].get("phase_time")) if not pieces.is_empty() else -1.0
	arena.toggle_pause()
	await frames(20)
	check(paused and is_equal_approx(boss_time, float(boss.get("state_time"))), "pause freezes the boss state machine")
	check(not pieces.is_empty() and is_equal_approx(piece_time, float(pieces[0].get("phase_time"))), "pause freezes its hazards")
	arena.toggle_pause()
	await frames(2)
	# Death: only its own hazards are evicted.
	boss.take_attributed_hit(float(boss.get("health")) + 1.0, DamageSource.PROJECTILE)
	await frames(2)
	var own_live := 0
	for id: StringName in [&"pursuer_cleave", &"pursuer_furrow", &"pursuer_ring"]:
		own_live += pursuer_hazards(arena, id).size()
	check(own_live == 0, "death evicts every Pursuer piece")
	check(pursuer_hazards(arena, &"test_foreign_puddle").size() == 1, "another owner's hazard is untouched")
	check(int(arena.flow.state) == RunFlow.State.PLAYING and not arena.bosses.is_event_active(),
		"Endless continues after the victory")
	paused = true
	arena.advance_frame(0.05)
	check(arena.bosses.music_history[arena.bosses.music_history.size() - 1] == arena.areas.get_music_cue(),
		"the map music returns on the next frame")
	check(not arena.director.event_pressure_active, "the crowd pressure is released")
	paused = false
	# Result: a pending hunter telegraph is evicted at the shutdown.
	fresh_profile()
	arena = await make_arena(0)
	boss = await hunter_ready(arena)
	if boss != null:
		started = await force_attack(arena, boss, &"pursuer_ring", 6.0)
		await frames(1)
		var marked := pursuer_hazards(arena, &"pursuer_ring").size()
		arena.finish_run(false, &"hit")
		await frames(3)
		check(marked > 0 and pursuer_hazards(arena, &"pursuer_ring").is_empty(), "a result evicts its pending telegraphs")
		check(int(arena.hunter_boss.victories) == 0 and arena.reward_chests.model.reserved_count == 0, "a result never rewards")
	paused = false


# -------------------------------------------------------------- lost/retry --

func _test_lost_retry() -> void:
	begin("lost_retry")
	fresh_profile()
	var arena: Node = await make_arena(0)
	var boss: Node3D = await spawn_hunter(arena)
	check(boss != null, "fixture: the hunter spawned")
	if boss == null:
		return
	var kills: int = arena.kill_count
	boss.get_parent().remove_child(boss)
	boss.queue_free()
	paused = true
	arena.advance_frame(0.05)
	var bosses: Node3D = arena.bosses
	check(int(bosses.hunter_status) == H_RETRY and not bosses.is_event_active(), "a lost actor: RETRY")
	check(int(arena.kill_count) == kills and int(arena.hunter_boss.victories) == 0 and arena.reward_chests.model.reserved_count == 0,
		"no kill, no chest, no victory")
	check(not gp.is_achievement_earned(&"hunter_becomes_hunted"), "no achievement from a removed actor")
	check(bosses.schedule.hunter_state == BossSchedule.HunterState.WAITING and bosses.schedule.hunter_losses == 1, "re-armed")
	arena.advance_frame(4.0)
	check(not bosses.is_event_active(), "waits for the retry delay")
	arena.advance_frame(4.5)
	check(bosses.is_hunter_event_active() and int(bosses.hunter_events_started) == 2, "attempt 2 starts after 8 s")
	# Spawn failure: a stray live boss blocks the spawn for the give-up time.
	var stray: Node3D = arena.director.spawn_definition(load(ABOMINATION), {"xp_reward": 0}, arena.player.global_position + Vector3(30.0, 0.0, 0.0))
	check(stray != null, "fixture: a stray live boss occupies the arena")
	if stray != null:
		stray.set_physics_process(false)
	# 3.5 s warning, then 10 s of failing spawns (give-up), then 2 s spare.
	for step in range(16):
		arena.advance_frame(1.0)
	check(int(bosses.hunter_spawn_give_ups) == 1 and not bosses.is_event_active(), "the impossible spawn ends the attempt after 10 s")
	check(int(bosses.bosses_spawned) == 1, "never two bosses")
	if stray != null:
		stray.get_parent().remove_child(stray)
		stray.queue_free()
	await frames(2)
	arena.advance_frame(9.0)
	arena.advance_frame(0.1)
	check(int(bosses.hunter_events_started) == 3 and bosses.is_hunter_event_active(), "attempt 3 after the retry delay")
	bosses.advance(10.0, arena.elapsed_time)
	await frames(2)
	var third: Node3D = bosses.get_boss()
	if third != null:
		third.get_parent().remove_child(third)
		third.queue_free()
	arena.advance_frame(0.05)
	check(int(bosses.hunter_status) == H_FAILED and bosses.schedule.hunter_state == BossSchedule.HunterState.FAILED,
		"after 3 attempts: FAILED for the run")
	check(int(arena.hunter_boss.toasts_shown) >= 3, "each status was shown to the player")
	arena.advance_frame(400.0)
	check(not bosses.is_hunter_event_active(), "a failed hunter never returns")
	paused = false
	# A broken hunter definition fails visibly at configuration.
	fresh_profile()
	var broken := BossDefinition.new()
	broken.id = &"broken_hunter"
	var setup := func(fresh_arena: Node) -> void:
		(fresh_arena.get_node("BossDirector") as Node).set("hunter_definition", broken)
	arena = await make_arena(0, 0, &"", setup)
	bosses = arena.bosses
	check(int(bosses.hunter_status) == H_FAILED and String(bosses.hunter_configuration_error).length() > 0,
		"a broken definition: FAILED with a configuration error")
	check(int(arena.hunter_boss.toasts_shown) >= 1, "visible to the player")
	paused = true
	bosses.schedule.next_event_time = 1200.0
	arena.elapsed_time = 899.95
	arena.advance_frame(0.2)
	check(not bosses.is_event_active() and bosses.schedule.start_history.is_empty(), "nothing starts at 900 (no old third boss)")
	paused = false


# ----------------------------------------------------------------- damage --

func _attack_with_weapon(arena: Node, boss: Node3D, distance: float, seconds: float) -> float:
	# The REAL weapon: stick aim at the boss and hold Attack (player physics).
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
			check(bool(arena.player.apply_upgrade(skill)), "character %d: required skill %s was genuinely granted" % [character, skill])
		var boss: Node3D = await spawn_hunter(arena)
		check(boss != null, "character %d: hunter spawned" % character)
		if boss == null:
			continue
		boss.set_physics_process(false)
		var hits_before: int = arena.combat.direct_hits
		var dealt: float = await _attack_with_weapon(arena, boss, 3.0 if character == 1 else 6.0, 2.0)
		check(dealt > 0.0 and int(arena.combat.direct_hits) > hits_before,
			"character %d: the real weapon deals accepted damage (%.1f)" % [character, dealt])
		if character == 1:
			check(float(arena.player.get_stats().bleed_fraction) > 0.0, "Bleeding Edge prerequisite is present in the real build")
			# Bleed ticks in the enemy's own physics step: let it run.
			boss.set_physics_process(true)
			await physics(90)
			check(float(boss.get("bleed_damage_taken")) > 0.0, "Bleeding Edge bleed ticks on the hunter (%.1f)" % float(boss.get("bleed_damage_taken")))
			# Exercise the real baseline Sand Step against a live shaped piece.
			boss.set_physics_process(false)
			var dash_origin: Vector3 = arena.player.global_position
			var dash_piece := HazardShape.lane(Vector2(dash_origin.x - 1.0, dash_origin.z), 0.0, 2.0, 0.75)
			arena.hazards.request_hazard(boss.get("furrow_hazard"), dash_origin, 0, dash_piece)
			arena.hazards.flush_now()
			arena.hazards.advance(1.35)
			var dash_hazard: Node3D = arena.hazards.find_touching(dash_origin)
			arena.run_state.immunity_remaining = 0.0
			var dash_hits_before: int = arena.run_state.hits_taken
			var dash_started: bool = arena.player.request_dash(Vector3.RIGHT)
			check(dash_started and arena.player.is_contact_protected() and dash_hazard != null,
				"baseline Sand Step starts over an ACTIVE Pursuer furrow")
			check(dash_hazard != null and not arena.combat.judge_contact(dash_hazard)
				and int(arena.run_state.hits_taken) == dash_hits_before,
				"Sand Step refuses shaped-hazard damage through the production judge")
			arena.run_state.immunity_remaining = 1.0e6
			await physics(30)
			check(arena.player.global_position.distance_to(dash_origin) > 1.0,
				"the real Sand Step moves out of the marked lane")
		check(is_equal_approx(float(boss.get("max_health")), 90000.0), "character %d: against the genuine 90000 HP" % character)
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
		var boss: Node3D = await spawn_hunter(arena)
		if boss == null:
			check(false, "%s: hunter spawned" % ultimate_id)
			continue
		boss.set_physics_process(false)
		var cross_stage: Dictionary = {}
		if ultimate_id == Catalog.CROSSFIRE:
			# Crossfire impact cluster: Crossfire's ULTIMATE damage is its impact cluster, which
			# never strikes the AIMED body (that one takes the normal pellet). The
			# hunter therefore has to stand ON a real cross line of a cluster formed
			# on ANOTHER live primary target (the anchor), outside the pellet fan.
			cross_stage = await _stage_crossfire(arena, boss)
			check(not cross_stage.is_empty(), "crossfire: a world-clear staging bearing exists around the hunter")
			if cross_stage.is_empty():
				continue
		else:
			arena.player.global_position = boss.global_position + Vector3(0.0, 0.0, 3.0 if index == 1 else 5.0)
			gi._on_pad_activity(4)
			arena.player.set("stick_aim_direction", Vector3(0.0, 0.0, -1.0))
		var controller: Node = arena.ultimates
		controller.charge.add_active_time(Catalog.CHARGE_SECONDS)
		var before: float = boss.get("health")
		var hits_before: int = int(controller.context.hits_dealt)
		var titan_before: int = int(arena.combat.titan_bonus_hits) + int(arena.combat.titan_only_hits)
		var activated: bool = controller.request_activation()
		var cross_before: Dictionary = {}
		if ultimate_id == Catalog.CROSSFIRE:
			cross_before = _cross_snapshot(arena, boss, cross_stage)
		Input.action_press(&"shoot")
		await physics(2)
		if ultimate_id == Catalog.LAST_HARVEST:
			# Its cutting dash protection refuses a REAL Pursuer piece under the
			# player through the same contact judge (no free hit, no bypass).
			arena.run_state.immunity_remaining = 0.0
			var protected_before: int = arena.combat.ultimate_protected_contacts
			var under_player := HazardShape.lane(Vector2(arena.player.global_position.x - 1.0, arena.player.global_position.z), 0.0, 2.0, 0.75)
			arena.hazards.request_hazard(boss.get("furrow_hazard"), under_player.anchor3(), 0, under_player)
			arena.hazards.flush_now()
			arena.hazards.advance(1.35)
			var touching: Node3D = arena.hazards.find_touching(arena.player.global_position)
			var protected_now: bool = bool(arena.player.call("is_ultimate_protected"))
			if touching != null:
				arena.combat.judge_contact(touching)
			check(protected_now and touching != null and int(arena.combat.ultimate_protected_contacts) == protected_before + 1
				and int(arena.run_state.hits_taken) == 0, "Last Harvest's protection refuses a Pursuer piece through the same judge")
			arena.run_state.immunity_remaining = 1.0e6
		await physics(178)
		Input.action_release(&"shoot")
		await physics(2)
		var dealt: float = before - float(boss.get("health"))
		var ultimate_hits := int(controller.context.hits_dealt) - hits_before
		if ultimate_id == Catalog.TITAN_SCYTHE:
			# Titan's amplified share is dealt by the melee swing itself
			# (CombatController, DamageSource.ULTIMATE), counted there.
			ultimate_hits += int(arena.combat.titan_bonus_hits) + int(arena.combat.titan_only_hits) - titan_before
		check(activated and dealt > 0.0 and ultimate_hits > 0,
			"%s: accepted ULTIMATE-attributed damage on the hunter (%.1f, %d hits)" % [ultimate_id, dealt, ultimate_hits])
		if ultimate_id == Catalog.CROSSFIRE:
			_check_crossfire_on_hunter(arena, cross_stage, cross_before, dealt, ultimate_hits)


# Crossfire staging (impact cluster, scripts/ultimates/effects/crossfire_effect.gd):
# the anchor is a REAL live Tank the player aims at; its impact cluster's
# 90-degree cross line (offset 0, half length 6 m) runs through the hunter,
# CROSS_LATERAL m beside the impact, at 45 degrees from the muzzle: far outside
# the shotgun's +-25 degree pellet fan, so no pellet can reach the hunter.
const CROSS_TANK := "res://data/enemies/tank.tres"
const CROSS_ANCHOR_DISTANCE := 5.0
const CROSS_LATERAL := 5.0
const CROSS_LIFT := 0.9


func _world_point_free(space: PhysicsDirectSpaceState3D, point: Vector3) -> bool:
	var query := PhysicsPointQueryParameters3D.new()
	query.position = point
	query.collision_mask = 1
	return space.intersect_point(query, 1).is_empty()


func _world_ray_free(space: PhysicsDirectSpaceState3D, from: Vector3, to: Vector3) -> bool:
	return space.intersect_ray(PhysicsRayQueryParameters3D.create(from, to, 1)).is_empty()


func _stage_crossfire(arena: Node, boss: Node3D) -> Dictionary:
	# STAGING only (independent world rays; the effect is never told anything):
	# the first of 16 aim bearings x 2 sides whose muzzle->anchor ray and
	# impact->hunter cross-line half contain no world collider. The hunter stays
	# where the director placed it; the player and the anchor are placed around
	# it. {} when no bearing is clear.
	var hero: Node3D = arena.player
	var space := hero.get_world_3d().direct_space_state
	var tank_radius := float((load(CROSS_TANK) as EnemyDefinition).radius)
	var lift := Vector3.UP * CROSS_LIFT
	var hunter_at := boss.global_position
	for heading in range(16):
		var aim := Vector3.RIGHT.rotated(Vector3.UP, TAU * float(heading) / 16.0)
		for sign_value: float in [1.0, -1.0]:
			var side := aim.rotated(Vector3.UP, PI * 0.5) * sign_value
			var impact := hunter_at - side * CROSS_LATERAL
			var anchor_at := impact + aim * tank_radius
			var player_at := impact - aim * CROSS_ANCHOR_DISTANCE
			if not (_world_point_free(space, player_at + lift) and _world_point_free(space, anchor_at + lift)
					and _world_ray_free(space, player_at + lift, anchor_at + lift)
					and _world_ray_free(space, impact + lift, impact + lift + side * 6.0)):
				continue
			hero.global_position = player_at
			var anchor := arena.director.spawn_definition(load(CROSS_TANK), {"health_multiplier": 500.0, "xp_reward": 0,
				"elite": false}, anchor_at) as Node3D
			if anchor == null:
				return {}
			anchor.set("movement_speed", 0.0)
			gi._on_pad_activity(4)
			hero.set("stick_aim_direction", aim)
			await physics(2)
			hero.set("stick_aim_direction", aim)
			return {"anchor": anchor, "aim": aim, "side": side, "anchor_at": anchor.global_position}
	return {}


func _cross_snapshot(arena: Node, boss: Node3D, stage: Dictionary) -> Dictionary:
	# Validity of the staged geometry from the ACTUAL bodies, and the effect's
	# counters right after activation (before any trigger).
	var controller: Node = arena.ultimates
	var cross: RefCounted = controller.get("effect") as RefCounted
	var anchor: Node3D = stage["anchor"]
	var aim: Vector3 = stage["aim"]
	var hero: Node3D = arena.player
	var tuning := Catalog.tuning(Catalog.CROSSFIRE)
	var enemies: Node3D = controller.context.enemies
	var live: Array[Node3D] = []
	if enemies != null:
		for child in enemies.get_children():
			var body := child as Node3D
			if body != null and not bool(body.get("is_dead")):
				live.append(body)
	check(cross != null and int(Catalog.tuning(Catalog.CROSSFIRE)["cross_layers"]) == 6
		and live.size() == 2 and live.has(anchor) and live.has(boss),
		"crossfire fixture: only the live anchor and the hunter in the effect's enemy root (no unrelated bodies, %d live)" % live.size())
	# The impact the aim ray will meet: the anchor's surface facing the muzzle.
	var impact := anchor.global_position - aim * float(anchor.call("get_body_radius"))
	var relative := boss.global_position - impact
	relative.y = 0.0
	var cross_line := aim.rotated(Vector3.UP, PI * 0.5)
	var along := absf(relative.dot(cross_line))
	var across := absf(relative.dot(aim))
	var touch := float(tuning["tracer_radius"]) + float(boss.call("get_body_radius"))
	var to_hunter := boss.global_position - hero.global_position
	to_hunter.y = 0.0
	var off_aim := rad_to_deg(to_hunter.normalized().angle_to(aim)) - rad_to_deg(atan2(float(boss.call("get_body_radius")), to_hunter.length()))
	var half_fan := float((hero.call("get_stats") as WeaponStats).spread_degrees) * 0.5
	check(along <= float(tuning["line_half_length"]) - 0.5 and across <= touch - 0.5 and off_aim > half_fan + 5.0
		and bool(boss.call("can_take_damage")),
		"crossfire fixture: the damageable hunter lies ON the 90-degree cross line (%.2f m along, %.2f m across) and %.1f deg outside the pellet fan" % [along, across, off_aim - half_fan])
	if cross == null:
		return {}
	return {"cross_hits": int(cross.get("cross_hits")), "cross_damage": float(cross.get("cross_damage")),
		"primary_hits": int(cross.get("primary_hits")), "misses": int(cross.get("misses")),
		"volleys": int(cross.get("volleys_resolved")), "anchor_health": float(anchor.get("health")),
		"direct_hits": int(arena.combat.direct_hits)}


func _check_crossfire_on_hunter(arena: Node, stage: Dictionary, before: Dictionary, dealt: float,
		ultimate_hits: int) -> void:
	# The hunter's damage is EXACTLY the clusters' ULTIMATE damage (Enemy.take_hit
	# subtracts the amount as given): no pellet reached it, and every cross hit
	# of these triggers landed on it, none on the (excluded) aimed anchor.
	var cross: RefCounted = arena.ultimates.get("effect") as RefCounted
	var anchor: Node3D = stage["anchor"]
	if cross == null or before.is_empty():
		check(false, "crossfire: effect diagnostics available")
		return
	var volleys := int(cross.get("volleys_resolved")) - int(before["volleys"])
	var primaries := int(cross.get("primary_hits")) - int(before["primary_hits"])
	var misses := int(cross.get("misses")) - int(before["misses"])
	var cross_hits := int(cross.get("cross_hits")) - int(before["cross_hits"])
	var cross_damage := float(cross.get("cross_damage")) - float(before["cross_damage"])
	var impact: Dictionary = cross.call("last_impact")
	var anchor_alive := is_instance_valid(anchor) and anchor.is_inside_tree() and not bool(anchor.get("is_dead"))
	check(anchor_alive and flat_gap(anchor.global_position, stage["anchor_at"]) < 0.5
		and float(before["anchor_health"]) - float(anchor.get("health")) > 0.0
		and int(arena.combat.direct_hits) > int(before["direct_hits"]),
		"crossfire: the anchor stayed live and in place and took the REAL pellets (normal weapon hits)")
	check(volleys > 0 and primaries == volleys and misses == 0 and bool(impact.get("primary", false))
		and int(impact.get("target", 0)) == anchor.get_instance_id(),
		"crossfire: every real trigger (%d) struck the aimed anchor and formed its cluster there" % volleys)
	var hit_damage := float(cross.get("hit_damage"))
	check(cross_hits > 0 and cross_hits == ultimate_hits and absf(dealt - cross_damage) < 0.01
		and absf(cross_damage - float(cross_hits) * hit_damage) < 0.01,
		"crossfire: the hunter's whole loss (%.2f) is the cross-layer ULTIMATE damage (%d hits x %.2f), no pellet on it"
		% [dealt, cross_hits, hit_damage])


func flat_gap(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()


# --------------------------------------------------------------- survival --

func _test_survival() -> void:
	begin("survival")
	fresh_profile()
	var arena: Node = await make_arena(0, 1)
	var bosses: Node3D = arena.bosses
	check(bool(arena.is_survival) and not bool(arena.mode_policy.hunter_event), "Timed Survival policy: no hunter")
	check(not bosses.schedule.is_hunter_enabled() and int(bosses.hunter_status) == H_DISABLED,
		"the Survival schedule has no hunter")
	check(is_equal_approx(bosses.schedule.next_event_time, 300.0) and bosses.schedule.survival, "the finale stays at 5:00")
	paused = true
	arena.elapsed_time = 299.9
	arena.advance_frame(0.05)
	check(not bosses.is_event_active(), "nothing before 5:00")
	arena.advance_frame(0.1)
	check(bosses.is_event_active() and not bosses.is_hunter_event_active()
		and String(bosses.get_event_display_name()) == "world.dune_abomination" and LocText.source("world.dune_abomination") == "THE DUNE ABOMINATION", "the Abomination finale at 5:00, unchanged")
	check(not bosses.schedule.is_slot_reserved(900.0), "no reserved slot in Survival")
	var hud_state: Dictionary = bosses.get_hud_state(arena.elapsed_time)
	check(not bool(hud_state.get("hunter", true)) and not bool(hud_state.get("hunter_pending", true)), "no hunter HUD in Survival")
	check(arena.hunter_boss.victories == 0, "no hunter reward path")
	paused = false
