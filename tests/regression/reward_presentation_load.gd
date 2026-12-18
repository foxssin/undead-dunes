extends SceneTree

# ---------------------------------------------------------------------------
# REWARD PRESENTATION - LOAD / LIFECYCLE STRESS (functional bounds, not a
# frame-time benchmark; wall-clock numbers are printed as `info:` only):
#
#   churn      20,000 mixed queue operations (offers, duplicates, overflow,
#              pending reservations, cancels, epoch changes, drains): the
#              queue never exceeds its bounds, the key memory stays at
#              KEY_HISTORY, order and ownership invariants hold throughout
#   chests     40 real chest openings in ONE real arena, each through the
#              production path (try_open -> REVEAL -> Continue), with notices
#              interleaved: one payout per opening, one summary per opening,
#              one reveal view node, a bounded card pool, a bounded cue plan,
#              no node growth in GameUI. Every fifth chest (8 of 40) still
#              carries the RETIRED legacy "cure_slot" flag: shared progression
#              owns the pouch, so no chest ever raises the Cure capacity (it
#              stays at the unupgraded base pinned below) while each chest's
#              real Cure is still paid and stored
#   restarts   six Restart cycles with a notice waiting each time: exactly one
#              presenter and one reveal view alive, every waiting notice
#              released to the bounded banner, no pause or cue left behind
#
# Run (from the project root, after a fresh import):
#   <godot_console.exe> --path . --audio-driver Dummy --fixed-fps 60 \
#       --script res://tests/regression/reward_presentation_load.gd
# Prints "SECTION <name> checks=N", informational "info:" lines and
# "REWARD PRESENTATION LOAD checks=N failures=M sections=K/K"; exits 1 on any
# failure or incomplete section.
# ---------------------------------------------------------------------------

const Queue := preload("res://scripts/rewards/reward_presentation_queue.gd")
const Model := preload("res://scripts/rewards/reward_presentation_model.gd")
const Notices := preload("res://scripts/rewards/reward_notice_model.gd")
const Fixture := preload("res://tests/support/reward_reveal_fixture.gd")
const ARENA_SCENE := "res://scenes/run/arena.tscn"
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
const FLOW_PLAYING := 0
const FLOW_UPGRADE := 2
const FLOW_MUTATION := 7
const FLOW_REVEAL := 11
const CHEST_RUNS := 40
# Chests whose request still sets the retired "cure_slot" flag (index % 5 == 0).
const STALE_SLOT_RUNS := 8
# Pinned independently of production: the isolated fixture (fresh in-memory
# local profile, no shared nodes bought, standard run rules) carries ONE Cure.
const BASE_CURE_CAPACITY := 1
const RESTARTS := 6
const SECTION_MINIMUMS := {"churn": 12, "chests": 12, "restarts": 14}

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


func frames(count: int = 2) -> void:
	for index in range(count):
		await process_frame


func _initialize() -> void:
	_run_suite.call_deferred()


func _run_suite() -> void:
	# This is a rendered UI lifecycle stress fixture. Godot 4.7.2's dummy
	# rendering backend crashes in the repeated menu-layout sequence; never
	# silently skip assertions or treat a headless invocation as a pass.
	if DisplayServer.get_name() == "headless":
		print("REWARD PRESENTATION LOAD requires a rendering device; rerun without --headless")
		quit(2)
		return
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
	gp.begin_debug_lease({"store": MemoryProfileStore.new(ProfileOwner.local_owner()), "notifications": true})
	gl.set_locale_now("en")
	_test_churn()
	await _test_chests()
	await _test_restarts()
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(6)
	session.selected_character = saved_character
	session.selected_mode = saved_mode
	gp.end_debug_lease()
	ga.debug_persistence_leases = maxi(0, int(ga.debug_persistence_leases) - 1)
	gl.end_debug_lease()
	gi.end_debug_lease()
	ga.stop_all_sfx()
	ga.stop_music(0.0)
	await create_timer(0.3, true, false, true).timeout
	# Fixed-FPS simulation may outrun the real audio mixer (test cleanup only).
	for _drain in range(5):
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
	print("REWARD PRESENTATION LOAD checks=%d failures=%d sections=%d/%d" % [checks, failures, complete,
		SECTION_MINIMUMS.size()])
	quit(0 if failures == 0 and complete == SECTION_MINIMUMS.size() else 1)


func _file_stamps() -> Dictionary:
	var result := {}
	for path: String in PERSISTED:
		result[path] = FileAccess.get_sha256(path) if FileAccess.file_exists(path) else "missing"
	return result


# ------------------------------------------------------------------ churn --

func _test_churn() -> void:
	begin("churn")
	var queue := Queue.new(1)
	var rng := RandomNumberGenerator.new()
	rng.seed = 90210
	var max_size := 0
	var order_ok := true
	var bound_ok := true
	var pending_never_shown := true
	var started := Time.get_ticks_usec()
	var chest_index := 0
	for step in range(20000):
		var roll := rng.randi_range(0, 9)
		if roll <= 3:
			queue.offer({"key": "unlock:k%d" % rng.randi_range(0, 120), "scope": Queue.SCOPE_PERMANENT, "kind": Queue.KIND_WORLD})
		elif roll == 4:
			chest_index += 1
			var entry := Model.chest_entry(chest_index, queue.epoch, 1)
			if queue.offer(entry) == Queue.OFFER_ACCEPTED and rng.randi_range(0, 3) > 0:
				queue.complete(String(entry.key), {"outcome": {"levels": 1}})
		elif roll == 5:
			var head := queue.current()
			pending_never_shown = pending_never_shown and (head.is_empty() or not bool(head.get("pending", false)))
			queue.pop_current()
		elif roll == 6:
			queue.drop_head_if_pending()
		elif roll == 7:
			queue.drain_permanent()
		elif roll == 8 and rng.randi_range(0, 19) == 0:
			queue.advance_epoch()
		else:
			queue.pop_current()
		max_size = maxi(max_size, queue.size())
		bound_ok = bound_ok and queue.size() <= Queue.MAX_ENTRIES and queue.count(Queue.SCOPE_RUN) <= Queue.MAX_RUN_ENTRIES \
			and queue.count(Queue.SCOPE_PERMANENT) <= Queue.MAX_PERMANENT_ENTRIES and queue.remembered_keys() <= Queue.KEY_HISTORY
		var seen_permanent := false
		for key in queue.keys():
			var permanent := key.begins_with("unlock:")
			if seen_permanent and not permanent:
				order_ok = false
			seen_permanent = seen_permanent or permanent
	var elapsed_ms := float(Time.get_ticks_usec() - started) / 1000.0
	print("info: churn 20000 operations in %.1f ms (informational, never asserted)" % elapsed_ms)
	var snapshot := queue.snapshot()
	check(bound_ok, "every bound held after every operation")
	check(max_size <= Queue.MAX_ENTRIES and int(snapshot.peak) <= Queue.MAX_ENTRIES, "peak size within MAX_ENTRIES (%d)" % max_size)
	check(order_ok, "run summaries always precede permanent notices")
	check(pending_never_shown, "a pending reservation was never the presented head")
	check(queue.remembered_keys() == Queue.KEY_HISTORY, "the key memory is full but bounded")
	check(int(snapshot.accepted) > 500, "the churn really accepted entries (%d)" % int(snapshot.accepted))
	check(int(snapshot.duplicates) > 100, "duplicates were refused (%d)" % int(snapshot.duplicates))
	check(int(snapshot.overflow) > 0, "overflow happened and was refused (%d)" % int(snapshot.overflow))
	check(int(snapshot.stale) == 0, "no stale offer (offers use the current epoch)")
	check(int(snapshot.released_permanent) > 0 and int(snapshot.discarded_run) > 0, "drains and epoch discards ran")
	queue.close()
	check(queue.offer({"key": "unlock:late", "scope": Queue.SCOPE_PERMANENT, "kind": Queue.KIND_WORLD}) == Queue.OFFER_CLOSED,
		"a closed queue refuses everything")
	var cue_bound := true
	for count in range(0, 64):
		cue_bound = cue_bound and Model.cue_plan(Queue.KIND_CHEST, count).size() <= 2 + Model.MAX_CARD_CUES
	check(cue_bound, "the cue plan is bounded for any card count")


# ----------------------------------------------------------------- chests --

func _new_arena() -> Node:
	paused = false
	session.selected_mode = 0
	session.selected_character = 0
	session.selected_map_id = &"desert_dunes"
	var arena: Node = (load(ARENA_SCENE) as PackedScene).instantiate()
	arena.set("travel_fade_seconds", 0.0)
	for property in ["upgrade_seed", "loot_seed", "spawn_seed", "boss_seed", "oasis_seed", "area_seed", "mutation_seed"]:
		arena.set(property, 777)
	change_scene_to_node(arena)
	await frames(4)
	arena.director.spawning_enabled = false
	arena.player.set_physics_process(false)
	arena.run_state.immunity_remaining = 1.0e6
	root.gui_release_focus()
	return arena


func _resolve(arena: Node) -> void:
	for attempt in range(40):
		var state := int(arena.flow_state)
		if state == FLOW_PLAYING:
			return
		if state == FLOW_REVEAL:
			Fixture.settle(arena)
		elif state == FLOW_UPGRADE and not (arena.level_ups.current_offer as Array).is_empty():
			arena.level_ups.choose(arena.level_ups.current_offer[0])
		elif state == FLOW_MUTATION:
			arena.mutation.choose(arena.mutation.get_offer_token(), MutationState.DECLINE)
		else:
			await frames(1)
		# Modal entry/rebuild is deferred; drain it before choosing the new menu.
		await frames(2)


func _ultimate_notice(id: StringName) -> Dictionary:
	var notice: Dictionary = (Notices.build({}, [id], gp.get_catalog()).notices as Array)[0]
	notice["store_token"] = int(gp.get("_store_token"))
	return notice


func _test_chests() -> void:
	begin("chests")
	var arena: Node = await _new_arena()
	var reveal: Object = arena.reward_reveal
	var chests: Node = arena.reward_chests
	var ui_children_before: int = arena.game_ui.get_child_count()
	var max_cards := 0
	var opened := 0
	var notices := 0
	var started := Time.get_ticks_usec()
	var ultimates: Array[StringName] = [&"sun_lance", &"gravity_core", &"crossfire", &"dragon_breath", &"titan_scythe",
		&"last_harvest"]
	# Shared progression owns the pouch: pin the unupgraded start on this
	# isolated fixture before any chest (no run-only slot exists any more).
	var state: RunState = arena.run_state
	var meta: Dictionary = state.get_meta_supplies()
	check(arena.meta_build.is_shared_neutral() and int(arena.meta_build.cure_capacity()) == BASE_CURE_CAPACITY
		and int(state.rules.cure_capacity) == BASE_CURE_CAPACITY, "the isolated fixture is unupgraded (base pouch, base rules)")
	check(bool(meta.bound) and int(meta.capacity) == BASE_CURE_CAPACITY and int(meta.starting_cures) == 0,
		"the shared supplies were bound once at the base pouch, no packed Cure")
	check(state.get_capacity() == BASE_CURE_CAPACITY, "the run starts at the base capacity (%d)" % state.get_capacity())
	var slots_dropped_before: int = chests.model.legacy_slots_dropped
	var outcomes: Array[Dictionary] = []
	var on_opened := func(_chest_id: int, outcome: Dictionary) -> void: outcomes.append(outcome)
	chests.opened.connect(on_opened)
	var stale_attempts := 0
	var stale_paid := 0
	var reserve_ok := true
	var capacity_ok := true
	var cure_ok := true
	var first_bad := -1
	for index in range(CHEST_RUNS):
		var reward := {"cures": 1, "cure_source": &"boss"}
		if index % 2 == 0:
			reward["levels"] = 1
		var stale := index % 5 == 0
		if stale:
			# Retired legacy input: must be dropped, never grant capacity.
			reward["cure_slot"] = true
			stale_attempts += 1
		var point: Vector3 = arena.player.global_position + Vector3(1.5, 0.0, 0.0)
		var id: int = chests.model.reserve("load:%d" % index, &"test", arena.get_area_id(), point, reward)
		var owed: Dictionary = chests.model.reward_of(id) if id > 0 else {}
		if id <= 0 or owed.is_empty() or bool(owed.cure_slot) or int(owed.cures) != 1:
			reserve_ok = false
		if id > 0 and chests.model.mark_placed(id, point):
			chests._build_node(id, point)
		if index % 7 == 0 and notices < ultimates.size():
			if bool(reveal.call("offer_notice", _ultimate_notice(ultimates[notices]))):
				notices += 1
		# Empty pouch so this chest's Cure must be STORED (checked below,
		# before the next iteration resets it).
		state.cures = 0
		var capacity_before := state.get_capacity()
		var outcomes_before := outcomes.size()
		root.gui_release_focus()
		if chests.try_open():
			opened += 1
			# The payout is synchronous inside try_open: read the real result now.
			var paid: Dictionary = {}
			if outcomes.size() == outcomes_before + 1:
				paid = outcomes[outcomes_before]
			var details: Array = paid.get("cure_details", [])
			var this_cure: bool = not paid.is_empty() and not bool(paid.slot) and paid.cures == [RunState.PICKUP_STORED] \
				and details.size() == 1 and int(details[0].cures) == 1 and int(details[0].capacity) == BASE_CURE_CAPACITY \
				and state.cures == 1
			var this_capacity: bool = capacity_before == BASE_CURE_CAPACITY and state.get_capacity() == BASE_CURE_CAPACITY
			cure_ok = cure_ok and this_cure
			capacity_ok = capacity_ok and this_capacity
			if (not this_cure or not this_capacity) and first_bad < 0:
				first_bad = index
			if stale and this_cure and this_capacity:
				stale_paid += 1
			reveal.call("open_modal")
			max_cards = maxi(max_cards, (reveal.view.call("visible_cards") as Array).size())
		await _resolve(arena)
		if state.get_capacity() != BASE_CURE_CAPACITY:
			capacity_ok = false
			first_bad = index if first_bad < 0 else first_bad
		chests.advance(1.0)
	chests.opened.disconnect(on_opened)
	var elapsed_ms := float(Time.get_ticks_usec() - started) / 1000.0
	print("info: %d chest reveals + %d notices in %.1f ms wall clock (informational)" % [opened, notices, elapsed_ms])
	check(opened == CHEST_RUNS, "every chest opened through the production path (%d)" % opened)
	check(int(chests.model.payout_count) == opened and int(chests.presented_openings) == opened, "one payout and one summary each")
	check(int(reveal.chests_presented) == opened, "every summary was presented once")
	check(int(reveal.notices_presented) == notices and notices == ultimates.size(), "every interleaved notice was presented once")
	check(int(reveal.chest_refusals) == 0, "no reservation was refused")
	check(max_cards <= 4 and (reveal.view.get("cards") as Array).size() <= 4, "a bounded card pool (%d)" % max_cards)
	check(arena.game_ui.get_child_count() == ui_children_before, "no node growth in GameUI")
	check(int(reveal.cues_played) + int(reveal.cues_refused) + int(reveal.cues_skipped)
		<= opened * (2 + Model.MAX_CARD_CUES) + notices, "bounded cue requests")
	check(int(arena.flow_state) == FLOW_PLAYING and not paused, "back to PLAYING, unpaused")
	check(bool((reveal.queue as Object).call("is_empty")), "nothing left queued")
	check(reserve_ok, "every request was accepted owing exactly one Cure and no slot (legacy flag dropped)")
	check(stale_attempts == STALE_SLOT_RUNS and int(chests.model.legacy_slots_dropped) - slots_dropped_before
		== STALE_SLOT_RUNS, "all %d stale cure_slot requests were dropped at reservation" % STALE_SLOT_RUNS)
	check(capacity_ok, "no chest (stale cure_slot or not) changed the capacity (first bad index %d)" % first_bad)
	check(cure_ok and outcomes.size() == opened, "every opening really stored its Cure (first bad index %d)" % first_bad)
	check(stale_paid == STALE_SLOT_RUNS, "each stale cure_slot chest still paid its real Cure (%d/%d)"
		% [stale_paid, STALE_SLOT_RUNS])
	check(state.get_capacity() == BASE_CURE_CAPACITY and int(state.get_meta_supplies().capacity) == BASE_CURE_CAPACITY,
		"the final capacity is exactly the unupgraded base (%d), no run-only slot" % state.get_capacity())
	check(int(chests.model.live_count()) == 0, "no chest left")


# --------------------------------------------------------------- restarts --

func _test_restarts() -> void:
	begin("restarts")
	var arena: Node = await _new_arena()
	var released_before: int = gp.notices_released
	var nodes_before := 0
	var ultimates: Array[StringName] = [&"sun_lance", &"gravity_core", &"crossfire", &"dragon_breath", &"titan_scythe",
		&"last_harvest"]
	for cycle in range(RESTARTS):
		var reveal: Object = arena.reward_reveal
		check(bool(gp.has_notice_presenter()), "cycle %d: one presenter registered" % cycle)
		paused = true
		reveal.call("offer_notice", _ultimate_notice(ultimates[cycle % ultimates.size()]))
		paused = false
		arena.toggle_pause()
		arena.leave_paused_run(true)
		await frames(8)
		var fresh: Node = current_scene
		var views := 0
		for child in fresh.game_ui.get_children():
			if String(child.name).begins_with("RewardRevealView"):
				views += 1
		check(fresh != arena and views == 1 and not paused, "cycle %d: a fresh arena with one reveal view, unpaused" % cycle)
		arena = fresh
		arena.director.spawning_enabled = false
		if cycle == 1:
			nodes_before = int(Performance.get_monitor(Performance.OBJECT_NODE_COUNT))
	var nodes_after := int(Performance.get_monitor(Performance.OBJECT_NODE_COUNT))
	print("info: node count after restarts %d (cycle-1 baseline %d; informational)" % [nodes_after, nodes_before])
	check(int(gp.notices_released) == released_before + RESTARTS, "every waiting notice was released to the banner")
	check((gp.banner.queue as Array).size() <= 8, "the banner queue stays bounded")
	check(not (ga.get_playing_sfx() as Array).has(&"reward_unlock"), "no stinger was left playing")
	arena.toggle_pause()
	paused = false
