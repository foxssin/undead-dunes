extends SceneTree

# ---------------------------------------------------------------------------
# SHARED PROGRESSION GAMEPLAY (package 2b, docs/SHARED_PROGRESSION.md): the
# frozen shared effects in REAL composed arenas (the shipped arena scene,
# real controllers, real menus, real interaction paths). Headless.
# Worker-written; the coordinator imports and executes it.
#
#   supplies  all three characters x Endless / Survive 5 / Survive 15 with a
#             pouch of 3 (ranks bought by different payers) and a Packed
#             Cure: capacity 3 and EXACTLY one carried Cure at the start,
#             never a pickup / recovery / XP / currency; capacity 1 / 2 /
#             retained 2 and packed 0 / 1 combinations; pause, level-up
#             choice, travel, snapshot restore and a second bind never
#             refill; consumption and collection unchanged; Restart is a new
#             run (one packed Cure again); purchase / respec refused while
#             the run is active
#   insight   permanent Insight 0 / 1 / 2 / 3 bound at run start with an
#             EMPTY quest ledger; chest / bonus / forced-card / snapshot
#             paths never raise it; Timed Survival keeps optional events off
#             (no stations, no objective) even at Insight 3; no Saint
#   rerolls   a fresh profile is LOCKED on all three characters: the menu
#             button, its emission, the direct controller call and the
#             disabled-button path refuse before any RNG / offer / version /
#             XP / choice change and without the select sound; owned: exactly
#             three successful rerolls per run across level-ups and a chest
#             bonus level, kept across travel, fresh after Restart; a retained
#             legacy right works; a live run never hot-swaps (profile edits,
#             a second bind); respec + new run relocks
#   cistern   a genuine Cistern clear + chest opening pays 100 Coins and
#             2 Skill Points ONCE to the run's character (reveal + receipt +
#             result line); reopening / replays / forged identities pay
#             nothing; a 1/1 pouch keeps the normal ground overflow while a
#             bought pouch stores it; a debug (tainted) run pays nothing and
#             shows no currency
#
# Each section prints "SECTION <name>" and "SECTION <name> checks=N"; a
# section below its minimum fails as "FAIL: SECTION INCOMPLETE". Summary:
# "SHARED PROGRESSION GAMEPLAY checks=N failures=M sections=K/4"; exit 1 on
# any failure. A missing arena piece is a REQUIRED failure and the section
# returns early (no endless wait).
#
# Run: <godot_console.exe> --headless --path . --audio-driver Dummy \
#          --script res://tests/regression/shared_progression_gameplay.gd
# All four persistence leases; in-memory profile stores; real files compared
# by SHA-256.
# ---------------------------------------------------------------------------

const SharedFixture := preload("res://tests/support/shared_progression_fixture.gd")
const RevealFixture := preload("res://tests/support/reward_reveal_fixture.gd")
const Shared := preload("res://scripts/progression/profiles/profile_shared_progression.gd")
# The result screen uses autoloads (GameLocale), so it is loaded at runtime after autoload registration, never preloaded.
const GAME_OVER_PATH := "res://scripts/ui/menus/game_over.gd"
const ARENA_SCENE := "res://scenes/run/arena.tscn"
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
const SECTION_MINIMUMS := {"supplies": 60, "insight": 22, "rerolls": 40, "cistern": 26}
const CHARACTER_IDS: Array[StringName] = [&"gunslinger", &"desert_reaper", &"scattergunner"]
const MODES := [0, 1, 2]
const FLOW_PLAYING := 0
const FLOW_UPGRADE := 2
const FLOW_RESULT := 3
const FLOW_REVEAL := 11
const TRIAL_WAVE := 2
const TRIAL_COMPLETE := 4
const CAPACITY := &"shared.cure_capacity"
const START := &"shared.starting_cure"
const INSIGHT := &"shared.insight"
const REROLLS := &"shared.rerolls"
const INSIGHT_CARD := &"dune_sight"

var checks := 0
var failures := 0
var section := ""
var section_counts := {}
var sections_complete := 0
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


func require(value: bool, label: String) -> bool:
	check(value, "REQUIRED: " + label)
	return value


func begin_section(section_name: String) -> void:
	section = section_name
	section_counts[section_name] = 0
	print("SECTION ", section_name)


func end_section() -> void:
	var count := int(section_counts.get(section, 0))
	print("SECTION %s checks=%d" % [section, count])
	if count < int(SECTION_MINIMUMS.get(section, 1)):
		failures += 1
		print("FAIL: SECTION INCOMPLETE %s (%d < %d)" % [section, count, int(SECTION_MINIMUMS.get(section, 1))])
	else:
		sections_complete += 1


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
	var saved_accumulated := Input.use_accumulated_input
	Input.use_accumulated_input = false
	gi.begin_debug_lease()
	gl.begin_debug_lease()
	ga.debug_persistence_leases += 1
	gp.begin_debug_lease()
	gi.reset_settings()
	gi._on_keyboard_mouse_activity()
	gl.set_locale_now("en")
	begin_section("supplies")
	await _test_supplies()
	end_section()
	begin_section("insight")
	await _test_insight()
	end_section()
	begin_section("rerolls")
	await _test_rerolls()
	end_section()
	begin_section("cistern")
	await _test_cistern()
	end_section()
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(6)
	session.selected_character = saved_character
	session.selected_mode = saved_mode
	gi.reset_settings()
	gp.end_debug_lease()
	gl.end_debug_lease()
	gi.end_debug_lease()
	ga.debug_persistence_leases = maxi(0, int(ga.debug_persistence_leases) - 1)
	ga.stop_all_sfx()
	ga.stop_music(0.0)
	Input.use_accumulated_input = saved_accumulated
	section = "teardown"
	check(_file_stamps() == stamps, "the real input/locale/audio/progress files are byte-identical (SHA-256)")
	await create_timer(0.3, true, false, true).timeout
	print("SHARED PROGRESSION GAMEPLAY checks=%d failures=%d sections=%d/%d" % [checks, failures, sections_complete,
		SECTION_MINIMUMS.size()])
	quit(0 if failures == 0 and sections_complete == SECTION_MINIMUMS.size() else 1)


# ---------------------------------------------------------------- helpers --

func _file_stamps() -> Dictionary:
	var result := {}
	for path: String in PERSISTED:
		result[path] = FileAccess.get_sha256(path) if FileAccess.file_exists(path) else "missing"
	return result


func frames(count: int = 3) -> void:
	for index in range(count):
		await process_frame


func fresh_lease(points: int = 40) -> void:
	# A new in-memory profile; every character earned `points` Skill Points.
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(4)
	gp.end_debug_lease()
	gp.begin_debug_lease({"store": MemoryProfileStore.new(ProfileOwner.local_owner())})
	for character_id in CHARACTER_IDS:
		gp.get_profile().economy.credit_units(character_id, points * 1800)


func retain(node_id: StringName, rank: int, provenance: String) -> bool:
	# A free retained floor exactly as the one-time migration records it.
	return gp.get_profile().shared_progression.set_retained(node_id, rank, provenance)


func new_arena(character_index: int, mode: int = 0, debug: bool = false) -> Node:
	paused = false
	session.selected_character = character_index
	session.selected_mode = mode
	var scene := load(ARENA_SCENE) as PackedScene
	if scene == null:
		return null
	var arena: Node = scene.instantiate()
	arena.set("travel_fade_seconds", 0.0)
	arena.set("upgrade_seed", 6262)
	arena.set("area_seed", 77)
	for property in ["spawn_seed", "loot_seed", "boss_seed", "oasis_seed", "mutation_seed"]:
		arena.set(property, 6363)
	if debug:
		arena.set("debug_fixture", true)
	change_scene_to_node(arena)
	await frames(5)
	if arena.get("run_state") == null or arena.get("level_ups") == null:
		return null
	arena.director.spawning_enabled = false
	arena.run_state.immunity_remaining = 1.0e6
	root.gui_release_focus()
	return arena


func open_level_up(arena: Node) -> bool:
	arena.run_state.grant_bonus_level()
	arena.check_level_up()
	await frames(4)
	return int(arena.flow_state) == FLOW_UPGRADE and bool(arena.upgrade_menu.visible)


func resolve(arena: Node) -> void:
	# Resolve every queued choice with an ordinary card.
	for attempt in range(60):
		if int(arena.flow_state) == FLOW_PLAYING:
			return
		await frames(2)
		if int(arena.flow_state) == FLOW_REVEAL:
			RevealFixture.settle(arena)
		if int(arena.flow_state) == FLOW_UPGRADE and not arena.level_ups.current_offer.is_empty():
			for id: StringName in arena.level_ups.current_offer:
				if id != INSIGHT_CARD:
					arena.level_ups.choose(id)
					break
		elif int(arena.flow_state) == 7:
			arena.mutation.choose(arena.mutation.get_offer_token(), MutationState.DECLINE)


func rng_facts(arena: Node) -> Array:
	var lu: Node = arena.level_ups
	return [lu.rng.state, lu.reroll_rng.state, lu.current_offer.duplicate(), lu.offer_version, lu.rerolls_left,
		arena.run_state.pending_level_ups, arena.run_state.xp, arena.run_state.level, arena.run_state.choice_serial()]


func restart(arena: Node) -> Node:
	# The real pause-menu Restart (a NEW run in a new arena).
	arena.toggle_pause()
	arena.leave_paused_run(true)
	await frames(8)
	var fresh: Node = current_scene
	if fresh == null or fresh == arena or fresh.get("run_state") == null:
		return null
	fresh.director.spawning_enabled = false
	fresh.run_state.immunity_remaining = 1.0e6
	return fresh


# --------------------------------------------------------------- supplies --

func _test_supplies() -> void:
	# Pouch 3 (rank 1 by one payer, rank 2 by another) + Packed Cure (a third
	# payer): every character in every mode.
	for mode: int in MODES:
		for index in range(3):
			await fresh_lease()
			var payers: Array[StringName] = [CHARACTER_IDS[(index + 1) % 3], CHARACTER_IDS[(index + 2) % 3], CHARACTER_IDS[index]]
			var bought := SharedFixture.grant_paid(gp, CAPACITY, payers[0], 1) and SharedFixture.grant_paid(gp, CAPACITY, payers[1], 1) \
				and SharedFixture.grant_paid(gp, START, payers[2], 1)
			var mode_arena: Node = await new_arena(index, mode)
			var tag := "%s mode %d" % [CHARACTER_IDS[index], mode]
			if not require(bought and mode_arena != null, "%s: shared purchases and arena" % tag):
				return
			var mode_state: RunState = mode_arena.run_state
			check(mode_state.get_capacity() == 3 and mode_state.cures == 1, "%s: pouch 3, exactly ONE packed Cure" % tag)
			check(mode_state.starting_cures_granted == 1 and mode_state.cures_collected == 0 and mode_state.cures_used == 0
				and mode_state.total_xp == 0, "%s: the packed Cure is no pickup, recovery or XP" % tag)
			check(mode_state.is_meta_bound() and bool(mode_arena.level_ups.is_reroll_permission_bound())
				and not bool(mode_arena.level_ups.rerolls_permitted), "%s: the frozen policy is bound (rerolls not owned)" % tag)
			var earned: Dictionary = gp.get_run_economy(mode_arena.progress_run)
			check(int(earned.coins) == 0 and int(earned.points) == 0, "%s: no currency from the start" % tag)
			check(mode_arena.meta_build.cure_capacity() == 3 and mode_arena.meta_build.starting_cures() == 1
				and mode_arena.meta_build.character_id() == CHARACTER_IDS[index], "%s: the run's frozen build" % tag)
	# Smaller combinations (Endless, Gunslinger).
	var combos := [
		["fresh", 1, 0], ["retained Cistern floor", 2, 0], ["packed only", 1, 1], ["pouch 2 + packed", 2, 1],
	]
	for combo: Array in combos:
		await fresh_lease()
		match String(combo[0]):
			"retained Cistern floor":
				retain(CAPACITY, 1, Shared.RETAINED_CISTERN_CLEAR)
			"packed only":
				SharedFixture.grant_paid(gp, START, &"desert_reaper", 1)
			"pouch 2 + packed":
				SharedFixture.grant_paid(gp, CAPACITY, &"scattergunner", 1)
				SharedFixture.grant_paid(gp, START, &"gunslinger", 1)
		var combo_arena: Node = await new_arena(0)
		if not require(combo_arena != null, "%s arena" % combo[0]):
			return
		check(combo_arena.run_state.get_capacity() == int(combo[1]) and combo_arena.run_state.cures == int(combo[2]),
			"%s: capacity %d, carried %d at the start" % [combo[0], int(combo[1]), int(combo[2])])
		combo_arena.refresh_hud()
		check(String(combo_arena.hud.cure_label.text).replace(" ", "").contains("/%d" % int(combo[1])),
			"%s: the HUD shows the pouch size" % combo[0])
	# Behaviour inside one run (pouch 3 + packed).
	await fresh_lease()
	SharedFixture.grant_paid(gp, CAPACITY, &"gunslinger", 2)
	SharedFixture.grant_paid(gp, START, &"gunslinger", 1)
	var arena: Node = await new_arena(0)
	if not require(arena != null, "behaviour arena"):
		return
	var state: RunState = arena.run_state
	arena.toggle_pause()
	await frames(2)
	arena.toggle_pause()
	await frames(2)
	check(state.cures == 1, "pause / resume never refills")
	check(await open_level_up(arena), "a level-up choice opens")
	await resolve(arena)
	check(state.cures == 1, "a level-up choice never refills")
	check(not state.bind_meta_supplies(3, 1) and state.cures == 1, "a second bind (same run) is refused")
	check(state.restore_snapshot(state.to_snapshot()) and state.cures == 1 and state.get_capacity() == 3,
		"a same-run snapshot restore keeps exactly the carried Cure")
	arena.travel.debug_enabled = true
	if bool(arena.travel.debug_travel_now(true)):
		await frames(8)
		check(arena.get_area_id() == &"cistern" and state.cures == 1 and state.get_capacity() == 3, "travel never refills")
		var trial: Node = arena.encounters[0] if not arena.encounters.is_empty() else null
		if trial != null:
			trial.wave_plan = [[{"id": "walker", "count": 1}]]
	else:
		check(false, "REQUIRED: debug travel to the Cistern")
	state.immunity_remaining = 0.0
	check(state.register_hit() == RunState.HIT_CURED and state.cures == 0, "the packed Cure is consumed by a hit as usual")
	state.immunity_remaining = 1.0e6
	await frames(4)
	check(state.cures == 0, "nothing refills it afterwards")
	check(state.collect_cure() == RunState.PICKUP_STORED and state.collect_cure() == RunState.PICKUP_STORED
		and state.collect_cure() == RunState.PICKUP_STORED and state.cures == 3, "three found Cures fill the pouch of 3")
	check(state.collect_cure() == RunState.PICKUP_FULL and state.cures == 3, "a fourth stays on the ground (full)")
	check(state.trade_stored_cure() and state.cures == 2 and state.cures_traded == 1, "an Offering trade works as before")
	# Gates during the active run.
	var text := ProfileCodec.encode(gp.get_profile())
	var during: Dictionary = gp.purchase_shared_node(&"desert_reaper", INSIGHT)
	var during_respec: Dictionary = gp.respec_shared()
	check(StringName(during.reason) == &"run_active" and StringName(during_respec.reason) == &"run_active"
		and ProfileCodec.encode(gp.get_profile()) == text, "buy / respec are refused while the run is active")
	arena.toggle_pause()
	check(StringName(gp.purchase_shared_node(&"desert_reaper", INSIGHT).reason) == &"run_active", "also while paused")
	arena.toggle_pause()
	# Restart = a new run: exactly one packed Cure again.
	var fresh: Node = await restart(arena)
	if not require(fresh != null, "Restart built a new arena"):
		return
	check(fresh.run_state.cures == 1 and fresh.run_state.get_capacity() == 3 and fresh.run_state.starting_cures_granted == 1,
		"Restart is a new run: one packed Cure again, pouch 3")


# ---------------------------------------------------------------- insight --

func _test_insight() -> void:
	for rank in range(4):
		await fresh_lease()
		var ok := true
		if rank > 0:
			ok = SharedFixture.grant_paid(gp, INSIGHT, CHARACTER_IDS[rank % 3], rank)
		var arena: Node = await new_arena(rank % 3)
		if not require(ok and arena != null, "Insight %d arena" % rank):
			return
		var insight: InsightState = arena.run_state.insight
		check(insight.get_rank() == rank and insight.is_permanent_bound() and insight.get_permanent_rank() == rank,
			"Insight %d is bound at run start" % rank)
		check((insight.to_snapshot().discoveries as Array).is_empty() and insight.quest.owed_rewards().is_empty()
			and not insight.quest.is_completed(&"lost_tracks") and not insight.quest.is_completed(&"memory_cache"),
			"Insight %d: a fresh, EMPTY quest ledger (nothing pre-completed or paid)" % rank)
		check(not bool(arena.bosses.is_optional_event_active()), "Insight %d: no Saint is summoned" % rank)
		if rank == 3:
			# Chest / bonus / forced card / snapshot never move it.
			arena.run_state.grant_bonus_level(&"cistern_chest", true)
			arena.check_level_up()
			await frames(4)
			var lu: Node = arena.level_ups
			check(int(arena.flow_state) == FLOW_UPGRADE and not bool(lu.offer_context.get("insight", true))
				and not lu.current_offer.has(INSIGHT_CARD), "a 'qualifying' legacy chest level offers no Insight card")
			var forced: Array[StringName] = [INSIGHT_CARD]
			lu.current_offer = forced
			lu._present()
			await frames(2)
			var pending: int = arena.run_state.pending_level_ups
			lu.choose(INSIGHT_CARD)
			await frames(2)
			check(insight.get_rank() == 3 and arena.run_state.pending_level_ups == pending and int(lu.insight_grants) == 0,
				"a forced Insight card grants nothing and consumes nothing")
			var cleared: Array[StringName] = []
			lu.current_offer = cleared
			lu.present_next()
			await resolve(arena)
			check(insight.restore_snapshot({"version": 2, "rank": 0, "discoveries": []}) and insight.get_rank() == 3,
				"a snapshot cannot lower the permanent rank")
	# Timed Survival: optional events stay off even at Insight 3.
	await fresh_lease()
	SharedFixture.grant_paid(gp, INSIGHT, &"gunslinger", 3)
	for mode: int in [1, 2]:
		var timed: Node = await new_arena(0, mode)
		if not require(timed != null, "timed mode %d arena" % mode):
			return
		paused = true
		for step in range(30):
			timed.advance_frame(1.0 / 60.0)
		paused = false
		check(timed.run_state.insight.get_rank() == 3 and timed.run_state.insight.quest.placements().is_empty()
			and timed.discovery.objective() == null and not bool(timed.discovery.events_enabled),
			"mode %d: Insight 3 spawns no disabled optional events" % mode)
	# A purchase after the start never reaches the running Insight.
	await fresh_lease()
	var frozen: Node = await new_arena(1)
	if not require(frozen != null, "frozen Insight arena"):
		return
	gp.get_profile().shared_progression.set_retained(INSIGHT, 3, Shared.RETAINED_SAINT_INSIGHT)
	await frames(4)
	check(frozen.run_state.insight.get_rank() == 0 and not frozen.run_state.insight.bind_permanent_rank(3),
		"a profile change cannot reach the live run (bound once)")
	var next: Node = await restart(frozen)
	if require(next != null, "Restart after the profile change"):
		check(next.run_state.insight.get_rank() == 3, "the NEXT run binds the new permanent rank")


# ---------------------------------------------------------------- rerolls --

func _test_rerolls() -> void:
	# Locked on a fresh profile, for every character.
	for index in range(3):
		await fresh_lease()
		var fresh_arena: Node = await new_arena(index)
		if not require(fresh_arena != null and await open_level_up(fresh_arena), "%s locked level-up" % CHARACTER_IDS[index]):
			return
		var fresh_lu: Node = fresh_arena.level_ups
		var menu: Node = fresh_arena.upgrade_menu
		var tag := String(CHARACTER_IDS[index])
		var status: Dictionary = fresh_lu.get_reroll_status()
		check(not bool(fresh_lu.rerolls_permitted) and bool(status.locked) and StringName(status.reason) == &"locked"
			and int(fresh_lu.rerolls_left) == 0, "%s: a fresh profile is locked" % tag)
		check(String(menu.reroll_button.text) == "Reroll (locked)" and bool(menu.reroll_button.disabled)
			and String(menu.get_header_text()).contains("Rerolls are locked: unlock them in the Shared Skill Tree."),
			"%s: the button says locked and the header says where to unlock it" % tag)
		var before := rng_facts(fresh_arena)
		var selects := int(ga.sfx_counts.get(&"ui_select", 0))
		var requests: int = menu.reroll_requests
		check(not bool(fresh_lu.reroll(fresh_lu.offer_version)) and StringName(fresh_lu.last_reroll_rejection) == &"locked",
			"%s: the direct reroll(version) call is refused as locked" % tag)
		(menu.reroll_button as Button).pressed.emit()
		menu.call("_request_reroll", menu.offer_version)
		menu.reroll_requested.emit(menu.offer_version)
		await frames(2)
		check(rng_facts(fresh_arena) == before, "%s: both RNG streams, offer, version, budget, XP and the choice are unchanged" % tag)
		check(int(menu.reroll_requests) == requests and int(ga.sfx_counts.get(&"ui_select", 0)) == selects,
			"%s: no reroll request was emitted by the menu and no select sound" % tag)
		check(int(fresh_arena.flow_state) == FLOW_UPGRADE and not bool(menu.selection_submitted), "%s: the menu stays usable" % tag)
		check(not MenuFocus.can_focus(menu.reroll_button), "%s: the locked button cannot take keyboard/controller focus" % tag)
		await resolve(fresh_arena)
	# Owned: exactly three per run across level-ups, a chest level and travel.
	await fresh_lease()
	check(SharedFixture.grant_paid(gp, REROLLS, &"desert_reaper", 1), "the Reaper buys the shared rerolls for all")
	var arena: Node = await new_arena(0)
	if not require(arena != null and await open_level_up(arena), "owned reroll arena"):
		return
	var lu: Node = arena.level_ups
	check(bool(lu.rerolls_permitted) and int(lu.rerolls_left) == 3 and String(arena.upgrade_menu.reroll_button.text) == "Reroll (3)",
		"owned: three rerolls this run")
	check(bool(lu.reroll(lu.offer_version)) and bool(lu.reroll(lu.offer_version)) and int(lu.rerolls_left) == 1,
		"two successful rerolls on the first level-up")
	await resolve(arena)
	var chest: int = arena.reward_chests.request_chest({"key": "shared:reroll-chest", "source": &"test",
		"origin": arena.player.global_position + Vector3(2.0, 0.0, 0.0), "reward": {"levels": 1}})
	for step in range(12):
		arena.reward_chests.advance(0.016)
	var point: Variant = arena.reward_chests.get_chest_point(chest)
	if require(point is Vector3, "the chest was placed"):
		arena.player.global_position = (point as Vector3) + Vector3(0.0, 0.0, 1.2)
		root.gui_release_focus()
		check(arena.reward_chests.try_open(), "the chest opens")
		RevealFixture.settle(arena)
		await frames(4)
		check(int(arena.flow_state) == FLOW_UPGRADE and bool(lu.reroll(lu.offer_version)) and int(lu.rerolls_left) == 0,
			"the chest's bonus level spends the third reroll (one run budget)")
		var spent := rng_facts(arena)
		check(not bool(lu.reroll(lu.offer_version)) and StringName(lu.last_reroll_rejection) == &"exhausted"
			and rng_facts(arena) == spent, "a fourth reroll is refused (exhausted) without any change")
		check(String(arena.upgrade_menu.get_header_text()).contains("No free rerolls left this run.")
			and not String(arena.upgrade_menu.get_header_text()).contains("locked"), "exhausted is shown as exhausted, not locked")
		await resolve(arena)
	arena.travel.debug_enabled = true
	if bool(arena.travel.debug_travel_now(true)):
		await frames(8)
	check(arena.level_ups == lu and int(lu.rerolls_left) == 0, "travel never refills the budget")
	check(StringName(gp.purchase_shared_node(&"gunslinger", REROLLS).reason) == &"run_active",
		"the menu cannot buy (and so never refills) during the run")
	var restarted: Node = await restart(arena)
	if require(restarted != null, "Restart"):
		check(int(restarted.level_ups.rerolls_left) == 3 and bool(restarted.level_ups.rerolls_permitted),
			"Restart: a fresh budget of exactly three")
	# Retained legacy right.
	await fresh_lease()
	check(SharedFixture.own_legacy_rerolls(gp), "an imported profile's retained reroll right")
	var legacy: Node = await new_arena(2)
	if require(legacy != null, "legacy arena"):
		check(int(legacy.level_ups.rerolls_left) == 3 and bool(legacy.level_ups.rerolls_permitted),
			"the retained right unlocks three rerolls for free")
		var view: Dictionary = gp.get_shared_view(&"scattergunner")
		var node_view: Dictionary = (view.nodes as Array)[3]
		check(StringName(node_view.id) == REROLLS and int(node_view.retained_rank) == 1 and (node_view.ledger as Array).is_empty(),
			"the view shows it kept (not charged)")
	# A live run never hot-swaps; respec + new run relocks.
	await fresh_lease()
	var locked: Node = await new_arena(1)
	if not require(locked != null, "locked arena"):
		return
	retain(REROLLS, 1, Shared.RETAINED_LEGACY_REROLLS)
	check(not bool(locked.level_ups.bind_reroll_permission(3)) and not bool(locked.level_ups.rerolls_permitted),
		"a profile change or a second bind cannot unlock the running run")
	await fresh_lease()
	SharedFixture.grant_paid(gp, REROLLS, &"gunslinger", 1)
	var owned: Node = await new_arena(0)
	check(owned != null and bool(owned.level_ups.rerolls_permitted), "owned in this run")
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(6)
	var refund: Dictionary = gp.respec_shared()
	check(bool(refund.ok) and int((refund.refunds as Dictionary).get("gunslinger", 0)) == 4, "the shared respec refunds the 4 points")
	var relocked: Node = await new_arena(0)
	check(relocked != null and not bool(relocked.level_ups.rerolls_permitted) and int(relocked.level_ups.rerolls_left) == 0,
		"the next run after the respec is locked again")


# ---------------------------------------------------------------- cistern --

func clear_cistern(arena: Node) -> Node:
	var trial: Node = null
	for encounter: Node in arena.encounters:
		if encounter.get("wave_plan") is Array and encounter.get("reward_chest_id") != null:
			trial = encounter
	if trial == null:
		return null
	trial.wave_plan = [[{"id": "walker", "count": 1}]]
	arena.travel.debug_enabled = true
	if not bool(arena.travel.debug_travel_now(true)):
		return null
	await frames(8)
	paused = true
	for step in range(240):
		if int(trial.phase) == TRIAL_COMPLETE:
			break
		if int(arena.flow_state) != FLOW_PLAYING:
			paused = false
			await resolve(arena)
			paused = true
			continue
		arena.advance_frame(0.25)
		if int(trial.phase) == TRIAL_WAVE:
			for enemy in arena.enemies.get_children():
				if not bool(enemy.get("is_dead")) and enemy.has_method("take_hit"):
					enemy.call("take_hit", float(enemy.get("health")) + 1.0)
	paused = false
	await resolve(arena)
	return trial


func open_trial_chest(arena: Node, trial: Node) -> bool:
	var chests: Node = arena.reward_chests
	var id := int(trial.reward_chest_id)
	for step in range(16):
		chests.advance(0.016)
	var point: Variant = chests.get_chest_point(id)
	if not (point is Vector3):
		return false
	for enemy in arena.enemies.get_children():
		enemy.get_parent().remove_child(enemy)
		enemy.queue_free()
	arena.player.global_position = (point as Vector3) + Vector3(0.0, 0.0, 1.2)
	root.gui_release_focus()
	return bool(chests.try_open())


func _test_cistern() -> void:
	# Genuine clear + opening, 1/1 pouch: 100 Coins and 2 points once.
	await fresh_lease()
	var arena: Node = await new_arena(1)
	if not require(arena != null, "Cistern arena"):
		return
	var trial: Node = await clear_cistern(arena)
	if not require(trial != null and int(trial.phase) == TRIAL_COMPLETE and int(trial.reward_chest_id) > 0,
			"a genuine (shortened) Cistern clear reserved its chest"):
		return
	var profile: ProfileData = gp.get_profile()
	var coins_clear: int = profile.economy.coins
	var points_clear: int = profile.economy.points(&"desert_reaper")
	var others: Array = [profile.economy.points(&"gunslinger"), profile.economy.points(&"scattergunner")]
	check(int(gp.get_run_economy(arena.progress_run).trial_coins) == 0, "the clear itself pays no currency")
	check(not String(arena.hud.get_toast_text()).contains("Coins") and not String(arena.hud.get_toast_text()).contains("slot"),
		"no toast announces an amount or a slot before the opening")
	arena.run_state.cures = 1
	var ground: int = arena.cures.live_pickups().size()
	if not require(open_trial_chest(arena, trial), "the real interaction opened the Cistern chest"):
		return
	check(profile.economy.coins >= coins_clear + 100 and profile.economy.points(&"desert_reaper") == points_clear + 2,
		"the opening pays 100 Coins and 2 Skill Points to the run character")
	check([profile.economy.points(&"gunslinger"), profile.economy.points(&"scattergunner")] == others,
		"no other character is paid")
	var receipt: Dictionary = gp.get_run_economy(arena.progress_run)
	check(int(receipt.trial_coins) == 100 and int(receipt.trial_points) == 2, "the run receipt names the trial share")
	check(arena.run_state.get_capacity() == 1 and arena.run_state.cures == 1 and arena.cures.live_pickups().size() == ground + 1,
		"a full 1/1 pouch: no free slot, the chest Cure waits on the ground")
	check(RevealFixture.is_revealing(arena), "the opening is revealed")
	RevealFixture.settle(arena)
	check(RevealFixture.text(arena).contains("+100 Coins, +2 Skill Points") and not RevealFixture.text(arena).contains("Second Cure slot")
		and not RevealFixture.text(arena).contains("Insight"), "the reveal shows the actual currency, no slot, no Insight")
	await resolve(arena)
	var coins_after: int = profile.economy.coins
	check(not bool(arena.reward_chests.try_open()), "an opened chest cannot be opened again")
	var replay: Dictionary = arena.progress_run.claim_trial_reward(&"cistern_trial", "encounter:cistern_trial_cleared")
	check(not bool(replay.ok) and StringName(replay.reason) == &"claimed" and profile.economy.coins == coins_after,
		"a replayed claim pays nothing")
	var forged: Dictionary = arena._claim_trial_reward(&"cistern_trial", "boss:1")
	check(not bool(forged.ok) and profile.economy.coins == coins_after, "a forged chest identity pays nothing")
	var game_over_script: GDScript = load(GAME_OVER_PATH) as GDScript
	if not require(game_over_script != null and game_over_script.can_instantiate(), "the real result screen script compiles"):
		return
	var lines: PackedStringArray = game_over_script.call("economy_lines", arena.get_economy_result())
	check("\n".join(lines).contains("Including the Cistern chest: +100 Coins, +2 Skill Points"),
		"the result screen names the Cistern chest share")
	check(arena.run_state.qualifying_choices() == 0 and arena.run_state.insight.get_rank() == 0,
		"the chest level never touched Insight")
	# A bought pouch stores the chest Cure instead.
	await fresh_lease()
	SharedFixture.grant_paid(gp, CAPACITY, &"gunslinger", 2)
	var roomy: Node = await new_arena(2)
	if not require(roomy != null, "pouch-3 Cistern arena"):
		return
	var roomy_trial: Node = await clear_cistern(roomy)
	if not require(roomy_trial != null and int(roomy_trial.phase) == TRIAL_COMPLETE, "pouch-3 clear"):
		return
	roomy.run_state.cures = 1
	if require(open_trial_chest(roomy, roomy_trial), "pouch-3 opening"):
		check(roomy.run_state.get_capacity() == 3 and roomy.run_state.cures == 2, "the bought pouch stores the chest Cure (2/3)")
		check(int(gp.get_run_economy(roomy.progress_run).trial_points) == 2
			and gp.get_profile().economy.points(&"scattergunner") >= 40 + 2, "the Scattergunner run pays the Scattergunner")
		RevealFixture.settle(roomy)
		check(RevealFixture.text(roomy).contains("Cure stored (2/3)"), "the reveal shows the actual storage (2/3)")
		await resolve(roomy)
	# Abandoning before opening pays nothing.
	await fresh_lease()
	var leaving: Node = await new_arena(0)
	if not require(leaving != null, "abandon arena"):
		return
	var leaving_trial: Node = await clear_cistern(leaving)
	check(leaving_trial != null and int(leaving_trial.phase) == TRIAL_COMPLETE, "cleared, chest unopened")
	var coins_left: int = gp.get_profile().economy.coins
	var points_left: int = gp.get_profile().economy.points(&"gunslinger")
	var back: Node = await restart(leaving)
	check(back != null and gp.get_profile().economy.points(&"gunslinger") == points_left
		and back.reward_chests.model.live_count() == 0, "Restart before opening pays no trial currency; the chest is gone")
	check(gp.get_profile().economy.coins >= coins_left, "earned kill income is kept as before (nothing taken back)")
	# A debug (tainted) run pays nothing and shows no currency.
	await fresh_lease()
	var debug: Node = await new_arena(0, 0, true)
	if not require(debug != null and debug.progress_run != null and debug.progress_run.is_tainted(), "a tainted debug arena"):
		return
	var debug_trial: Node = await clear_cistern(debug)
	if not require(debug_trial != null and int(debug_trial.phase) == TRIAL_COMPLETE, "tainted clear"):
		return
	var coins_debug: int = gp.get_profile().economy.coins
	if require(open_trial_chest(debug, debug_trial), "tainted opening"):
		check(gp.get_profile().economy.coins == coins_debug and int(debug.reward_chests.trial_claims_refused) == 1
			and int(debug.reward_chests.trial_claims_credited) == 0, "the tainted run's claim is refused")
		RevealFixture.settle(debug)
		check(not RevealFixture.text(debug).contains("Coins"), "no currency is announced for a refused claim")
		await resolve(debug)
