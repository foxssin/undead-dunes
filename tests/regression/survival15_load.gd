extends "res://tests/regression/gravebound_pursuer_load.gd"

# ---------------------------------------------------------------------------
# SURVIVE 15 MIN LOAD ADAPTER: the Gravebound Pursuer load suite (the
# constant-240 stress and the bot-driven fights with the real weapons) in the
# real Survival15 mode instead of Endless. Boundaries are advanced by the
# fixture; this is NOT a normal fifteen-minute player run or a balance
# guarantee (see the parent's LIMITATIONS).
#
# DIFFERENCES FROM THE PARENT SUITE
#   make_arena   Survival15 (mode 2) with its authored plan and the real
#                director clock.
#   spawn_event  the baseline enters the real 600 s plan boundary (stage 2).
#   fights       the expectations use the x100 enemy-health unit
#                (docs/HEALTH_DAMAGE.md): the genuine Pursuer has 90000 HP
#                (multiplier 1.0, no stage or director scaling) and the
#                planned stage-2 Dune Abomination 18000 x 1.6 = 28800 HP.
#   stress       a FULL 240 load on every physics step with explicit
#                accounting (below) instead of an approximate floor on the
#                count measured before the top-up.
#
# STRESS ACCOUNTING
# The load of a physics step is the Enemies container the shipped cap counts
# (SpawnDirector.live_enemy_count(): every child, the hunter and bodies still
# playing their lethal feedback included). `await physics_frame` resumes when
# the tick begins, BEFORE any node's physics processing, so the crowd measured
# right after the top-up (POST) is the crowd that tick simulates. Between two
# such points real deaths, the boss event's thinning and distance cleanup
# shrink the container; that count is PRE. Every change is recorded as it
# happens through the container's child_entered_tree / child_exiting_tree:
#   detached     left by remove_child() (not queued for deletion): the
#                director's crowd thinning or slot replacement; must equal
#                the director's own enemies_thinned / enemies_replaced_* deltas
#   freed_dead   a genuinely killed enemy freed after its lethal feedback
#   freed_alive  freed while alive (distance cleanup)
#   entered      every addition (the fixture's top-up and any game spawn)
# Every step must satisfy, exactly:
#   PRE  == previous POST - exits + entries made by the game during the step
#   POST == PRE + top-up placed (and the top-up's recorded entries == placed)
#   POST == 240 (the shipped cap; never above it, never raised)
# and over the run every recorded death is either a body that left (freed or
# detached while dead) or a body still in the container. The game's rules
# and pressure are untouched: the cap, the event thinning, the hunter's
# attacks, the weapons and every death are the real ones; the fixture only
# replaces what genuinely left. PRE and the living / dying split of POST are
# printed as measurements.
# ---------------------------------------------------------------------------

# The x100 enemy-health unit (docs/HEALTH_DAMAGE.md).
const HUNTER_HP := 90000.0
const BASELINE_HP := 28800.0


class StressLedger:
	# Records every entry into / exit from the Enemies container at the moment
	# it happens (see STRESS ACCOUNTING) and every genuine death (`defeated`).
	extends RefCounted
	var entered: int = 0
	var detached: int = 0
	var detached_dead: int = 0
	var freed_dead: int = 0
	var freed_alive: int = 0
	var deaths: int = 0
	var corpses_at_attach: int = 0
	var _container: Node = null

	func attach(container: Node) -> void:
		_container = container
		container.child_entered_tree.connect(_on_entered)
		container.child_exiting_tree.connect(_on_exiting)
		for child in container.get_children():
			_watch(child)
			if child.get("is_dead") == true:
				corpses_at_attach += 1

	func detach() -> void:
		if _container == null or not is_instance_valid(_container):
			return
		if _container.child_entered_tree.is_connected(_on_entered):
			_container.child_entered_tree.disconnect(_on_entered)
		if _container.child_exiting_tree.is_connected(_on_exiting):
			_container.child_exiting_tree.disconnect(_on_exiting)

	func exits() -> int:
		return detached + freed_dead + freed_alive

	func _watch(node: Node) -> void:
		if node.has_signal(&"defeated") and not node.is_connected(&"defeated", _on_defeated):
			node.connect(&"defeated", _on_defeated)

	func _on_entered(node: Node) -> void:
		entered += 1
		_watch(node)

	func _on_exiting(node: Node) -> void:
		# remove_child() runs before queue_free() on the director's paths, so a
		# node that is not yet queued was detached; a queued one is being freed.
		var dead: bool = node.get("is_dead") == true
		if not node.is_queued_for_deletion():
			detached += 1
			if dead:
				detached_dead += 1
		elif dead:
			freed_dead += 1
		else:
			freed_alive += 1

	func _on_defeated(_enemy: Node3D) -> void:
		deaths += 1


func make_arena(character: int) -> Node:
	gp.end_debug_lease()
	gp.begin_debug_lease()
	paused = false
	_release_moves()
	Input.action_release(&"shoot")
	session.selected_character = character
	session.selected_mode = 2
	session.selected_map_id = &"desert_dunes"
	session.set_ultimate(character, &"")
	var arena: Node = (load(ARENA_SCENE) as PackedScene).instantiate()
	arena.set("travel_fade_seconds", 0.0)
	for property in ["upgrade_seed", "loot_seed", "spawn_seed", "boss_seed", "oasis_seed", "area_seed", "mutation_seed"]:
		arena.set(property, 5151)
	change_scene_to_node(arena)
	await frames(6)
	arena.director.spawning_enabled = false
	arena.run_state.immunity_remaining = 1.0e6
	arena.combat.clear_transient_actors(null)
	await physics(2)
	check(arena.mode_policy.mode == 2 and arena.survival_duration == 900.0, "load/fight is the real Survival15 mode")
	check(arena.bosses.schedule.plan_mode and arena.mode_policy.director_pacing_scale == 1.0, "authored plan and real director clock")
	return arena


func spawn_event(arena: Node, hunter: bool) -> Node3D:
	if hunter:
		return await super.spawn_event(arena, true)
	# The parent's Endless helper places the clock at 599.95 s and sets a
	# scalar stage. In an authored plan that could still start the missed
	# 300 s entry. Enter the real 600 s boundary instead, so update_plan
	# supersedes entry 0 and starts the real stage-2 event, without forging
	# any kill or changing health.
	arena.elapsed_time = 600.0
	for step in range(600):
		if arena.bosses.get_boss() != null:
			break
		await physics_frame
	var boss: Node3D = arena.bosses.get_boss()
	check(boss != null and arena.bosses.schedule.active_midboss_stage() == 2, "real planned stage2 baseline")
	return boss


# ----------------------------------------------------------------- stress --

static func _corpses(container: Node) -> int:
	# Bodies still in the container while their lethal feedback plays.
	var count := 0
	for child in container.get_children():
		if child.get("is_dead") == true:
			count += 1
	return count


func _director_removals(director: Node) -> int:
	return int(director.enemies_thinned) + int(director.enemies_replaced_for_rescue) + int(director.enemies_replaced_for_boss)


func _test_stress() -> void:
	begin("stress")
	var arena: Node = await make_arena(0)
	var boss: Node3D = await spawn_event(arena, true)
	check(boss != null and bool(arena.bosses.is_hunter_boss(boss)), "the genuine hunter is on the field")
	if boss == null:
		return
	var walker: EnemyDefinition = load(WALKER)
	var director: Node = arena.director
	var container: Node = arena.enemies
	var cap: int = director.max_enemies
	check(cap == DirectorRules.SHIPPED_MAX_LIVE_ENEMIES and cap == 240, "the shipped 240 cap, unchanged")
	var ledger := StressLedger.new()
	ledger.attach(container)
	var cursor := _top_up(arena, walker, 0)
	var post: int = director.live_enemy_count()
	check(post == cap, "240 cap-counted actors including the hunter before the first step (%d)" % post)
	gi._on_pad_activity(4)
	boss.set("screen_check_override", 1)
	var steps := int(STRESS_SECONDS * float(Engine.physics_ticks_per_second))
	var steps_done := 0
	var pre_min := cap
	var pre_max := 0
	var post_min := post
	var post_max := post
	var living_min := post - _corpses(container)
	var corpses_max := 0
	var short_steps := 0
	var unbalanced_steps := 0
	var unexplained_detach_steps := 0
	var top_up_mismatches := 0
	var game_entries := 0
	var hazard_peak := 0
	var topped := 0
	var worst_usec := 0
	var total_usec := 0
	var created_before: int = arena.hazards.hazards_created
	var thinned_before: int = director.enemies_thinned
	var removals_before := _director_removals(director)
	Input.action_press(&"shoot")
	for step in range(steps):
		var exits_before := ledger.exits()
		var entered_before := ledger.entered
		var detached_before := ledger.detached
		var removals_at := _director_removals(director)
		var started := Time.get_ticks_usec()
		await physics_frame
		var spent := Time.get_ticks_usec() - started
		worst_usec = maxi(worst_usec, spent)
		total_usec += spent
		if not is_instance_valid(boss) or bool(boss.get("is_dead")):
			break
		# PRE: what the previous tick and frame left of the full crowd.
		var pre: int = director.live_enemy_count()
		var entries := ledger.entered - entered_before
		game_entries += entries
		if pre != post - (ledger.exits() - exits_before) + entries:
			unbalanced_steps += 1
		if ledger.detached - detached_before != _director_removals(director) - removals_at:
			unexplained_detach_steps += 1
		pre_min = mini(pre_min, pre)
		pre_max = maxi(pre_max, pre)
		hazard_peak = maxi(hazard_peak, arena.hazards.get_child_count())
		# Replace exactly what left, then measure the crowd this tick simulates.
		var entered_at_top_up := ledger.entered
		var added := _top_up(arena, walker, cursor)
		cursor += added
		topped += added
		post = director.live_enemy_count()
		if post != pre + added or ledger.entered - entered_at_top_up != added:
			top_up_mismatches += 1
		if post != cap:
			short_steps += 1
		post_min = mini(post_min, post)
		post_max = maxi(post_max, post)
		var corpses := _corpses(container)
		corpses_max = maxi(corpses_max, corpses)
		living_min = mini(living_min, post - corpses)
		steps_done += 1
		_bot_step(arena, boss, 7.0)
	Input.action_release(&"shoot")
	_release_moves()
	var corpses_now := _corpses(container)
	ledger.detach()
	var thinned := int(director.enemies_thinned) - thinned_before
	var director_removed := _director_removals(director) - removals_before
	var queries := 0
	for enemy: Node in container.get_children():
		queries += int(enemy.get("crowd_motion_queries"))
	var planned: Dictionary = boss.get("attacks_planned") if is_instance_valid(boss) else {}
	var attacks := 0
	for key: Variant in planned:
		attacks += int(planned[key])
	var budget: Dictionary = director.terrain_budget.snapshot()
	print("STRESS seconds=%.1f steps=%d/%d post_min=%d post_max=%d pre_min=%d pre_max=%d living_min=%d corpses_max=%d topped_up=%d deaths=%d freed_dead=%d freed_alive=%d detached=%d thinned=%d game_entries=%d unbalanced_steps=%d attacks=%d planned=%s pieces=%d max_pieces=%d hazard_nodes_peak=%d hazards_created=%d motion_queries=%d terrain=%s step_usec_avg=%d step_usec_peak=%d"
		% [STRESS_SECONDS, steps_done, steps, post_min, post_max, pre_min, pre_max, living_min, corpses_max, topped,
		ledger.deaths, ledger.freed_dead, ledger.freed_alive, ledger.detached, thinned, game_entries, unbalanced_steps,
		attacks, str(planned), int(boss.get("pieces_requested")) if is_instance_valid(boss) else -1,
		int(boss.get("max_pieces_in_attack")) if is_instance_valid(boss) else -1, hazard_peak,
		int(arena.hazards.hazards_created) - created_before, queries, str(budget),
		roundi(float(total_usec) / float(maxi(steps_done, 1))), worst_usec])
	check(steps_done == steps, "the full %.0f s were measured under load (%d / %d steps)" % [STRESS_SECONDS, steps_done, steps])
	check(post_min == cap and post_max == cap and short_steps == 0,
		"every physics step simulated exactly 240 cap-counted actors (post %d..%d, %d short steps)" % [post_min, post_max,
		short_steps])
	check(pre_max <= cap and post_max <= cap and int(director.max_enemies) == 240, "never above the 240 cap")
	check(unbalanced_steps == 0,
		"every step's shortfall before replenishment (min %d) is exactly the recorded exits minus game entries" % pre_min)
	check(unexplained_detach_steps == 0 and ledger.detached == director_removed,
		"every detached actor is a director thinning / replacement (%d = %d)" % [ledger.detached, director_removed])
	check(top_up_mismatches == 0, "replenishment placed exactly the measured shortfall on every step")
	check(ledger.corpses_at_attach + ledger.deaths == ledger.freed_dead + ledger.detached_dead + corpses_now,
		"every genuine death left the container or is still a dying body (deaths %d, freed %d, detached %d, dying %d)"
		% [ledger.deaths, ledger.freed_dead, ledger.detached_dead, corpses_now])
	check(ledger.deaths > 0 and ledger.freed_dead > 0, "real enemy deaths occurred under load and were replaced (%d)"
		% ledger.deaths)
	check(attacks >= 3, "the hunter kept attacking under load (%d attacks)" % attacks)
	check(int(boss.get("pieces_requested")) > 0 and int(arena.hazards.hazards_created) - created_before > 0, "nonzero hazard budget use")
	check(int(boss.get("max_pieces_in_attack")) <= PursuerTuning.MAX_LIVE_PIECES, "<= 24 pieces per attack")
	check(hazard_peak <= 12, "HazardField node cap held (peak %d)" % hazard_peak)
	check(queries > 0, "nonzero crowd motion queries (real moves)")
	check(thinned > 0 and topped > 0, "the event's bounded thinning ran and was refilled")
	check(bool(boss.is_inside_tree()) and not bool(boss.get("is_dead")), "the hunter is never thinned or capped away")
	check(int(arena.bosses.bosses_spawned) == 1, "one hunter, no summons")


# ----------------------------------------------------------------- fights --

func _test_fights() -> void:
	begin("fights")
	var hunter_results: Array = []
	for build: Array in BUILDS:
		var measured: Dictionary = await _fight(build, true)
		print("FIGHT ", JSON.stringify(measured))
		hunter_results.append(measured)
		check(not measured.has("error"), "%s: the genuine hunter fight ran" % build[1])
		check(int(measured.get("ranks", 0)) == 15, "%s: all five three-rank skills were genuinely granted (%d ranks)" % [build[1], int(measured.get("ranks", 0))])
		check(is_equal_approx(float(measured.get("hp", 0.0)), HUNTER_HP), "%s: genuine 90000 HP (%.1f)" % [build[1],
			float(measured.get("hp", 0.0))])
		check(float(measured.get("damage", 0.0)) > 0.0 and int(measured.get("direct_hits", 0)) > 0,
			"%s: real weapon damage was dealt" % build[1])
		var planned: Dictionary = measured.get("attacks", {})
		check(not planned.is_empty() or bool(measured.get("killed", false)), "%s: the hunter performed real attacks" % build[1])
		check(not bool(measured.get("killed", false)) or int(measured.get("hunter_victories", 0)) == 1,
			"%s: a kill (if reached) went through the genuine victory path" % build[1])
		var baseline: Dictionary = await _fight(build, false)
		print("FIGHT ", JSON.stringify(baseline))
		check(is_equal_approx(float(baseline.get("hp", 0.0)), BASELINE_HP),
			"%s: the baseline is the real planned stage-2 Abomination (28800 HP, measured %.1f)" % [build[1],
			float(baseline.get("hp", 0.0))])
	var killed := 0
	for measured: Dictionary in hunter_results:
		if bool(measured.get("killed", false)):
			killed += 1
	print("FIGHT SUMMARY hunter_kills=%d/3 cap_s=%.0f (see LIMITATIONS: a scripted bot, one seed each)" % [killed, FIGHT_CAP_SECONDS])
	check(hunter_results.size() == 3, "three comparable measurements were produced")
	check(killed == 3, "all three legal builds defeat the actual hunter within the measured cap")
