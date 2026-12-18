extends SceneTree

# Independent core regression. Production code is loaded only after autoload
# registration; this file is a versioned test suite and never part of an
# export.
#
# Run (from the project root, after a fresh import):
#   <godot_console.exe> --headless --path . --audio-driver Dummy \
#       --script res://tests/regression/core_regression.gd
# Prints "COORDINATOR REGRESSION PASS checks=N"; exits 1 on the first failure.
# The GameProgress lease is taken before any scene is created, so the real
# runs below report to a temporary in-memory profile only.
const Characters := preload("res://scripts/characters/character_catalog.gd")
const Catalog := preload("res://scripts/upgrades/upgrade_catalog.gd")
var checks := 0

func check(value: bool, label: String) -> void:
	checks += 1
	if not value:
		push_error("COORD FAIL: " + label)
		quit(1)
		assert(value, label)

func frames(count: int):
	for index in range(count):
		await process_frame

func _initialize():
	call_deferred("run")

func run():
	var progress: Node = root.get_node("GameProgress")
	progress.begin_debug_lease()
	var state := RunState.new()
	check(state.get_capacity() == 1, "Cure capacity")
	state.collect_cure()
	check(state.register_hit() == RunState.HIT_CURED, "carried Cure prevention")
	check(state.infection_episode == 0 and not state.mutations.has_pending_choice(), "prevention no episode/mutation")
	for episode in range(1, 16):
		state.immunity_remaining = 0.0
		check(state.register_hit() == RunState.HIT_INFECTED, "episode starts")
		check(is_equal_approx(state.infection_duration, maxf(5.0, 30.0 - 3.0 * float(episode - 1))), "shrinking timer unchanged")
		check(state.register_hit() == RunState.HIT_IMMUNE, "global immunity")
		state.collect_cure()
	# MUTATION POOL: healing episodes 1, 3 and 6 made three milestones due;
	# the first frozen offer is accepted through its own token.
	check(state.mutations.due.size() == 3 and state.mutations.prepare_offer(), "three milestones due, first offer frozen")
	var picked: StringName = state.mutations.offer_ids()[0]
	check(state.mutations.commit(state.mutations.offer_token(), picked), "first offered mutation accepted")
	state.insight.set_rank(3)
	state.insight.try_discover(&"coordinator.persist", 3)
	# CHANGED CONTRACT (shared progression): Insight is the PERMANENT shared node; a
	# snapshot's per-run rank is ignored on restore (it can neither raise nor
	# lower the rank the run bound once at start). The restore fixture binds
	# permanent rank 2, deliberately different from the snapshot's rank 3.
	var restored := RunState.new()
	check(restored.insight.bind_permanent_rank(2) and restored.insight.get_rank() == 2,
		"permanent-rank restore fixture bound (rank 2)")
	check(restored.restore_snapshot(state.to_snapshot()), "current snapshot")
	check(restored.mutations.get_id() == picked and restored.mutations.due.size() == 2, "mutation pool restored")
	check(restored.insight.has_discovered(&"coordinator.persist"), "ledger restored")
	check(restored.insight.get_rank() == 2 and restored.insight.get_permanent_rank() == 2,
		"current snapshot keeps the frozen permanent Insight rank (snapshot rank 3 ignored)")
	for version in [1, 2, 3, 4]:
		var legacy := state.to_snapshot()
		legacy.version = version
		check(restored.restore_snapshot(legacy), "legacy supported")
		check(restored.insight.get_rank() == 2 and restored.insight.is_permanent_bound(),
			"legacy Insight compatibility: v%d keeps the frozen permanent rank" % version)
		check(restored.insight.has_discovered(&"coordinator.persist") == (version >= 4),
			"legacy Insight ledger: v%d restores the ledger only from version 4" % version)
	# Neutral rank: a run bound to permanent rank 0 is never raised by a
	# rank-3 snapshot (current or legacy v4); the ledger still restores.
	var neutral := RunState.new()
	check(neutral.insight.bind_permanent_rank(0) and neutral.insight.get_rank() == 0, "neutral restore fixture bound (rank 0)")
	for version in [4, RunState.SNAPSHOT_VERSION]:
		var ranked := state.to_snapshot()
		ranked.version = version
		check(neutral.restore_snapshot(ranked) and neutral.insight.get_rank() == 0
			and neutral.insight.has_discovered(&"coordinator.persist"),
			"neutral rank: a v%d snapshot with rank 3 grants no Insight" % version)
	# A rank-0 snapshot never lowers a permanent rank 3 either.
	var owned := RunState.new()
	check(owned.insight.bind_permanent_rank(3), "owned restore fixture bound (rank 3)")
	var unranked := state.to_snapshot()
	(unranked.insight as Dictionary).rank = 0
	check(owned.restore_snapshot(unranked) and owned.insight.get_rank() == 3, "a rank-0 snapshot never lowers the permanent rank")
	check(Catalog.validate().is_empty(), "upgrade catalog")
	for character in Characters.DEFINITIONS:
		# INSIGHT REWORK (deliberate expected-delta): Dune Sight is in every
		# pool, but only as the separate Insight card of a qualifying choice.
		var sight_pool := UpgradeState.new(character)
		check(sight_pool.check_rank_up(&"dune_sight") == UpgradeState.REASON_SOURCE_REQUIRED
			and sight_pool.check_insight_offer(&"dune_sight", {"insight": true, "insight_rank": 0, "insight_max": 3})
			== UpgradeState.OK_REASON, "Dune Sight pool card (qualifying source only)")
		var upgrades := UpgradeState.new(character)
		for step in range(120):
			var finite: Array[StringName] = []
			for id in upgrades.get_eligible_ids():
				if not upgrades.get_definition(id).is_uncapped():
					finite.append(id)
			if finite.is_empty():
				break
			check(upgrades.apply(finite[0]), "finite rank")
		# Five-skill build: the finite pool is exhausted by the selected build.
		check(upgrades.get_selected_count() == UpgradeState.MAX_SELECTED_SKILLS and upgrades.is_build_complete(),
			"five selected skills complete the build")
		check(upgrades.is_eligible(&"dune_mastery"), "Mastery availability")
		var damage := upgrades.stats.damage
		check(upgrades.apply(&"dune_mastery") and upgrades.stats.damage > damage, "Mastery growth")
		check(upgrades.stats.interval >= maxf(0.05, character.weapon.minimum_interval), "cadence cap")
	var cache: InsightDiscoveryDefinition = load("res://data/insight/memory_cache.tres")
	var shrine: InsightDiscoveryDefinition = load("res://data/insight/echo_shrine.tres")
	# INSIGHT REWORK (deliberate expected-delta): the cache and the shrine are
	# quest stations now (strict sequence, Shard bundles instead of direct XP
	# and the old guaranteed bonus level); tests/regression/insight_rework.gd
	# covers the full quest. Here: no direct grant path remains.
	check(cache.reward_kind == "quest" and shrine.reward_kind == "quest", "cache/shrine are quest stations")
	check(shrine.global_claim and cache.global_claim, "Echo Shrine / Memory Cache global claims")
	state = RunState.new()
	state.insight.set_rank(3)
	var model := InsightDiscoveryModel.new()
	check(not model.create_offer(cache, &"surface", Vector3.ZERO, state, Vector3.ZERO), "cache waits for its quest step")
	check(not model.create_offer(shrine, &"surface", Vector3.ZERO, state, Vector3.ZERO), "shrine waits for its quest step")
	check(state.total_xp == 0 and state.level == 1 and state.pending_level_ups == 0, "no direct XP or level grant")
	check(not model.create_offer(shrine, &"cistern", Vector3.ZERO, state, Vector3.ZERO), "Echo Shrine no cross-area farming")
	check(change_scene_to_file("res://scenes/ui/menus/title_screen.tscn") == OK, "title")
	await frames(3)
	# The selector stores stable msgids (auto-translated by the OptionButton);
	# the English text comes from localization/en.po.
	var endless_key: String = current_scene.mode_selector.get_item_text(0)
	var survival_key: String = current_scene.mode_selector.get_item_text(1)
	check(endless_key == "title.endless" and LocText.is_key(endless_key) and LocText.source(endless_key) == "Endless", "Endless label")
	check(survival_key == "title.survive_5_min" and LocText.is_key(survival_key) and LocText.source(survival_key) == "Survive 5 Min", "Survival label")
	current_scene._start_game()
	await frames(3)
	# Menu flow: Title -> MapSelection (confirm the ready Desert Dunes) ->
	# CharacterSelect (Play).
	check(current_scene.scene_file_path.ends_with("map_selection.tscn"), "Title Play opens the world selection")
	check(current_scene.confirm_highlighted(), "the Desert Dunes are confirmed")
	await frames(3)
	check(current_scene.scene_file_path.ends_with("character_select.tscn"), "Confirm opens the character selection")
	current_scene._play()
	await frames(5)
	check(current_scene.debug_hooks == null, "normal no cheats")
	current_scene.toggle_pause()
	check(paused, "pause")
	current_scene.leave_paused_run(true)
	await frames(8)
	check(not paused and current_scene.run_state.insight.get_rank() == 0, "real restart")
	current_scene.toggle_pause()
	current_scene.leave_paused_run(false)
	await frames(5)
	check(not paused and current_scene.scene_file_path.ends_with("title_screen.tscn"), "Back to Title")
	check(change_scene_to_file("res://scenes/debug/debug_arena.tscn") == OK, "debug fixture")
	await frames(8)
	var fixture = current_scene
	var arena = fixture.arena
	arena.debug_hooks.execute(&"insight", 3)
	arena.debug_hooks.execute(&"insight_probes")
	check(arena.get_node("InsightProbes").get_child_count() == 5, "original probes")
	# Insight quest: the shrine exists only after the real quest reached it.
	check(not String(arena.debug_hooks.execute(&"insight_quest", &"echo_shrine")).begins_with("Refused"),
		"fixture quest reaches the Echo Shrine through real claims")
	await frames(2)
	arena.debug_hooks.execute(&"insight_visit", &"echo_shrine")
	await frames(4)
	check(arena.flow_state == 8 and paused, "Echo Shrine menu")
	check(arena.discovery.menu.size.is_equal_approx(root.get_visible_rect().size), "full-screen overlay")
	fixture.reset_fixture()
	await frames(8)
	check(not paused and fixture.arena.run_state.insight.get_rank() == 0, "fixture reset")
	check(fixture.arena.discovery.model.pending.is_empty(), "reset clears pending offer")
	fixture.exit_fixture()
	await frames(5)
	check(not paused, "fixture exit")
	check(int(progress.results_committed) == 0 and progress.has_debug_lease(), "left runs commit no result; lease still held")
	progress.end_debug_lease()
	root.get_node("GameAudio").stop_all_sfx()
	root.get_node("GameAudio").stop_music(0.0)
	await frames(8)
	print("COORDINATOR REGRESSION PASS checks=", checks)
	quit()
