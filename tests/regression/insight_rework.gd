extends SceneTree

# ---------------------------------------------------------------------------
# INSIGHT REWORK: permanent focused regression of the Insight quest and its
# choice sources (import the project in the editor first).
#
#   queue        RunState per-choice provenance: XP/bonus/chest/legacy
#                sources, FIFO with levels, external counter edits fail
#                closed, snapshot round trip (current, v7, v6), legacy (<= v5) adapter,
#                spoofed/inconsistent queues fail closed
#   seam         UpgradeState: Dune Sight never an ordinary rank, never a
#                build skill, candidate only with a qualifying context; full
#                five-skill build + Mastery coexist with it; no sixth skill;
#                rerolls keep the context; offense guarantee unaffected
#   chest        RewardChestModel level provenance (explicit flags only,
#                malformed refused, merge exact, payout pops)
#   oasis        Sharpened Sight availability/claim/cap; Fresh Insight stays a
#                normal bonus level
#   quest model  directional trail: walk counts, wait/circle/back-and-forth/
#                teleport/frontier jump do not, corridor detour does; rank
#                gates; frozen 25/50/100 % rewards (ceil of FULL requirement,
#                once); snapshot sanitizing; legacy ledger adapter
#   arena        (supplemental, same-spec ledger chests) real chest -> UPGRADE
#                flow with a qualifying head: the Insight card is accepted
#                only there (exactly one choice consumed, no skill slot),
#                stale/spoofed cards refused, rerolls keep source and budget
#   boss         REAL scheduled Endless boss: genuine kill -> reserved chest
#                (1 qualifying level + its Cure) -> real placement -> real E
#                key -> real menu buttons (versioned callbacks): XP head then
#                the boss head, three shared rerolls through the real button
#                keep source/serial/filter, exact-once reopen/replay guards,
#                XP/level/Cure/rank accounting; a second real boss chest with
#                a maxed build (Mastery + Insight, budget already spent)
#   cistern      FULL genuine Cistern trial (shipped three waves, every enemy
#                killed through the real kill pipeline) -> chest reservation
#                -> real placement -> real E key -> second Cure slot, level,
#                Cure -> one qualifying cistern choice; no duplicate payout
#   sources      real Oasis (Sharpened Sight rank, Fresh Insight bonus), real
#                quest Shard bundle collection, real Saint summon/kill/chest:
#                every head change keeps its own (unqualified) provenance
#   trail        real trail walk with real input (E opens, Escape leaves,
#                accept claims); in the arena: wait, circle, back-and-forth,
#                teleport and Cistern travel never unlock, an obstacle detour
#                does; Insight 3 early skips no station; surface-only presence,
#                rank-gated cache not at the player's feet, 25/50/100 % frozen
#                physical Shard bundles collected exactly once (bonus once),
#                Timed Survival exclusion, Restart reset, HUD lines
#   timing       INSIGHT TIMING (EncounterTimingPolicy + EncounterTimer +
#                InsightQuestState TIMING), deterministic seeds only:
#     policy     shipped values (120/30/30 %/+15/240, due 45/60/90), the
#                shared resource is never written, sanitizing, exact roll
#                thresholds, odds over fixed seeds, guaranteed fallback, one
#                roll per tick (no burst), late eligibility, no RNG while
#                blocked, pending survives, consume once, snapshot, isolated
#                stream (the global RNG is untouched)
#     quest      late rank, blocker (no RNG), exact first roll at 120 s,
#                guarantee at 240 s, accepted-but-unplaced retry, cooldown
#                boundaries 45/60/90 s after the GENUINE prior claim, the
#                walked segment still required, snapshot/legacy data
#     arena      real frames: pause and Cistern travel never advance the
#                Insight clock; an accepted chance survives the trip and is
#                placed once on return; a real scheduled boss holds the first
#                trace without any roll until it dies (then the guarantee);
#                the real claim chain trace -> cache -> shrine -> mirror at
#                the exact due times with each reward paid once; the Saint
#                cannot start under another boss while its offer remains
#
# CHANGED CONTRACT (shared progression, docs/ARCHITECTURE.md "Shared progression"): Insight is the
# PERMANENT shared node bound at run start. The chest-choice Insight card,
# the Oasis Sharpened Sight card and the Cistern run Cure slot are retired.
# The sections above keep their real flows but now prove the fail-closed
# replacement: no head ever qualifies, no Insight card is offered, rerolled
# or accepted, a stale Sharpened Sight claim is refused, legacy chest specs
# drop their slot, and the genuine Cistern chest pays level + Cure + its
# fixed 100 Coins / 2 Skill Points once. Rank-gated quest checks raise the
# rank through the gated set_rank fixture path. Rerolls use an explicit
# owned fixture (SharedProgressionFixture.own_legacy_rerolls).
#
# FAIL VISIBLY: every section ends with done(<section>); the run checks that
# all SECTIONS completed, so a script error or a missing arena piece (checked
# by composed()/require()) can never end in a misleading "failures=0".
#
# Run (native console build, project root, after a fresh import):
#   <godot_console.exe> --headless --path . --audio-driver Dummy \
#       --script res://tests/regression/insight_rework.gd
# Prints "INSIGHT REWORK checks=N failures=M sections=K/25"; exits 1 on failure.
# Persistence: input/locale/audio/progress debug leases; the real profile
# stamp is compared at the end.
# ---------------------------------------------------------------------------

const ARENA_SCENE := "res://scenes/run/arena.tscn"
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const PROFILE_PATH := "user://profiles/local/profile.json"
const CHARACTER_CATALOG := "res://scripts/characters/character_catalog.gd"
const InsightQuestDriver := preload("res://tests/support/insight_quest_driver.gd")
# REWARD PRESENTATION (intentional flow change): a chest opening shows its
# actual outcome in the REVEAL modal (state 11) first; the fixture presses its
# real Continue, after which the single resume policy opens the queued choices
# exactly as before. Provenance/Insight/payout assertions are unchanged.
const RevealFixture := preload("res://tests/support/reward_reveal_fixture.gd")
const SharedFixture := preload("res://tests/support/shared_progression_fixture.gd")
const FLOW_REVEAL := 11
const OASIS_RULES := "res://data/run/standard_oasis_reward_rules.tres"
const FLOW_PLAYING := 0
const FLOW_PAUSED := 1
const FLOW_UPGRADE := 2
const FLOW_OASIS := 5
const FLOW_MUTATION := 7
const FLOW_DISCOVERY := 8
const TRIAL_WAVE := 2
const TRIAL_COMPLETE := 4
const TRIAL_ABORTED := 5
const MODE_ENDLESS := 0
const MODE_SURVIVAL := 1
const INSIGHT_CARD := &"dune_sight"
const MASTERY := &"dune_mastery"
const QUALIFYING := {"insight": true, "insight_rank": 0, "insight_max": 3, "serial": 1, "source": &"cistern_chest"}
const CISTERN_REWARD := {"levels": 1, "cures": 1, "cure_slot": true, "cure_source": &"challenge",
	"level_source": &"cistern_chest", "insight_eligible": true}
const SAINT_REWARD := {"levels": 1, "cures": 1, "cure_source": &"insight", "level_source": &"saint_chest",
	"insight_eligible": false}
const STEP := 1.0 / 60.0
# Real-time bound for a modal to arm (its delay is wall-clock milliseconds).
const ARM_WALL_LIMIT_MSEC := 3000
# Every section must reach its done() call (see FAIL VISIBLY).
const SECTIONS: Array[String] = ["queue", "seam", "chest_model", "oasis_model", "quest_trail", "quest_rewards",
	"qualifying_chest", "mixed_queue", "rerolls", "full_build", "scheduled_boss", "cistern_completion",
	"mixed_sources", "real_trail", "directional_arena", "rank_gates", "surface_only", "timed", "restart", "hud",
	"timing_policy", "timing_quest", "timing_pause_travel", "timing_boss", "timing_chain"]

var checks := 0
var failures := 0
var completed_sections: Array[String] = []
var gi: Node
var gl: Node
var ga: Node
var gp: Node
var session: Node


func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		print("FAIL: ", label)


func require(ok: bool, label: String) -> bool:
	# An ESSENTIAL step: a failure is counted and the caller returns at once
	# (its section then never reaches done() and fails again at the end).
	check(ok, "REQUIRED: " + label)
	return ok


func done(section: String) -> void:
	completed_sections.append(section)


func composed(arena: Node) -> bool:
	# The arena pieces every arena section uses. A missing one is a visible
	# failure, never a silent Nil that skips the promised behaviour.
	if arena == null or not is_instance_valid(arena):
		return require(false, "the arena scene was instantiated")
	var missing: Array[String] = []
	for property: String in ["run_state", "level_ups", "reward_chests", "discovery", "upgrade_menu", "hud", "shards",
			"bosses", "oasis", "oases", "player", "travel", "encounters", "mutation", "enemies"]:
		if arena.get(property) == null:
			missing.append(property)
	if missing.is_empty() and arena.discovery.get("field") == null:
		missing.append("discovery.field")
	return require(missing.is_empty(), "the arena composition is complete (missing: %s)" % str(missing))


func frames(count: int = 2) -> void:
	for index in range(count):
		await process_frame


func flat(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()


func key_event(physical: int, pressed: bool) -> void:
	var event := InputEventKey.new()
	event.physical_keycode = physical as Key
	event.keycode = physical as Key
	event.pressed = pressed
	Input.parse_input_event(event)


func tap_key(physical: int) -> void:
	key_event(physical, true)
	await frames(2)
	key_event(physical, false)
	await frames(2)


func _initialize() -> void:
	run.call_deferred()


func run() -> void:
	gi = root.get_node("GameInput")
	gl = root.get_node("GameLocale")
	ga = root.get_node("GameAudio")
	gp = root.get_node("GameProgress")
	session = root.get_node("RunSession")
	var saved_character: int = session.selected_character
	var saved_mode: int = session.selected_mode
	var stamp := _profile_stamp()
	# Unbuffered test input: a parsed key reaches the controllers before the
	# next arena frame (restored at the end).
	var saved_accumulated := Input.use_accumulated_input
	Input.use_accumulated_input = false
	gi.begin_debug_lease()
	gl.begin_debug_lease()
	ga.debug_persistence_leases += 1
	gp.begin_debug_lease()
	# CHANGED CONTRACT (shared progression): rerolls are the shared node; this suite's
	# reroll checks keep the old intention through an explicit owned fixture.
	check(SharedFixture.own_legacy_rerolls(gp), "fixture: the leased profile owns the shared reroll node")
	gi.reset_settings()
	gl.set_locale_now("en")
	_test_queue_model()
	_test_candidate_seam()
	_test_chest_provenance_model()
	_test_oasis_option_model()
	_test_quest_model_trail()
	_test_quest_model_rewards_and_snapshots()
	await _test_qualifying_chest_choice()
	await _test_mixed_queue_and_stale_cards()
	await _test_rerolls_keep_source()
	await _test_full_build_and_mastery()
	await _test_real_scheduled_boss_chest()
	await _test_full_cistern_completion()
	await _test_mixed_sources_queue()
	await _test_real_trail_walk()
	await _test_directional_arena()
	await _test_rank_gates_and_rewards()
	await _test_surface_only()
	await _test_timed_survival_excluded()
	await _test_restart_resets()
	await _test_hud_and_languages()
	_test_timing_policy()
	_test_timing_quest()
	await _test_timing_pause_and_travel()
	await _test_timing_boss_blocker()
	await _test_timing_claim_chain()
	paused = false
	var incomplete: Array[String] = []
	for section in SECTIONS:
		if not completed_sections.has(section):
			incomplete.append(section)
	check(incomplete.is_empty() and completed_sections.size() == SECTIONS.size(),
		"every section ran to its end (incomplete: %s)" % str(incomplete))
	change_scene_to_file(TITLE_SCENE)
	await frames(6)
	gi.reset_settings()
	gl.set_locale_now("en")
	session.selected_character = saved_character
	session.selected_mode = saved_mode
	gp.end_debug_lease()
	ga.debug_persistence_leases = maxi(0, int(ga.debug_persistence_leases) - 1)
	gl.end_debug_lease()
	gi.end_debug_lease()
	check(_profile_stamp() == stamp, "the real progress profile was never touched")
	ga.stop_all_sfx()
	ga.stop_music(0.0)
	Input.use_accumulated_input = saved_accumulated
	await create_timer(0.3, true, false, true).timeout
	print("INSIGHT REWORK checks=%d failures=%d sections=%d/%d" % [checks, failures, completed_sections.size(),
		SECTIONS.size()])
	quit(0 if failures == 0 else 1)


func _profile_stamp() -> String:
	if not FileAccess.file_exists(PROFILE_PATH):
		return "absent"
	return str(FileAccess.get_modified_time(PROFILE_PATH))


# ----------------------------------------------------------------- helpers --

func character(index: int) -> CharacterDefinition:
	return load(CHARACTER_CATALOG).get_definition(index)


func new_arena(mode: int = MODE_ENDLESS, character_index: int = 0, oasis_rules: OasisRewardRules = null) -> Node:
	paused = false
	session.selected_mode = mode
	session.selected_character = character_index
	var scene := load(ARENA_SCENE) as PackedScene
	if scene == null:
		check(false, "REQUIRED: the arena scene loads")
		return null
	var arena: Node = scene.instantiate()
	arena.set("travel_fade_seconds", 0.0)
	arena.set("area_seed", 31)
	arena.set("boss_seed", 7)
	arena.set("upgrade_seed", 11)
	arena.set("loot_seed", 5)
	arena.set("oasis_seed", 3)
	if oasis_rules != null:
		arena.set("oasis_reward_rules", oasis_rules)
	change_scene_to_node(arena)
	await frames(4)
	if arena.get("director") == null or arena.get("player") == null or arena.get("run_state") == null:
		check(false, "REQUIRED: the arena composed its director, player and run state")
		return arena
	arena.director.spawning_enabled = false
	arena.player.set_physics_process(false)
	arena.run_state.immunity_remaining = 9999.0
	root.gui_release_focus()
	return arena


func oasis_pool(weights: Dictionary) -> OasisRewardRules:
	# A TEST-ONLY copy of the shipped Oasis rules where only `weights` can be
	# drawn (every other option 0). The shared resource is never edited.
	var shipped: OasisRewardRules = load(OASIS_RULES)
	var rules := OasisRewardRules.new()
	rules.supplies_xp_fraction = shipped.supplies_xp_fraction
	rules.supplies_min_xp = shipped.supplies_min_xp
	rules.drink_immunity_seconds = shipped.drink_immunity_seconds
	var blessings: Array[BlessingDefinition] = shipped.blessings.duplicate()
	rules.blessings = blessings
	var all := {}
	for id in shipped.option_ids():
		all[id] = 0.0
	for id: Variant in weights.keys():
		all[StringName(id)] = float(weights[id])
	rules.option_weights = all
	return rules


func open_oasis(arena: Node) -> bool:
	# The REAL path (as tests/regression/oasis_pool.gd): a placed site, the
	# player in its ring, the channel completes, the OASIS modal opens.
	if int(arena.flow_state) != FLOW_PLAYING:
		return false
	if not is_instance_valid(arena.oases.site) and not bool(arena.oases.debug_spawn_now()):
		return false
	var site: Vector3 = arena.oases.site.global_position
	arena.player.global_position = site + Vector3(0.6, 0.0, 0.0)
	arena.oasis.advance_channel(2.0)
	await frames(3)
	return int(arena.flow_state) == FLOW_OASIS and bool(arena.oasis.rewards.has_offer())


func reset_oasis(arena: Node) -> void:
	# Fixture shortcut for a SECOND visit (as oasis_pool.gd): the used oasis'
	# cooldown ends and its dry animation finishes through the real field.
	arena.oases.model.cooldown_remaining = 0.0
	arena.oases.advance(2.5, arena.elapsed_time)
	await frames(2)


func claim_oasis(arena: Node, option: StringName) -> bool:
	var before: int = arena.oasis.claims
	arena.oasis.choose(arena.oasis.rewards.token, option)
	return int(arena.oasis.claims) == before + 1


func spawn_scheduled_boss(arena: Node) -> Node3D:
	# The real schedule/warning/spawn path (as reward_chests.gd); the boss is
	# frozen at once and stepped through its harmless emergence.
	arena.bosses.debug_force_event(arena.elapsed_time)
	arena.bosses.advance(0.0, arena.elapsed_time)
	arena.bosses.advance(10.0, arena.elapsed_time)
	var boss: Node3D = arena.bosses.get_boss()
	if boss == null:
		return null
	boss.set_physics_process(false)
	for step in range(8):
		if boss.can_take_damage():
			break
		boss._physics_process(1.0)
	await frames(1)
	return boss


func kill(enemy: Node) -> void:
	# A genuine lethal hit through the enemy's own damage path.
	if not is_instance_valid(enemy) or bool(enemy.get("is_dead")):
		return
	enemy.set_physics_process(false)
	for step in range(12):
		if not enemy.has_method("can_take_damage") or bool(enemy.call("can_take_damage")):
			break
		enemy.call("_physics_process", 0.5)
	enemy.call("take_hit", float(enemy.get("health")) + 1.0)


func chest_by_key(arena: Node, key: String) -> int:
	for record: Dictionary in arena.reward_chests.model.records():
		if String(record.key) == key:
			return int(record.id)
	return 0


func chest_by_source(arena: Node, source: StringName) -> int:
	for record: Dictionary in arena.reward_chests.model.records():
		if StringName(record.source) == source:
			return int(record.id)
	return 0


func chest_state(arena: Node, id: int) -> int:
	var record: Dictionary = arena.reward_chests.model.get_record(id)
	return int(record.state) if not record.is_empty() else RewardChestModel.State.OPENED


func place_pending(arena: Node, steps: int = 16) -> void:
	# Real placement on the controller's own (PLAYING) advance.
	var chests: Node = arena.reward_chests
	for step in range(steps):
		var pending := false
		for record: Dictionary in chests.model.records():
			if int(record.state) == RewardChestModel.State.PENDING and StringName(record.area) == arena.get_area_id():
				pending = true
		if not pending:
			return
		chests.advance(0.016)


func wait_armed(menu: Node) -> bool:
	# The menu's arming delay and held-input release (paused tree). The delay
	# is measured on the wall clock (Time.get_ticks_msec), so the wait is
	# bounded in real milliseconds: with --fixed-fps a frame's simulated step
	# can pass in far less real time, and a frame-time budget may expire first.
	var deadline := Time.get_ticks_msec() + ARM_WALL_LIMIT_MSEC
	while not bool(menu.call("is_armed")) and Time.get_ticks_msec() < deadline:
		await create_timer(0.05, true, false, true).timeout
	return bool(menu.call("is_armed"))


func press_card(arena: Node, id: StringName) -> bool:
	# The REAL menu path: the card button's `pressed` -> its callback bound to
	# the shown offer version -> LevelUpController validation.
	var menu: Node = arena.upgrade_menu
	var slot: int = (menu.offer_ids as Array).find(id)
	if slot < 0:
		return false
	var armed: bool = await wait_armed(menu)
	if not armed:
		return false
	(menu.choices[slot] as Button).pressed.emit()
	await frames(2)
	return true


func press_reroll(arena: Node) -> bool:
	# The REAL footer button (versioned callback -> LevelUpController.reroll).
	var menu: Node = arena.upgrade_menu
	var armed: bool = await wait_armed(menu)
	if not armed:
		return false
	var used: int = arena.level_ups.rerolls_used
	(menu.reroll_button as Button).pressed.emit()
	await frames(2)
	return int(arena.level_ups.rerolls_used) == used + 1


func head_view(arena: Node) -> Array:
	# [source, insight flag, Insight card shown] of the CURRENT offer.
	var lu: Node = arena.level_ups
	return [String(lu.offer_context.get("source", "")), bool(lu.offer_context.get("insight", false)),
		lu.current_offer.has(INSIGHT_CARD)]


func drain_heads(arena: Node) -> Array:
	# Resolves every queued choice with an ordinary card and records each head
	# (see head_view) in the order the real menu presented them.
	var heads: Array = []
	for attempt in range(80):
		if int(arena.flow_state) == FLOW_PLAYING:
			break
		await frames(2)
		if int(arena.flow_state) == FLOW_REVEAL:
			RevealFixture.settle(arena)
		var lu: Node = arena.level_ups
		if int(arena.flow_state) == FLOW_UPGRADE and not lu.current_offer.is_empty():
			heads.append(head_view(arena))
			var pick := first_ordinary(lu.current_offer)
			if pick != &"":
				lu.choose(pick)
		elif int(arena.flow_state) == FLOW_MUTATION:
			arena.mutation.choose(arena.mutation.get_offer_token(), MutationState.DECLINE)
	await frames(2)
	return heads


func collect_heads(arena: Node, point: Vector3) -> Array:
	# Stand on `point` for bounded PLAYING frames (physical Shard collection)
	# and resolve every level it gains; returns the presented heads.
	var heads: Array = []
	paused = true
	arena.player.global_position = point
	for index in range(40):
		if int(arena.flow_state) == FLOW_PLAYING:
			arena.advance_frame(STEP)
		else:
			paused = false
			heads.append_array(await drain_heads(arena))
			paused = true
			arena.player.global_position = point
	paused = false
	heads.append_array(await drain_heads(arena))
	return heads


func open_with_key(arena: Node, chest: int, silent_xp: bool = false) -> Dictionary:
	# The REAL interaction: stand beside the placed chest and press E while
	# PLAYING. Choices opened meanwhile by collected Shards are resolved first
	# (never recorded). `silent_xp` queues one collected-XP level right before
	# the press (mixed queue). Returns the facts right before the press.
	var state: RunState = arena.run_state
	for attempt in range(6):
		await drain_heads(arena)
		if chest_state(arena, chest) == RewardChestModel.State.OPENED:
			return {"opened": false}
		var point: Variant = arena.reward_chests.get_chest_point(chest)
		if not (point is Vector3):
			return {"opened": false}
		arena.player.global_position = (point as Vector3) + Vector3(0.0, 0.0, 1.2)
		root.gui_release_focus()
		if int(arena.flow_state) != FLOW_PLAYING:
			continue
		if silent_xp:
			fill_bar_silently(state, 0)
		var facts := {"level": state.level, "cures": state.cures, "pending": state.pending_level_ups,
			"total_xp": state.total_xp, "capacity": state.get_capacity()}
		await tap_key(KEY_E)
		if chest_state(arena, chest) == RewardChestModel.State.OPENED:
			facts["opened"] = true
			# The reveal's real Continue (see RevealFixture above).
			RevealFixture.settle(arena)
			return facts
	return {"opened": false}


func kill_now(enemy: Node) -> void:
	# One lethal hit through the enemy's own damage path (no state edits).
	if is_instance_valid(enemy) and not bool(enemy.get("is_dead")) and enemy.has_method("take_hit"):
		enemy.call("take_hit", float(enemy.get("health")) + 1.0)


func fill_bar_silently(state: RunState, missing: int) -> void:
	# Test tool: brings the XP bar to `missing` XP below the next level through
	# the production add_xp path (no frame, no modal request in between).
	var amount := state.xp_required(state.level) - state.xp - missing
	if amount > 0:
		state.add_xp(amount)


func max_build(upgrades: UpgradeState) -> void:
	# Five real skills maxed through the real rules (MAX LEVEL).
	for step in range(200):
		var finite: Array[StringName] = []
		for id in upgrades.get_eligible_ids():
			if not upgrades.get_definition(id).is_uncapped():
				finite.append(id)
		if finite.is_empty():
			return
		upgrades.apply(finite[0])


func walk_arena(arena: Node, from: Vector3, to: Vector3, step: float = 0.2) -> Vector3:
	# Continuous movement on stepped PLAYING frames (12 m/s at 60 fps).
	var distance := Vector2(to.x - from.x, to.z - from.z).length()
	var count := maxi(1, ceili(distance / step))
	for index in range(1, count + 1):
		arena.player.global_position = from.lerp(to, float(index) / float(count))
		arena.advance_frame(STEP)
	return to


func force_chest(arena: Node, point: Vector3, reward: Dictionary, key: String) -> int:
	# A READY chest through the real ledger (reserve validates the reward and
	# its explicit provenance) and node builder, at an exact point.
	var chests = arena.reward_chests
	var id: int = chests.model.reserve(key, &"test", arena.get_area_id(), point, reward)
	if id > 0 and chests.model.mark_placed(id, point):
		chests._build_node(id, point)
	return id


func open_chest_at(arena: Node, id: int) -> bool:
	var point: Variant = arena.reward_chests.get_chest_point(id)
	if not (point is Vector3):
		return false
	arena.player.global_position = (point as Vector3) + Vector3(0.0, 0.0, 1.2)
	root.gui_release_focus()
	var opened: bool = arena.reward_chests.try_open()
	RevealFixture.settle(arena)
	await frames(3)
	return opened


func first_ordinary(offer: Array) -> StringName:
	for id: StringName in offer:
		if id != INSIGHT_CARD:
			return id
	return &""


func resolve_ordinary(arena: Node) -> void:
	# Resolve every queued choice with an ordinary card (never Insight).
	for attempt in range(80):
		if int(arena.flow_state) == FLOW_PLAYING:
			return
		await frames(2)
		if int(arena.flow_state) == FLOW_REVEAL:
			RevealFixture.settle(arena)
		if int(arena.flow_state) == FLOW_UPGRADE and not arena.level_ups.current_offer.is_empty():
			var pick := first_ordinary(arena.level_ups.current_offer)
			if pick != &"":
				arena.level_ups.choose(pick)
		elif int(arena.flow_state) == FLOW_MUTATION:
			arena.mutation.choose(arena.mutation.get_offer_token(), MutationState.DECLINE)
	await frames(2)


func ids(values: Array) -> Array[StringName]:
	var result: Array[StringName] = []
	for value in values:
		result.append(StringName(value))
	return result


# ------------------------------------------------------------ queue model --

func _test_queue_model() -> void:
	var state := RunState.new()
	check(state.pending_level_ups == 0 and state.peek_choice().is_empty(), "a new run has no queued choice")
	var gained := state.add_xp(state.xp_required(1) + state.xp_required(2))
	check(gained == 2 and state.pending_level_ups == 2, "XP queues one choice per level")
	state.grant_bonus_level(RunState.CHOICE_SOURCE_CISTERN_CHEST, true)
	state.grant_bonus_level(&"saint_chest", false)
	state.grant_bonus_level()
	state.grant_bonus_level(&"oasis", true)
	# CHANGED CONTRACT (shared progression, docs/ARCHITECTURE.md "Shared progression"): Insight is a
	# permanent shared node, so NO source qualifies any more (the former
	# Cistern / boss chest sources included). Provenance labels stay exact.
	check(state.pending_level_ups == 6 and state.qualifying_choices() == 0 and RunState.INSIGHT_CHOICE_SOURCES.is_empty(),
		"no source is Insight-eligible any more (not even the former chest sources)")
	var heads: Array = []
	var serials: Array = []
	while state.pending_level_ups > 0:
		var head := state.peek_choice()
		heads.append([String(head.source), bool(head.insight)])
		serials.append(int(head.serial))
		state.consume_level_up()
	check(heads == [["xp", false], ["xp", false], ["cistern_chest", false], ["saint_chest", false], ["bonus", false],
		["oasis", false]], "FIFO provenance matches the grant order, all unqualified (%s)" % str(heads))
	var distinct := {}
	for value in serials:
		distinct[value] = true
	check(distinct.size() == 6 and not state.consume_level_up(), "every consumption raises the head serial; nothing below zero")
	# External counter edits (fixtures/tools) stay synchronized and unqualified.
	state.grant_bonus_level(RunState.CHOICE_SOURCE_BOSS_CHEST, true)
	state.pending_level_ups = 3
	check(state.pending_level_ups == 3 and state.qualifying_choices() == 0 and not bool(state.peek_choice().insight)
		and String(state.peek_choice().source) == "boss_chest",
		"raising the counter appends unqualified legacy choices behind the real one")
	var serial := state.choice_serial()
	state.pending_level_ups = 2
	check(state.choice_serial() != serial and state.qualifying_choices() == 0 and state.pending_level_ups == 2
		and String(state.peek_choice().source) == "legacy",
		"lowering the counter drops the OLDEST choice (never relabelled)")
	state.pending_level_ups = 0
	check(state.choice_queue().is_empty() and state.peek_choice().is_empty(), "zero pending = empty queue")
	# Snapshot round trip (CHANGED CONTRACT: version 8 adds the player vitality;
	# the queue block is unchanged since version 7).
	var live := RunState.new()
	live.add_xp(live.xp_required(1))
	live.grant_bonus_level(RunState.CHOICE_SOURCE_CISTERN_CHEST, true)
	var data := live.to_snapshot()
	check(int(data.version) == 8 and (data.choice_queue as Array).size() == 2, "snapshot v8 carries the run-length queue")
	var copy := RunState.new()
	check(copy.restore_snapshot(data) and copy.pending_level_ups == 2 and copy.qualifying_choices() == 0
		and copy.choice_queue() == live.choice_queue(), "a v8 snapshot restores the exact (unqualified) provenance")
	var v7 := data.duplicate(true)
	v7.version = 7
	check(copy.restore_snapshot(v7) and copy.pending_level_ups == 2 and copy.qualifying_choices() == 0
		and copy.choice_queue() == live.choice_queue(), "a v7 snapshot (before player vitality) keeps the exact queue")
	var v6 := data.duplicate(true)
	v6.version = 6
	v6.choice_queue = [{"source": "xp", "insight": false, "count": 1}, {"source": "cistern_chest", "insight": true, "count": 1}]
	check(copy.restore_snapshot(v6) and copy.pending_level_ups == 2 and copy.qualifying_choices() == 0
		and String(copy.choice_queue()[1].source) == "cistern_chest",
		"a v6 'qualifying' cistern row restores its source but NEVER the Insight flag")
	# Legacy and malformed queues fail closed.
	var legacy := data.duplicate(true)
	legacy.version = 5
	check(copy.restore_snapshot(legacy) and copy.pending_level_ups == 2 and copy.qualifying_choices() == 0
		and String(copy.peek_choice().source) == "legacy", "a v5 snapshot restores pending choices as unqualified legacy")
	var spoof := data.duplicate(true)
	spoof.choice_queue = [{"source": "xp", "insight": true, "count": 1}, {"source": "bonus", "insight": true, "count": 1}]
	check(copy.restore_snapshot(spoof) and copy.qualifying_choices() == 0, "a spoofed flag on a non-chest source never qualifies")
	var mismatch := data.duplicate(true)
	mismatch.choice_queue = [{"source": "cistern_chest", "insight": true, "count": 5}]
	check(copy.restore_snapshot(mismatch) and copy.pending_level_ups == 2 and copy.qualifying_choices() == 0,
		"an inconsistent queue (sum != pending) is replaced by unqualified legacy choices")
	var broken := data.duplicate(true)
	broken.choice_queue = "nonsense"
	check(copy.restore_snapshot(broken) and copy.qualifying_choices() == 0, "a malformed queue fails closed")
	# The legacy Insight block (version 1) adapts the quest. CHANGED CONTRACT
	# (shared progression): its per-run rank is NOT a right and is ignored; the live
	# (frozen permanent) rank stays.
	var old := data.duplicate(true)
	old.insight = {"version": 1, "rank": 2, "discoveries": ["insight.surface.memory_cache"]}
	var live_rank := copy.insight.get_rank()
	check(copy.restore_snapshot(old) and copy.insight.get_rank() == live_rank and copy.insight.quest.is_completed(&"memory_cache")
		and copy.insight.quest.owed_rewards().is_empty() and bool(copy.insight.quest.legacy_adapted),
		"a legacy Insight ledger maps onto the quest conservatively; its old rank grants nothing")
	var future := data.duplicate(true)
	future.insight = {"version": 9, "rank": 1}
	var rank_before := copy.insight.get_rank()
	check(not copy.restore_snapshot(future) and copy.insight.get_rank() == rank_before, "an unknown Insight version is refused whole")
	done("queue")


# ------------------------------------------------------------- seam model --

func _test_candidate_seam() -> void:
	for index in range(3):
		var definition := character(index)
		var state := UpgradeState.new(definition)
		var name := String(definition.id)
		check(state.get_definition(INSIGHT_CARD) != null and not UpgradeState.is_build_skill(state.get_definition(INSIGHT_CARD)),
			"%s: Dune Sight is in the pool but never a build skill" % name)
		check(state.check_rank_up(INSIGHT_CARD) == UpgradeState.REASON_SOURCE_REQUIRED and not state.apply(INSIGHT_CARD)
			and state.get_rank(INSIGHT_CARD) == 0, "%s: the generic rank API fails closed for Insight" % name)
		check(not state.get_offer_candidates().has(INSIGHT_CARD) and not state.get_offer_candidates({"insight": true}).has(INSIGHT_CARD),
			"%s: no Insight without a complete qualifying context" % name)
		check(state.get_offer_candidates(QUALIFYING).has(INSIGHT_CARD), "%s: a qualifying context adds the Insight card" % name)
		var maxed := QUALIFYING.duplicate()
		maxed.insight_rank = 3
		check(not state.get_offer_candidates(maxed).has(INSIGHT_CARD)
			and state.check_insight_offer(INSIGHT_CARD, maxed) == UpgradeState.REASON_INSIGHT_MAXED, "%s: rank 3 excludes Insight" % name)
		var malformed := QUALIFYING.duplicate()
		malformed.insight_rank = "2"
		check(state.check_insight_offer(INSIGHT_CARD, malformed) != UpgradeState.OK_REASON, "%s: a malformed rank fails closed" % name)
		# Many seeded qualifying offers: at most one Insight card, always the
		# offense guarantee from a real offensive card, weight unchanged.
		var seen := 0
		var guarantee := true
		for seed_value in range(1, 201):
			var rng := RandomNumberGenerator.new()
			rng.seed = seed_value
			var offer := state.generate_offers(rng, 3, QUALIFYING)
			var count := 0
			var offensive := false
			for id in offer:
				if id == INSIGHT_CARD:
					count += 1
				var card := state.get_definition(id)
				if card != null and (card.is_offense() or card.is_mastery()):
					offensive = true
			if count > 1:
				guarantee = false
			if count == 1:
				seen += 1
			if not offensive:
				guarantee = false
		check(guarantee and seen > 0 and seen < 200, "%s: Insight appears sometimes, at most once, never as the offense card (%d/200)" % [name, seen])
		check(is_equal_approx(state.get_definition(INSIGHT_CARD).weight, 0.65), "%s: Dune Sight keeps weight 0.65" % name)
		# Reroll alternatives use the same context.
		var shown: Array[StringName] = [INSIGHT_CARD]
		check(not state.get_reroll_alternatives(shown, QUALIFYING).has(INSIGHT_CARD)
			and not state.get_reroll_alternatives(ids([]), {}).has(INSIGHT_CARD), "%s: reroll alternatives obey the context" % name)
	# Timed Survival exclusion wins over a qualifying context.
	var timed := UpgradeState.new(character(0))
	timed.set_excluded_stats(PackedStringArray(["insight_rank"]))
	check(timed.check_insight_offer(INSIGHT_CARD, QUALIFYING) == UpgradeState.REASON_MODE_EXCLUDED
		and not timed.get_offer_candidates(QUALIFYING).has(INSIGHT_CARD), "Timed Survival never offers Insight, qualified or not")
	done("seam")


# ------------------------------------------------------- chest provenance --

func _test_chest_provenance_model() -> void:
	var ledger := RewardChestModel.new()
	var cistern := ledger.reserve("cistern", &"cistern_trial", &"cistern", Vector3.ZERO, CISTERN_REWARD)
	var saint := ledger.reserve("saint", &"optional_boss", &"surface", Vector3.ZERO, SAINT_REWARD)
	var plain := ledger.reserve("plain", &"timed_obelisk", &"surface", Vector3.ZERO, {"levels": 1, "cures": 1})
	check(cistern > 0 and saint > 0 and plain > 0, "explicit provenance reservations are accepted")
	check(ledger.provenance_of(cistern) == [{"source": &"cistern_chest", "insight": true, "count": 1}]
		and ledger.provenance_of(saint) == [{"source": &"saint_chest", "insight": false, "count": 1}]
		and ledger.provenance_of(plain) == [{"source": RewardChestModel.DEFAULT_LEVEL_SOURCE, "insight": false, "count": 1}],
		"each owed level keeps its producer's declared provenance (default unqualified)")
	check(ledger.reserve("bad-flag", &"x", &"surface", Vector3.ZERO, {"levels": 1, "insight_eligible": 1}) == 0
		and ledger.reserve("bad-source", &"x", &"surface", Vector3.ZERO, {"levels": 1, "level_source": 5}) == 0,
		"a non-bool Insight flag or a malformed source refuses the whole reservation")
	# CHANGED CONTRACT (shared progression): a legacy reward spec still asking for the
	# run Cure slot is sanitized: the slot is DROPPED (never owed or paid).
	var snapshot := ledger.reward_of(cistern)
	check(int(snapshot.levels) == 1 and int(snapshot.cures) == 1 and not bool(snapshot.cure_slot)
		and int(ledger.legacy_slots_dropped) == 1
		and not snapshot.has("level_provenance") and not snapshot.has("insight_eligible"),
		"the legacy slot flag is dropped; the reward snapshot is otherwise unchanged by provenance")
	# A full area merges exactly, provenance included.
	var bounded := RewardChestModel.new()
	for index in range(RewardChestModel.MAX_LIVE_PER_AREA):
		bounded.reserve("f%d" % index, &"x", &"cistern", Vector3.ZERO, {"cures": 1})
	var merged := bounded.reserve("merge", &"cistern_trial", &"cistern", Vector3.ZERO, CISTERN_REWARD)
	check(merged > 0 and int(bounded.reward_of(merged).levels) == 1 and bounded.provenance_of(merged).size() == 1,
		"a merge appends the qualifying level's provenance exactly")
	bounded.mark_placed(merged, Vector3.ZERO)
	var payout := bounded.begin_open(merged)
	check((payout.level_provenance as Array) == [{"source": &"cistern_chest", "insight": true}]
		and bounded.provenance_of(merged).is_empty() and not bool(payout.cure_slot),
		"the payout pops exactly the paid level's provenance (and never a slot)")
	var replay := RunState.new()
	replay.grant_bonus_level(&"cistern_chest", true)
	check(replay.qualifying_choices() == 0, "CHANGED CONTRACT: a legacy 'insight' chest flag never qualifies in RunState")
	# A generic chest request WITHOUT provenance keys stays unqualified (no
	# accidental Insight on Saint/Timed/Quest/Oasis/generic bonus levels).
	var generic := ledger.reserve("generic", &"timed_finale", &"surface", Vector3.ZERO, {"levels": 1})
	check(generic > 0 and ledger.provenance_of(generic) == [{"source": RewardChestModel.DEFAULT_LEVEL_SOURCE,
		"insight": false, "count": 1}], "a generic chest level defaults to unqualified")
	var spoofed := RunState.new()
	spoofed.grant_bonus_level(RewardChestModel.DEFAULT_LEVEL_SOURCE, true)
	check(spoofed.qualifying_choices() == 0, "even a true flag on a generic chest source never qualifies (RunState fail-closed)")
	done("chest_model")


# ----------------------------------------------------------- oasis option --

func _test_oasis_option_model() -> void:
	# CHANGED CONTRACT (shared progression, docs/ARCHITECTURE.md "Shared progression"): Sharpened
	# Sight (+1 Insight) is REMOVED from the Oasis pool; Insight is the
	# permanent shared node. Fresh Insight stays an ordinary bonus level.
	var rules: OasisRewardRules = load("res://data/run/standard_oasis_reward_rules.tres")
	var clean := rules.sanitized()
	check(not clean.option_ids().has(&"sharpened_sight") and is_equal_approx(clean.weight_of(&"sharpened_sight"), 0.0)
		and is_equal_approx(clean.weight_of(&"fresh_insight"), 25.0) and is_equal_approx(clean.weight_of(&"drink"), 100.0),
		"Sharpened Sight is not in the pool; the other weights are unchanged")
	var model := OasisRewardModel.new(rules, 9)
	var state := RunState.new()
	var blessings := BlessingState.new()
	check(not model.is_available(&"sharpened_sight", state, blessings, {})
		and not model.is_available(&"sharpened_sight", state, blessings, {"insight_allowed": true}),
		"never available, whatever a (legacy) context says")
	# A legacy weight in data cannot bring it back.
	var only := OasisRewardRules.new()
	only.blessings = rules.blessings.duplicate()
	var weights := {}
	for id in rules.option_ids():
		weights[id] = 0.0
	weights[&"sharpened_sight"] = 25.0
	weights[&"swift_sands"] = 100.0
	weights[&"suns_fury"] = 100.0
	weights[&"fresh_insight"] = 25.0
	only.option_weights = weights
	var pool := OasisRewardModel.new(only, 4)
	var context := {"insight_allowed": true}
	pool.create_offer(state, blessings, context)
	check(not pool.option_ids().has(&"sharpened_sight") and pool.option_ids().size() == 3,
		"three valid cards are drawn; the removed card never appears")
	var rank_before := state.insight.get_rank()
	var result := pool.claim(pool.token, &"sharpened_sight", state, blessings, context, {})
	check(not bool(result.ok) and StringName(result.outcome) == OasisRewardModel.REJECT_UNKNOWN
		and state.insight.get_rank() == rank_before and pool.has_offer(),
		"a stale Sharpened Sight claim is refused as unknown; nothing changes, the offer stays")
	check(not state.insight.grant_rank(InsightState.SOURCE_OASIS) and not state.insight.grant_rank(&"xp")
		and state.insight.get_rank() == rank_before, "no grant source raises the rank any more")
	done("oasis_model")


# -------------------------------------------------------- quest model --

func new_quest() -> InsightQuestState:
	var quest := InsightQuestState.new()
	quest.configure(load("res://data/insight/insight_quest_rules.tres"))
	return quest


func walk(quest: InsightQuestState, from: Vector2, to: Vector2, step: float = 0.25) -> Vector2:
	# Continuous samples from `from` to `to` (step metres per frame).
	var distance := from.distance_to(to)
	var count := maxi(1, ceili(distance / step))
	for index in range(1, count + 1):
		var point := from.lerp(to, float(index) / float(count))
		quest.sample(Vector3(point.x, 0.0, point.y), STEP)
	return to


func _test_quest_model_trail() -> void:
	var quest := new_quest()
	check(is_equal_approx(quest.rules.segment_distance, 12.0), "segment distance starts at 12 m (resource-configurable)")
	# INSIGHT TIMING (updated expectation): the first trace is scheduled, not
	# instant; its guaranteed time passes through the model's own tick.
	check(quest.next_station() == &"trace_1" and quest.is_placement_eligible(&"trace_1", 1)
		and not quest.needs_placement(&"trace_1", 1), "the first trace is eligible at Insight 1 but waits for its timer")
	quest.advance_timing(quest.timing_wait(&"trace_1"), 1)
	check(quest.next_station() == &"trace_1" and not quest.needs_placement(&"trace_1", 0) and quest.needs_placement(&"trace_1", 1),
		"the first trace waits for Insight 1")
	check(not quest.needs_placement(&"trace_2", 3) and not quest.needs_placement(&"memory_cache", 3)
		and not quest.needs_placement(&"echo_shrine", 3) and not quest.needs_placement(&"thirsting_saint", 3),
		"rank 3 early never skips the strict sequence")
	check(quest.record_placement(&"trace_1", Vector3(0, 0, 0), 1) and not quest.record_placement(&"trace_1", Vector3(5, 0, 5), 1),
		"a placement is frozen once")
	var completion := quest.complete_station(&"trace_1", 1, 10)
	check(bool(completion.ok) and StringName(completion.reward) == &"" and quest.segment_state() == InsightQuestState.Segment.HEADING,
		"trace 1 opens a HEADING segment and pays nothing")
	check(not bool(quest.complete_station(&"trace_1", 1, 10).ok), "a completed station cannot complete again")
	# Progress before the heading is frozen never counts.
	quest.sample(Vector3(30, 0, 0), STEP)
	check(quest.freeze_heading(Vector2(1, 0), Vector3(17, 0, 0)) and quest.segment_state() == InsightQuestState.Segment.WALKING,
		"the heading/waypoint freeze")
	check(not quest.freeze_heading(Vector2(0, 1), Vector3(0, 0, 17)), "a frozen heading is never re-rolled")
	# Baseline at the trace.
	quest.mark_discontinuity()
	quest.sample(Vector3(0, 0, 0), STEP)
	# Waiting adds nothing.
	for index in range(600):
		quest.sample(Vector3(0, 0, 0), STEP)
	check(is_zero_approx(quest.segment_progress()), "waiting adds no progress")
	# Circling (radius 3, two loops) adds at most its radius.
	for index in range(240):
		var angle := TAU * float(index) / 120.0
		quest.sample(Vector3(3.0 * cos(angle) - 3.0, 0.0, 3.0 * sin(angle)), STEP)
	check(quest.segment_progress() <= 0.5 and quest.segment_state() == InsightQuestState.Segment.WALKING,
		"circling beside the trace adds no net progress (%.2f)" % quest.segment_progress())
	# Back-and-forth: only the farthest NET point counts.
	var here := walk(quest, Vector2(0, 0), Vector2(0, 0))
	for index in range(10):
		here = walk(quest, here, Vector2(4, 0))
		here = walk(quest, here, Vector2(0, 0))
	check(absf(quest.segment_progress() - 4.0) < 0.05, "back-and-forth counts only the farthest net point (%.2f)" % quest.segment_progress())
	# A teleport far ahead adds nothing; walking on from there adds only the
	# metres actually walked (1 m), never the jump.
	quest.sample(Vector3(13, 0, 0), STEP)
	check(absf(quest.segment_progress() - 4.0) < 0.05 and quest.discontinuities > 0, "a teleport/reposition adds nothing")
	walk(quest, Vector2(13, 0), Vector2(14, 0))
	check(absf(quest.segment_progress() - 5.0) < 0.05, "after a jump only the walked metres count (%.2f)" % quest.segment_progress())
	quest.mark_discontinuity()
	quest.sample(Vector3(4, 0, 0), STEP)
	# Walking off sideways out of the corridor does not count.
	here = walk(quest, Vector2(4, 0), Vector2(4, 12))
	here = walk(quest, here, Vector2(9, 12))
	check(absf(quest.segment_progress() - 5.0) < 0.05 and quest.corridor_rejections > 0,
		"progress far outside the corridor does not count")
	quest.mark_discontinuity()
	quest.sample(Vector3(4, 0, 0), STEP)
	# A generous detour around a cactus (3 m sideways) still counts.
	here = walk(quest, Vector2(4, 0), Vector2(5, 3))
	here = walk(quest, here, Vector2(8, 3))
	here = walk(quest, here, Vector2(9, 0))
	check(absf(quest.segment_progress() - 9.0) < 0.05, "a cactus detour inside the corridor counts (%.2f)" % quest.segment_progress())
	# Arrive.
	walk(quest, here, Vector2(12.5, 0))
	check(quest.segment_state() == InsightQuestState.Segment.ARRIVED and quest.needs_placement(&"trace_2", 1)
		and not quest.needs_placement(&"trace_2", 0), "12 m of net directed progress arrives; the station still needs its rank")
	var before := quest.segment_progress()
	walk(quest, Vector2(12.5, 0), Vector2(0, 0))
	check(quest.segment_progress() == before and quest.segment_state() == InsightQuestState.Segment.ARRIVED,
		"arrival and earned progress survive backtracking")
	done("quest_trail")


func _test_quest_model_rewards_and_snapshots() -> void:
	var quest := new_quest()
	var level_requirement := 37
	# INSIGHT TIMING (updated fixture): each timed station's wait passes
	# through the model's own tick before its placement.
	quest.advance_timing(quest.timing_wait(&"trace_1"), 1)
	quest.record_placement(&"trace_1", Vector3.ZERO, 1)
	quest.complete_station(&"trace_1", 1, level_requirement)
	quest.freeze_heading(Vector2(1, 0), Vector3(17, 0, 0))
	quest.debug_arrive()
	check(quest.record_placement(&"trace_2", Vector3(17, 0, 0), 1), "trace 2 placed at its waypoint")
	quest.complete_station(&"trace_2", 1, level_requirement)
	quest.freeze_heading(Vector2(0, 1), Vector3(17, 0, 17))
	quest.debug_arrive()
	quest.record_placement(&"trace_3", Vector3(17, 0, 17), 1)
	var tracks := quest.complete_station(&"trace_3", 1, level_requirement)
	check(StringName(tracks.reward) == &"lost_tracks" and int(tracks.xp) == ceili(37.0 * 0.25),
		"Lost Tracks: ceil(25%% of the FULL requirement) = %d" % int(tracks.xp))
	check(quest.owed_rewards() == ids([&"lost_tracks"]), "the reward is RESERVED (owed) before any physical spawn")
	check(not quest.mark_paid(&"lost_tracks", 0) and quest.mark_paid(&"lost_tracks", 41) and not quest.mark_paid(&"lost_tracks", 42),
		"paid exactly once, only with a real shard record")
	check(int(quest.get_reward(&"lost_tracks").xp) == ceili(37.0 * 0.25), "the frozen base never changes")
	# The cache waits for Insight 2 even after its walk arrived.
	quest.freeze_heading(Vector2(-1, 0), Vector3(0, 0, 17))
	quest.debug_arrive()
	quest.advance_timing(quest.timing_wait(&"memory_cache"), 1)
	check(not quest.needs_placement(&"memory_cache", 1) and not quest.is_timing_pending(&"memory_cache"),
		"the walked, timed cache segment waits for Insight 2 (no acceptance while ineligible)")
	quest.advance_timing(0.0, 2)
	check(not quest.needs_placement(&"memory_cache", 1) and quest.needs_placement(&"memory_cache", 2),
		"the walked cache segment waits for Insight 2 (progress kept)")
	quest.record_placement(&"memory_cache", Vector3(0, 0, 17), 2)
	var cache := quest.complete_station(&"memory_cache", 2, 120)
	check(int(cache.xp) == 60 and not quest.mirror_revealed(), "Memory Cache: ceil(50%% of 120) = 60")
	quest.freeze_heading(Vector2(0, -1), Vector3(0, 0, 0))
	quest.debug_arrive()
	quest.advance_timing(quest.timing_wait(&"echo_shrine"), 3)
	check(not quest.needs_placement(&"echo_shrine", 2) and quest.needs_placement(&"echo_shrine", 3), "the shrine waits for Insight 3")
	quest.record_placement(&"echo_shrine", Vector3(0, 0, 0), 3)
	var shrine := quest.complete_station(&"echo_shrine", 3, 101)
	check(int(shrine.xp) == 101 and quest.mirror_revealed() and quest.next_station() == &""
		and not quest.needs_placement(&"thirsting_saint", 3), "Echo Shrine: 100%% of the requirement; the mirror is timed")
	quest.advance_timing(quest.timing_wait(&"thirsting_saint"), 3)
	check(quest.needs_placement(&"thirsting_saint", 3) and not quest.needs_placement(&"thirsting_saint", 2),
		"Echo Shrine: 100%% of the requirement and the Mirrored Oasis is revealed (Insight 3)")
	check(InsightQuestState.frozen_xp(1, 0.25) == 1 and InsightQuestState.frozen_xp(5, 0.5) == 3, "rounding: ceil, at least 1")
	# Snapshot round trip and sanitizing.
	var copy := new_quest()
	check(copy.restore_snapshot(quest.to_snapshot()) and copy.next_station() == &"" and copy.mirror_revealed()
		and copy.owed_rewards() == quest.owed_rewards() and int(copy.get_reward(&"memory_cache").xp) == 60,
		"a quest snapshot restores the stations and the reward ledger")
	var gap := quest.to_snapshot()
	gap.completed = ["trace_1", "memory_cache"]
	check(copy.restore_snapshot(gap) and copy.is_completed(&"trace_1") and not copy.is_completed(&"memory_cache")
		and copy.get_reward(&"memory_cache").is_empty(), "a non-prefix completion list is cut at the gap (strict sequence)")
	check(not copy.restore_snapshot({"version": 7}), "an unknown quest version is refused")
	done("quest_rewards")


# ------------------------------------------------------------- arena tests --

func _test_qualifying_chest_choice() -> void:
	# SUPPLEMENTAL (same-spec ledger chest): the genuine producers are covered
	# by _test_real_scheduled_boss_chest and _test_full_cistern_completion.
	var arena: Node = await new_arena()
	if not composed(arena):
		return
	var state: RunState = arena.run_state
	var lu: Node = arena.level_ups
	var base: Vector3 = arena.player.global_position
	# CHANGED CONTRACT (shared progression, docs/ARCHITECTURE.md "Shared progression"): a chest built
	# from the LEGACY Cistern spec (slot + insight_eligible) pays its level and
	# Cure only: the slot is dropped, its choice is UNQUALIFIED, the Insight
	# card is neither offered nor accepted and the rank never rises.
	var chest := force_chest(arena, base + Vector3(2.0, 0.0, 0.0), CISTERN_REWARD, "test:cistern")
	check(chest > 0 and not arena.reward_chests.insight_qualifies(chest), "the legacy chest advertises no Insight choice")
	var capacity_before := state.get_capacity()
	var rank_before := state.insight.get_rank()
	check(await open_chest_at(arena, chest), "the real interaction opens the legacy chest")
	check(int(arena.flow_state) == FLOW_UPGRADE and state.pending_level_ups == 1 and not bool(lu.offer_context.get("insight", true))
		and StringName(lu.offer_context.get("source", &"")) == &"cistern_chest", "the chest's ONE choice keeps its source, unqualified")
	check(state.get_capacity() == capacity_before and not state.cistern_cure_slot_unlocked, "no run Cure slot is granted")
	check(not arena.player.upgrades.get_offer_candidates(lu.offer_context).has(INSIGHT_CARD)
		and not lu.current_offer.has(INSIGHT_CARD), "Insight is not a candidate of this choice")
	check(not arena.upgrade_menu.get_header_text().contains("+1 Insight"), "the menu shows no Insight chest hint")
	# A forced (spoofed) Insight card is refused at acceptance: no rank, the
	# choice is NOT consumed, the ordinary card stays choosable.
	var context: Dictionary = lu.offer_context.duplicate()
	var ordinary := first_ordinary(lu.current_offer)
	var forced: Array[StringName] = [INSIGHT_CARD, ordinary]
	lu.current_offer = forced
	lu._present()
	await frames(2)
	var selected_before: int = arena.player.upgrades.get_selected_count()
	lu.choose(INSIGHT_CARD)
	await frames(2)
	check(state.insight.get_rank() == rank_before and state.pending_level_ups == 1 and int(lu.insight_grants) == 0,
		"a spoofed Insight card grants nothing and consumes no choice")
	check(arena.player.upgrades.get_selected_count() == selected_before and arena.player.upgrades.get_rank(INSIGHT_CARD) == 0,
		"no combat rank, no skill slot")
	lu.choose(ordinary)
	await frames(2)
	check(int(arena.flow_state) == FLOW_PLAYING and int(context.serial) != state.choice_serial(), "the ordinary card resolves the head")
	await resolve_ordinary(arena)
	paused = false
	done("qualifying_chest")


func _test_mixed_queue_and_stale_cards() -> void:
	# SUPPLEMENTAL (same-spec ledger chests); see _test_mixed_sources_queue for
	# the genuine Oasis/quest/Saint producers.
	var arena: Node = await new_arena()
	if not composed(arena):
		return
	var state: RunState = arena.run_state
	var lu: Node = arena.level_ups
	var base: Vector3 = arena.player.global_position
	state.add_xp(state.xp_required(1) + state.xp_required(2))
	var qualifying := force_chest(arena, base + Vector3(2.0, 0.0, 0.0), CISTERN_REWARD, "mixed:cistern")
	check(await open_chest_at(arena, qualifying) and int(arena.flow_state) == FLOW_UPGRADE, "XP + chest queue opens")
	var contexts: Array = []
	var insight_in_unqualified := false
	for attempt in range(6):
		if int(arena.flow_state) != FLOW_UPGRADE or lu.current_offer.is_empty():
			break
		var insight := bool(lu.offer_context.get("insight", false))
		contexts.append([String(lu.offer_context.get("source", "")), insight])
		if not insight and lu.current_offer.has(INSIGHT_CARD):
			insight_in_unqualified = true
		if not insight:
			# A stale/crafted Insight submission on an XP head is refused.
			var rank := state.insight.get_rank()
			var pending := state.pending_level_ups
			lu.choose(INSIGHT_CARD)
			var spoof: Array[StringName] = [INSIGHT_CARD]
			var real: Array[StringName] = lu.current_offer.duplicate()
			lu.current_offer = spoof
			lu.offer_context["insight"] = true
			lu.choose(INSIGHT_CARD)
			check(state.insight.get_rank() == rank and state.pending_level_ups == pending,
				"a stale or spoofed Insight card on an unqualified head grants nothing")
			lu.offer_context["insight"] = false
			lu.current_offer = real
		lu.choose(first_ordinary(lu.current_offer))
		await frames(2)
	# CHANGED CONTRACT (shared progression): the chest head is unqualified too.
	check(contexts == [["xp", false], ["xp", false], ["cistern_chest", false]], "XP heads first, then the chest (%s)" % str(contexts))
	check(not insight_in_unqualified, "no Insight card in collected-XP level-ups")
	await resolve_ordinary(arena)
	# Saint chest + a direct bonus level: never qualifying.
	var saint := force_chest(arena, base + Vector3(-2.0, 0.0, 0.0), SAINT_REWARD, "mixed:saint")
	state.grant_bonus_level()
	check(await open_chest_at(arena, saint) and int(arena.flow_state) == FLOW_UPGRADE, "Saint chest + bonus level queue opens")
	var unqualified := true
	for attempt in range(4):
		if int(arena.flow_state) != FLOW_UPGRADE or lu.current_offer.is_empty():
			break
		if bool(lu.offer_context.get("insight", false)) or lu.current_offer.has(INSIGHT_CARD):
			unqualified = false
		lu.choose(first_ordinary(lu.current_offer))
		await frames(2)
	check(unqualified and state.insight.get_rank() == 0, "the Saint chest and ordinary bonus levels never offer Insight")
	# Travel context changes keep the queue (area context only).
	state.grant_bonus_level(RunState.CHOICE_SOURCE_CISTERN_CHEST, true)
	arena.discovery.set_area_context(&"cistern", Rect2(Vector2(-20, -20), Vector2(40, 40)))
	arena.discovery.set_area_context(&"surface", Rect2())
	check(state.qualifying_choices() == 0 and String(state.choice_queue()[0].source) == "cistern_chest",
		"an area change never relabels or drops queued provenance (CHANGED CONTRACT: unqualified)")
	arena.check_level_up()
	await resolve_ordinary(arena)
	paused = false
	done("mixed_queue")


func _test_rerolls_keep_source() -> void:
	var arena: Node = await new_arena()
	if not composed(arena):
		return
	var state: RunState = arena.run_state
	var lu: Node = arena.level_ups
	var chest := force_chest(arena, arena.player.global_position + Vector3(2.0, 0.0, 0.0), CISTERN_REWARD, "reroll:cistern")
	if not require(await open_chest_at(arena, chest) and int(arena.flow_state) == FLOW_UPGRADE, "the qualifying chest opened the menu"):
		return
	# Rerolls need the shared reroll node: this suite's lease owns it through
	# the explicit fixture in run() (CHANGED CONTRACT, shared progression). The chest
	# head is unqualified now, so rerolls must keep it unqualified too.
	var serial := int(lu.offer_context.get("serial", -1))
	var same := true
	for attempt in range(3):
		lu.reroll(lu.offer_version)
		if int(lu.offer_context.get("serial", -2)) != serial or bool(lu.offer_context.get("insight", true)) \
				or StringName(lu.offer_context.get("source", &"")) != &"cistern_chest" or lu.current_offer.has(INSIGHT_CARD):
			same = false
		for id in lu.current_offer:
			if not arena.player.upgrades.is_offer_eligible(id, lu.offer_context):
				same = false
	check(same and int(lu.rerolls_used) == 3 and int(lu.rerolls_left) == 0,
		"three shared rerolls keep the chest's source and identity and never add Insight")
	var offer_before: Array = lu.current_offer.duplicate()
	check(not lu.reroll(lu.offer_version) and lu.current_offer == offer_before
		and StringName(lu.last_reroll_rejection) == &"exhausted", "the shared budget is exhausted for the whole run")
	lu.choose(first_ordinary(lu.current_offer))
	await resolve_ordinary(arena)
	# An XP choice after the qualifying one never inherits it, rerolls neither.
	state.add_xp(state.xp_required(state.level))
	arena.check_level_up()
	await frames(3)
	check(int(arena.flow_state) == FLOW_UPGRADE and not bool(lu.offer_context.get("insight", true))
		and not lu.current_offer.has(INSIGHT_CARD), "the next XP choice is unqualified")
	await resolve_ordinary(arena)
	paused = false
	done("rerolls")


func _test_full_build_and_mastery() -> void:
	var arena: Node = await new_arena()
	if not composed(arena):
		return
	var state: RunState = arena.run_state
	var upgrades: UpgradeState = arena.player.upgrades
	# Max out five real skills through the real rules.
	max_build(upgrades)
	check(upgrades.get_selected_count() == 5 and upgrades.is_build_complete(), "a maxed five-skill build (MAX LEVEL)")
	var candidates := upgrades.get_offer_candidates(QUALIFYING)
	check(candidates.has(MASTERY) and candidates.has(INSIGHT_CARD) and candidates.size() == 2,
		"seam (pure): MAX LEVEL Mastery and an explicitly qualifying context still coexist")
	# CHANGED CONTRACT (shared progression): the real chest choice is never qualifying,
	# so the real MAX LEVEL offer is Mastery only.
	var chest := force_chest(arena, arena.player.global_position + Vector3(2.0, 0.0, 0.0), CISTERN_REWARD, "full:cistern")
	if not require(await open_chest_at(arena, chest) and int(arena.flow_state) == FLOW_UPGRADE, "the chest opened the menu"):
		return
	var lu: Node = arena.level_ups
	check(lu.current_offer == [MASTERY] and not lu.current_offer.has(INSIGHT_CARD), "the real offer holds Mastery only")
	lu.choose(MASTERY)
	await frames(2)
	check(state.insight.get_rank() == 0 and upgrades.get_selected_count() == 5 and upgrades.is_build_complete()
		and upgrades.is_eligible(MASTERY), "a full build: no sixth skill, no Insight, Mastery stays unlocked")
	await resolve_ordinary(arena)
	paused = false
	done("full_build")


func _test_real_trail_walk() -> void:
	var arena: Node = await new_arena()
	if not composed(arena):
		return
	var state: RunState = arena.run_state
	var quest: InsightQuestState = state.insight.quest
	var field: Node = arena.discovery.field
	paused = true
	for index in range(30):
		arena.advance_frame(STEP)
	check(not quest.has_placement(&"trace_1") and field.sites.is_empty() and arena.discovery.objective() == null,
		"Insight 0: no station, no objective")
	# CHANGED CONTRACT (shared progression): no live grant source; the gated fixture
	# path stands in for a permanent Insight 1.
	check(not state.insight.grant_rank(InsightState.SOURCE_OASIS) and state.insight.set_rank(1),
		"Insight 1 through the gated fixture path (no live grant source)")
	for index in range(12):
		arena.advance_frame(STEP)
	# INSIGHT TIMING (updated expectation): Insight 1 alone no longer places
	# the first trace; its guaranteed time passes through the real Insight tick.
	check(not quest.has_placement(&"trace_1"), "Insight 1 alone does not place the first trace at once")
	InsightQuestDriver.elapse_wait(arena, &"trace_1")
	for index in range(12):
		arena.advance_frame(STEP)
	var first: Variant = quest.get_placement(&"trace_1")
	if not require(first is Vector3, "the first trace was placed by the real bounded probes"):
		paused = false
		return
	check(flat(first, arena.player.global_position) >= 3.5, "the first trace is placed near, never at the feet")
	check(int(field.max_probes_in_frame) <= int(quest.rules.probes_per_frame), "placement probes stay within the per-frame budget")
	var placed_again: Variant = quest.get_placement(&"trace_1")
	for index in range(20):
		arena.advance_frame(STEP)
	check(placed_again == quest.get_placement(&"trace_1") and int(field.notices_sent) == 1,
		"redraws/rank signals never respawn the site or repeat its notice")
	# Real input: E opens, Escape leaves (nothing consumed), E + accept claims.
	paused = false
	arena.player.global_position = (first as Vector3) + Vector3(0.0, 0.0, 1.4)
	root.gui_release_focus()
	await frames(2)
	if not require(field.sites.has(&"trace_1"), "the trace node exists on the surface"):
		return
	var prompt: Node = field.sites[&"trace_1"].get_node("InteractionPrompt")
	check(prompt.visible, "the live world prompt glyph is shown at the trace")
	await tap_key(KEY_E)
	check(int(arena.flow_state) == FLOW_DISCOVERY, "E examines the trace")
	# The modal's arming delay (wall clock) and the held E's release pass first.
	if not require(await wait_armed(arena.discovery.menu), "the trace card armed before Escape"):
		return
	await tap_key(KEY_ESCAPE)
	await frames(2)
	check(int(arena.flow_state) == FLOW_PLAYING and not quest.is_completed(&"trace_1"), "Leave consumes nothing")
	await tap_key(KEY_E)
	var token: int = arena.discovery.model.token
	arena.discovery.choose(token, InsightDiscoveryModel.ACCEPT)
	await frames(2)
	check(quest.is_completed(&"trace_1") and quest.segment_state() >= InsightQuestState.Segment.HEADING,
		"accepting completes the trace")
	arena.discovery.choose(token, InsightDiscoveryModel.ACCEPT)
	check(not bool(arena.discovery.model.claim(token, InsightDiscoveryModel.ACCEPT, state, &"surface",
		arena.player.global_position).ok), "a replayed claim is rejected")
	paused = true
	for index in range(12):
		arena.advance_frame(STEP)
	if not require(quest.segment_state() == InsightQuestState.Segment.WALKING, "the heading freezes within a few bounded frames"):
		paused = false
		return
	var heading: Vector2 = quest.segment().heading
	var dir := Vector3(heading.x, 0.0, heading.y)
	check(field.sites[&"trace_1"].get_node_or_null("Trail") != null, "the investigated trace shows footprints along the heading")
	# Waiting, then teleporting ahead: nothing counts.
	for index in range(240):
		arena.advance_frame(STEP)
	check(is_zero_approx(quest.segment_progress()), "waiting on the surface adds no progress")
	var start: Vector3 = arena.player.global_position
	arena.player.global_position = start + dir * 14.0
	arena.advance_frame(STEP)
	arena.advance_frame(STEP)
	check(quest.segment_progress() < 1.0 and not quest.has_placement(&"trace_2"), "a teleport along the trail adds nothing")
	arena.player.global_position = start
	arena.discovery.field.mark_discontinuity()
	arena.advance_frame(STEP)
	# Circling beside the trace adds no net distance.
	for index in range(240):
		var angle := TAU * float(index) / 120.0
		arena.player.global_position = start + Vector3(cos(angle), 0.0, sin(angle))
		arena.advance_frame(STEP)
	# Capped by the farthest NET point of the 1 m circle (start is <= 1.4 m
	# from the trace), never accumulated per loop.
	check(quest.segment_progress() < 3.0, "circling does not walk the trail (%.2f)" % quest.segment_progress())
	arena.player.global_position = start
	arena.discovery.field.mark_discontinuity()
	arena.advance_frame(STEP)
	# Walk the trail continuously (combat movement speed) until it arrives.
	var position := start
	for index in range(100):
		if quest.segment_state() == InsightQuestState.Segment.ARRIVED:
			break
		position += dir * 0.2
		arena.player.global_position = position
		arena.advance_frame(STEP)
	check(quest.segment_state() == InsightQuestState.Segment.ARRIVED, "12 m walked along the heading arrive")
	for index in range(12):
		arena.advance_frame(STEP)
	var second: Variant = quest.get_placement(&"trace_2")
	check(second is Vector3, "walking 12+ m along the frozen heading reveals the next trace")
	if second is Vector3:
		var offset := Vector2((second as Vector3).x - (first as Vector3).x, (second as Vector3).z - (first as Vector3).z)
		check(offset.normalized().dot(heading) > 0.8 and absf(offset.length() - quest.rules.waypoint_distance()) <= 3.2,
			"the next trace lies ahead along the frozen heading (%.1f m)" % offset.length())
		check(flat(second, arena.player.global_position) >= 3.0, "the next trace is ahead of the player, not under the feet")
	paused = false
	done("real_trail")


func collect_bundle(arena: Node, point: Vector3) -> int:
	# Walk onto a Shard bundle and collect it on PLAYING frames (choices are
	# resolved with ordinary cards). Returns the base XP collected meanwhile.
	var shards: Node = arena.shards
	var collected := int(shards.model.collected_total)
	paused = true
	arena.player.global_position = point
	for index in range(40):
		if int(arena.flow_state) == FLOW_PLAYING:
			arena.advance_frame(STEP)
		else:
			paused = false
			await resolve_ordinary(arena)
			paused = true
			arena.player.global_position = point
	paused = false
	await resolve_ordinary(arena)
	return int(shards.model.collected_total) - collected


func _test_rank_gates_and_rewards() -> void:
	var arena: Node = await new_arena()
	if not composed(arena):
		return
	var state: RunState = arena.run_state
	var quest: InsightQuestState = state.insight.quest
	var shards: Node = arena.shards
	# CHANGED CONTRACT (shared progression): no live grant source exists any more; the
	# rank-gate checks raise the rank through the gated fixture path (set_rank)
	# exactly one step at a time, as the retired Oasis card did.
	check(not state.insight.grant_rank(InsightState.SOURCE_OASIS), "the retired Oasis grant source is refused")
	state.insight.set_rank(state.insight.get_rank() + 1)
	var reached: String = InsightQuestDriver.reach(arena, &"trace_3", root)
	if not require(reached.is_empty(), "the real quest reaches trace 3 at Insight 1 " + reached):
		return
	var level := state.level
	var expected := maxi(1, ceili(float(state.xp_required(level)) * 0.25))
	var dropped := int(shards.model.dropped_total)
	var total := state.total_xp
	if not require(InsightQuestDriver.claim(arena, &"trace_3", root), "trace 3 claimed through the real interaction"):
		return
	var entry: Dictionary = quest.get_reward(&"lost_tracks")
	check(int(entry.xp) == expected and bool(entry.paid) and int(shards.model.dropped_total) - dropped == expected
		and state.total_xp == total, "Lost Tracks: %d XP frozen and deposited as Shards, nothing paid directly" % expected)
	check(int(arena.discovery.pay_owed_rewards()) == 0 and int(shards.model.dropped_total) - dropped == expected,
		"a repeated payout pass deposits nothing more")
	state.add_xp(state.xp_required(state.level))
	check(int(quest.get_reward(&"lost_tracks").xp) == expected, "a later level change never changes the frozen base")
	# Physical collection with a collection bonus: the base once, the bonus once.
	# (+100 % keeps the integer split exact: bonus == base, earned once.)
	shards.set_xp_bonus_source(&"mutation", 100)
	var collected := int(shards.model.collected_total)
	var bonus := int(shards.model.bonus_earned_total)
	paused = true
	arena.player.global_position = entry.point
	for index in range(30):
		if int(arena.flow_state) == FLOW_PLAYING:
			arena.advance_frame(STEP)
	paused = false
	await resolve_ordinary(arena)
	check(int(shards.model.collected_total) - collected == expected
		and int(shards.model.bonus_earned_total) - bonus == expected
		and shards.model.is_conserved(), "physical collection pays the frozen base once and the bonus once; ledger conserved")
	shards.set_xp_bonus_source(&"mutation", 0)
	# The cache segment walks at Insight 1, but the cache waits for Insight 2.
	paused = true
	for index in range(12):
		arena.advance_frame(STEP)
	quest.debug_arrive()
	# INSIGHT TIMING (updated fixture): the cache's due time passes first, so
	# the next check isolates the rank gate.
	InsightQuestDriver.elapse_wait(arena, &"memory_cache")
	for index in range(12):
		arena.advance_frame(STEP)
	check(not quest.has_placement(&"memory_cache") and arena.discovery.field.get_point(&"memory_cache") == null,
		"Insight 1: the cache is neither placed nor usable after the walk")
	var objective: Variant = arena.discovery.objective()
	check(objective is Dictionary and String((objective as Dictionary).get("msg", "")).contains("needed"),
		"the short objective names the missing Insight rank")
	var trace3: Vector3 = quest.get_placement(&"trace_3") if quest.has_placement(&"trace_3") else Vector3.ZERO
	arena.player.global_position = trace3 + Vector3(0.0, 0.0, 1.4)
	arena.discovery.field.mark_discontinuity()
	state.insight.set_rank(state.insight.get_rank() + 1)
	for index in range(12):
		arena.advance_frame(STEP)
	var cache: Variant = quest.get_placement(&"memory_cache")
	var waypoint: Vector3 = quest.segment().waypoint
	check(cache is Vector3 and flat(cache, waypoint) <= 3.2 and flat(cache, arena.player.global_position) >= 3.5,
		"Insight 2: the cache appears at the frozen waypoint, not at the player's feet")
	paused = false
	if not require(cache is Vector3, "the Memory Cache was placed at Insight 2"):
		return
	var cache_level := state.level
	var cache_expected := maxi(1, ceili(float(state.xp_required(cache_level)) * 0.5))
	var cache_dropped := int(shards.model.dropped_total)
	if not require(InsightQuestDriver.claim(arena, &"memory_cache", root), "the cache is claimed for real"):
		return
	var cache_entry: Dictionary = quest.get_reward(&"memory_cache")
	check(int(cache_entry.xp) == cache_expected and bool(cache_entry.paid) and int(cache_entry.record) > 0
		and int(shards.model.dropped_total) - cache_dropped == cache_expected,
		"Memory Cache: 50%% of the FULL requirement (%d), frozen and deposited as ONE physical bundle" % cache_expected)
	var cache_collected: int = await collect_bundle(arena, cache_entry.point)
	check(cache_collected == cache_expected and shards.model.is_conserved(),
		"the cache bundle is collected physically exactly once (%d)" % cache_collected)
	state.insight.set_rank(state.insight.get_rank() + 1)
	if not require(InsightQuestDriver.reach(arena, &"echo_shrine", root).is_empty(), "the shrine is reached at Insight 3"):
		return
	var shrine_expected := maxi(1, ceili(float(state.xp_required(state.level))))
	var level_before := state.level
	var pending_before := state.pending_level_ups
	var shrine_dropped := int(shards.model.dropped_total)
	if not require(InsightQuestDriver.claim(arena, &"echo_shrine", root), "the shrine is claimed for real"):
		return
	var shrine_entry: Dictionary = quest.get_reward(&"echo_shrine")
	check(int(shrine_entry.xp) == shrine_expected and state.level == level_before
		and state.pending_level_ups == pending_before and int(shards.model.dropped_total) - shrine_dropped == shrine_expected,
		"Echo Shrine: 100%% as ONE Shard bundle INSTEAD of the old guaranteed bonus level")
	var shrine_collected: int = await collect_bundle(arena, shrine_entry.point)
	check(shrine_collected == shrine_expected and shards.model.is_conserved(),
		"the shrine bundle is collected physically exactly once (%d)" % shrine_collected)
	var dropped_all := int(shards.model.dropped_total)
	check(int(arena.discovery.pay_owed_rewards()) == 0 and quest.owed_rewards().is_empty()
		and int(shards.model.dropped_total) == dropped_all, "no reward is ever re-reserved or deposited twice")
	check(InsightQuestDriver.reach(arena, &"thirsting_saint", root).is_empty() and quest.has_placement(&"thirsting_saint"),
		"the Mirrored Oasis is revealed after the shrine")
	check(not bool(arena.bosses.is_optional_event_active()), "the Saint is never summoned without the voluntary choice")
	check(state.insight.get_rank() == 3 and not state.insight.grant_rank(InsightState.SOURCE_OASIS), "rank 3 is the cap")
	await resolve_ordinary(arena)
	paused = false
	done("rank_gates")


func _test_surface_only() -> void:
	var arena: Node = await new_arena()
	if not composed(arena):
		return
	var state: RunState = arena.run_state
	var field: Node = arena.discovery.field
	state.insight.set_rank(2)
	if not require(InsightQuestDriver.reach(arena, &"memory_cache", root).is_empty(), "the cache is reached"):
		return
	var points: Dictionary = field.placements.duplicate()
	field.ensure_sites()
	check(field.sites.has(&"memory_cache") and field.sites.has(&"trace_1"), "surface shows the cache and the investigated traces")
	arena.discovery.set_area_context(&"cistern", Rect2(Vector2(-20, -20), Vector2(40, 40)))
	field.ensure_sites()
	check(field.sites.is_empty() and field.get_point(&"memory_cache") == null and field.nearest() == &""
		and field.reserved_points().is_empty(), "below ground: no station, marker, prompt or target")
	var objective: Variant = arena.discovery.objective()
	check(objective is Dictionary and String((objective as Dictionary).get("msg", "")) == "Insight quest: continues on the surface",
		"below ground the objective only says it continues on the surface")
	check(not bool(arena.discovery.try_interaction(&"memory_cache")), "nothing can be examined below ground")
	arena.discovery.set_area_context(&"surface", Rect2())
	field.ensure_sites()
	check(field.placements == points and field.sites.has(&"memory_cache"), "returning restores the actual progress once (same points)")
	paused = false
	done("surface_only")


func _test_timed_survival_excluded() -> void:
	var arena: Node = await new_arena(MODE_SURVIVAL)
	if not composed(arena):
		return
	var state: RunState = arena.run_state
	state.insight.set_rank(3)
	paused = true
	for index in range(30):
		arena.advance_frame(STEP)
	check(state.insight.quest.placements().is_empty() and arena.discovery.field.sites.is_empty()
		and arena.discovery.objective() == null, "Timed Survival: no quest station, no objective")
	check(is_zero_approx(state.insight.quest.timing_clock()) and int(state.insight.quest.timer_snapshot(&"trace_1").rolls) == 0,
		"Timed Survival: the Insight clock never runs and nothing is rolled")
	var context: Dictionary = arena.oasis._live_context()
	# CHANGED CONTRACT (shared progression): Sharpened Sight is removed in every mode,
	# so the Oasis context no longer carries an Insight permission at all.
	check(not context.has("insight_allowed") and not arena.oasis.rewards.rules.option_ids().has(&"sharpened_sight"),
		"Timed Survival: no Sharpened Sight (removed everywhere)")
	check(not bool(arena.reward_chests.insight_offers_enabled), "Timed Survival: chests never advertise Insight")
	check(arena.player.upgrades.check_insight_offer(INSIGHT_CARD, QUALIFYING) == UpgradeState.REASON_MODE_EXCLUDED,
		"Timed Survival: even a qualifying context is mode-excluded")
	paused = false
	done("timed")


func _test_restart_resets() -> void:
	var arena: Node = await new_arena()
	if not composed(arena):
		return
	arena.run_state.insight.set_rank(1)
	for index in range(12):
		arena.advance_frame(STEP)
	var fresh: Node = await new_arena()
	if not composed(fresh):
		return
	check(fresh != arena and fresh.run_state.insight.get_rank() == 0 and fresh.run_state.insight.quest.placements().is_empty()
		and fresh.run_state.insight.quest.next_station() == &"trace_1" and fresh.level_ups.rerolls_left == 3,
		"a new run resets Insight, the quest and the reroll budget")
	paused = false
	done("restart")


func _test_hud_and_languages() -> void:
	var arena: Node = await new_arena()
	if not composed(arena):
		return
	# CHANGED CONTRACT (shared progression): the gated fixture path instead of the
	# retired Oasis grant source.
	arena.run_state.insight.set_rank(1)
	paused = true
	for index in range(12):
		arena.advance_frame(STEP)
	arena.refresh_hud()
	var text: String = arena.hud.character_label.text
	check(text.contains("Dune Sight: 1 / 3") and text.split("\n").size() <= 6, "the HUD shows the separate rank and ONE short quest line")
	for locale in ["de", "pl", "en"]:
		gl.set_locale_now(locale)
		arena.refresh_hud()
		var rendered: String = arena.hud.character_label.text
		check(not rendered.contains("{") and not rendered.contains("[Cross]"), "%s: objective placeholders resolved" % locale)
	paused = false
	done("hud")


# ------------------------------------------------- real scheduled boss chest --

func _test_real_scheduled_boss_chest() -> void:
	# Genuine scheduled Endless boss kill -> physical chest -> real E key ->
	# real menu buttons. No ledger shortcut: the chest is the one the kill
	# reserved, placed by the controller's own search.
	var arena: Node = await new_arena()
	if not composed(arena):
		return
	var state: RunState = arena.run_state
	var lu: Node = arena.level_ups
	var menu: Node = arena.upgrade_menu
	var chests: Node = arena.reward_chests
	var upgrades: UpgradeState = arena.player.upgrades
	var boss := await spawn_scheduled_boss(arena)
	if not require(boss != null and boss.can_take_damage(), "a real scheduled Endless boss emerged and is vulnerable"):
		return
	var kill_xp: int = boss.get_xp_reward()
	var death: Vector3 = boss.global_position
	var level_at_kill := state.level
	var total_at_kill := state.total_xp
	var pending_at_kill := state.pending_level_ups
	var dropped_at_kill := int(arena.shards.model.dropped_total)
	boss.take_hit(float(boss.health) + 1.0)
	check(bool(boss.is_dead) and int(arena.boss_kills) == 1, "the genuine kill is accepted once")
	var key := "boss:%d" % boss.get_instance_id()
	var chest := chest_by_key(arena, key)
	if not require(chest > 0, "the real kill reserved its boss chest"):
		return
	var owed: Dictionary = chests.model.reward_of(chest)
	check(int(owed.get("levels", 0)) == 1 and int(owed.get("cures", 0)) == 1 and not bool(owed.get("cure_slot", true)),
		"the regular Endless boss chest owes exactly 1 bonus level + its existing Cure (%s)" % str(owed))
	# CHANGED CONTRACT (shared progression, docs/ARCHITECTURE.md "Shared progression") throughout this
	# section: the boss chest level is an ORDINARY (unqualified) bonus level;
	# Insight is the permanent shared node. Every other flow check is kept.
	check(chests.model.provenance_of(chest) == [{"source": &"boss_chest", "insight": false, "count": 1}],
		"its one level carries the boss_chest provenance, unqualified")
	check(state.level == level_at_kill and state.pending_level_ups == pending_at_kill and state.total_xp == total_at_kill
		and int(arena.shards.model.dropped_total) - dropped_at_kill == kill_xp,
		"the kill pays no level/XP directly: its XP is the boss's collectible shard")
	# Replays reserve and drop nothing more.
	arena.on_enemy_defeated(boss)
	arena.on_enemy_defeated.call_deferred(boss)
	await frames(1)
	check(int(arena.boss_kills) == 1 and int(chests.model.reserved_count) == 1
		and int(arena.shards.model.dropped_total) - dropped_at_kill == kill_xp,
		"replayed and deferred defeat callbacks reserve and drop nothing more")
	check(int(chests.request_chest({"key": key, "origin": death, "reward": {"levels": 1,
		"level_source": &"boss_chest", "insight_eligible": true}})) == 0, "the defeat's reservation key is spent")
	# Collect the boss shard physically first (its XP levels are ordinary).
	var collected := int(arena.shards.model.collected_total)
	var shard_heads: Array = await collect_heads(arena, death)
	check(int(arena.shards.model.collected_total) - collected >= kill_xp, "the boss shard pays its kill XP on collection")
	var shard_ok := true
	for head: Array in shard_heads:
		if head != ["xp", false, false]:
			shard_ok = false
	check(shard_ok and state.qualifying_choices() == 0, "collected kill-XP levels are unqualified, without Insight (%s)" % str(shard_heads))
	# Real placement, label.
	place_pending(arena)
	var point: Variant = chests.get_chest_point(chest)
	if not require(point is Vector3 and chest_state(arena, chest) == RewardChestModel.State.READY,
			"the boss chest was physically placed by the real search"):
		return
	arena.player.global_position = (point as Vector3) + Vector3(0.0, 0.0, 1.2)
	root.gui_release_focus()
	await frames(2)
	await drain_heads(arena)
	var label := (chests.get_chest_node(chest) as Node3D).get_node_or_null("Hint") as Label3D
	check(label != null and label.visible and label.text.contains("Bonus level") and label.text.contains("Cure")
		and not label.text.contains("Insight"), "the chest label lists the level and the Cure, no Insight line")
	# Mixed queue: one collected-XP level (test tool: the production add_xp
	# path, no frame in between), then the real E key opens the chest.
	var level_before := state.level
	var total_before := state.total_xp
	var cures_before := state.cures
	var serial_xp := state.choice_serial()
	var xp_part := state.xp_required(state.level) - state.xp
	state.add_xp(xp_part)
	var earned := maxi(1, state.xp_required(state.level) - state.xp)
	if not require(int(arena.flow_state) == FLOW_PLAYING, "PLAYING before the real interaction"):
		return
	await tap_key(KEY_E)
	if not require(chest_state(arena, chest) == RewardChestModel.State.OPENED, "the real E key opened the boss chest"):
		return
	check(state.level == level_before + 2 and state.total_xp == total_before + xp_part + earned
		and state.cures == cures_before + 1, "XP/level accounting: +1 XP level, +1 chest level (+%d XP), +1 stored Cure" % earned)
	check(state.choice_queue() == [{"source": "xp", "insight": false, "count": 1},
		{"source": "boss_chest", "insight": false, "count": 1}], "the queue: XP first, then ONE ordinary boss choice (%s)"
		% str(state.choice_queue()))
	check(not chests.try_open() and state.pending_level_ups == 2 and state.cures == cures_before + 1,
		"exact-once reopening guard: the opened chest pays nothing again")
	RevealFixture.settle(arena)
	await frames(3)
	if not require(int(arena.flow_state) == FLOW_UPGRADE and not lu.current_offer.is_empty(), "the real upgrade menu opened"):
		return
	# Head 1: the XP choice (never Insight, no chest line).
	check(head_view(arena) == ["xp", false, false] and not String(menu.get_header_text()).contains("+1 Insight"),
		"the XP head offers no Insight card and no chest line")
	var stale_callback: Callable = menu.get_card_callback(0)
	var xp_version: int = lu.offer_version
	if not require(await press_card(arena, first_ordinary(lu.current_offer)), "the XP head is chosen through a real card button"):
		return
	# Head 2: the boss chest choice.
	check(String(lu.offer_context.get("source", "")) == "boss_chest" and not bool(lu.offer_context.get("insight", true))
		and int(lu.offer_context.get("serial", -1)) == serial_xp + 1 and int(lu.offer_version) > xp_version,
		"the head changes to the (unqualified) boss choice with a new offer identity")
	check(not String(menu.get_header_text()).contains("+1 Insight") and not lu.current_offer.has(INSIGHT_CARD),
		"no Insight chest line and no Insight card")
	var stale_refused: int = menu.rejected_stale
	stale_callback.call()
	check(int(menu.rejected_stale) == stale_refused + 1 and state.pending_level_ups == 1,
		"a card callback of the old XP offer version is refused")
	# Three shared rerolls through the real footer button.
	var serial := int(lu.offer_context.get("serial", -1))
	var kept := true
	var at_most_one := true
	for attempt in range(3):
		if not await press_reroll(arena):
			kept = false
		if int(lu.offer_context.get("serial", -2)) != serial or bool(lu.offer_context.get("insight", true)) \
				or String(lu.offer_context.get("source", "")) != "boss_chest":
			kept = false
		var cards := 0
		for id: StringName in lu.current_offer:
			if not upgrades.is_offer_eligible(id, lu.offer_context):
				kept = false
			if id == INSIGHT_CARD:
				cards += 1
		if cards > 1 or lu.current_offer.size() > 3:
			at_most_one = false
	check(kept and int(lu.rerolls_used) == 3 and int(lu.rerolls_left) == 0,
		"three shared rerolls keep the boss source, serial and the (closed) Insight filter")
	check(at_most_one and not lu.current_offer.has(INSIGHT_CARD), "rerolls never add an Insight card")
	check(not bool(menu.is_reroll_available()) and String(menu.get_header_text()).contains("No free rerolls left"),
		"the shared budget is spent (button disabled, reason shown)")
	# The selection: the real card button, exactly one choice consumed.
	var rank_before := state.insight.get_rank()
	var ranks_before := upgrades.get_total_ranks()
	check(await press_card(arena, first_ordinary(lu.current_offer)), "an ordinary card is chosen through the real menu")
	check(state.insight.get_rank() == rank_before and upgrades.get_total_ranks() == ranks_before + 1,
		"the ordinary card used the boss choice (the rank never moves in a run)")
	await frames(2)
	check(state.pending_level_ups == 0 and state.qualifying_choices() == 0 and int(arena.flow_state) == FLOW_PLAYING,
		"exactly the queued choices were consumed; play resumes")
	check(not chests.try_open() and chest_by_key(arena, key) in [0, chest], "the boss chest never reopens")
	# A SECOND real boss chest with a maxed build: Mastery + Insight, the
	# shared budget already spent (rerolls are per run, not per chest).
	max_build(upgrades)
	if not require(upgrades.is_build_complete(), "a maxed five-skill build"):
		return
	var second := await spawn_scheduled_boss(arena)
	if not require(second != null and second.can_take_damage(), "a second real scheduled boss"):
		return
	var second_death: Vector3 = second.global_position
	second.take_hit(float(second.health) + 1.0)
	var second_chest := chest_by_key(arena, "boss:%d" % second.get_instance_id())
	if not require(second_chest > 0, "the second kill reserved its own chest"):
		return
	check(chests.model.provenance_of(second_chest) == [{"source": &"boss_chest", "insight": false, "count": 1}],
		"every regular boss chest carries the same ordinary level")
	await collect_heads(arena, second_death)
	place_pending(arena)
	if not require(chests.get_chest_point(second_chest) is Vector3, "the second chest was placed"):
		return
	var rank_second := state.insight.get_rank()
	var opened_second: Dictionary = await open_with_key(arena, second_chest)
	if not require(bool(opened_second.get("opened", false)), "the real E key opened the second boss chest"):
		return
	await frames(3)
	if not require(int(arena.flow_state) == FLOW_UPGRADE and head_view(arena)[0] == "boss_chest",
			"the second boss chest opened its choice"):
		return
	check(lu.current_offer == [MASTERY], "MAX LEVEL boss choice: Mastery only, no Insight (%s)" % str(lu.current_offer))
	check(StringName(lu.reroll_block_reason()) == &"exhausted" and not bool(menu.is_reroll_available()),
		"the budget spent on the first chest stays spent")
	check(await press_card(arena, MASTERY), "Mastery is chosen through the real menu")
	check(state.insight.get_rank() == rank_second and upgrades.get_selected_count() == 5 and upgrades.is_eligible(MASTERY)
		and state.pending_level_ups == 0, "no Insight from the boss chest; no sixth skill; Mastery stays unlocked")
	var dropped_before: int = arena.shards.model.dropped_total
	var kills_before: int = arena.kill_count
	var victim: Node3D = arena.director.spawn_definition(load("res://data/enemies/walker.tres") as EnemyDefinition,
		{"xp_reward": 3}, arena.player.global_position + Vector3(8, 0, 8))
	if require(victim != null, "post-second-boss XP probe spawned"):
		victim.set_physics_process(false)
		victim.call("take_hit", float(victim.health) + 1.0)
		check(arena.kill_count == kills_before + 1 and arena.shards.model.dropped_total == dropped_before + 3,
			"resolving the second real boss chest does not disable XP drops")
	await resolve_ordinary(arena)
	paused = false
	done("scheduled_boss")


# ---------------------------------------------- full genuine Cistern clear --

func _test_full_cistern_completion() -> void:
	var arena: Node = await new_arena()
	if not composed(arena):
		return
	var state: RunState = arena.run_state
	var lu: Node = arena.level_ups
	var chests: Node = arena.reward_chests
	var upgrades: UpgradeState = arena.player.upgrades
	var trial: Node = null
	for encounter: Node in arena.encounters:
		if encounter.get("wave_plan") is Array and encounter.get("reward_chest_id") != null:
			trial = encounter
	if not require(trial != null and (trial.wave_plan as Array).size() == 3,
			"the authored Cistern trial keeps its shipped three-wave plan (no shortened fixture plan)"):
		return
	var shipped_total := 0
	for wave: Array in trial.wave_plan:
		for recipe: Dictionary in wave:
			shipped_total += int(recipe.get("count", 0))
	arena.travel.debug_enabled = true
	if not require(bool(arena.travel.debug_travel_now(true)), "travel to the Cistern starts (test travel tool)"):
		return
	await frames(8)
	if not require(arena.get_area_id() == &"cistern", "the run arrived in the Cistern"):
		return
	# Every wave enemy dies through its own damage path and the Arena's real
	# kill pipeline; the trial counts only genuine `defeated` signals.
	paused = true
	for step in range(2400):
		if int(trial.phase) == TRIAL_COMPLETE or int(trial.phase) == TRIAL_ABORTED:
			break
		if int(arena.flow_state) != FLOW_PLAYING:
			paused = false
			await resolve_ordinary(arena)
			paused = true
			continue
		arena.advance_frame(0.25)
		if int(trial.phase) == TRIAL_WAVE:
			for enemy: Node in arena.enemies.get_children():
				kill_now(enemy)
	paused = false
	if not require(int(trial.phase) == TRIAL_COMPLETE, "the full shipped trial was cleared by genuine kills (phase %d)"
			% int(trial.phase)):
		return
	check(int(trial.wave) == 3 and int(trial.defeated) >= shipped_total,
		"all three waves were defeated (%d of %d)" % [int(trial.defeated), shipped_total])
	var chest := int(trial.reward_chest_id)
	check(int(trial.reward_claims) == 1 and chest > 0 and chest_by_key(arena, "encounter:cistern_trial_cleared") == chest,
		"the verified clear reserved its chest exactly once")
	# CHANGED CONTRACT (shared progression, docs/ARCHITECTURE.md "Shared progression"): the Cistern
	# chest owes level + Cure + the fixed trial currency claim; NO run Cure
	# slot and NO Insight-qualifying level (both are permanent shared nodes).
	var owed: Dictionary = chests.model.reward_of(chest)
	check(int(owed.get("levels", 0)) == 1 and int(owed.get("cures", 0)) == 1 and not bool(owed.get("cure_slot", true))
		and chests.model.provenance_of(chest) == [{"source": &"cistern_chest", "insight": false, "count": 1}]
		and chests.model.trial_claims_of(chest) == [{"trial": &"cistern_trial", "key": "encounter:cistern_trial_cleared"}],
		"the chest owes level + Cure + the trial claim; no slot, the level is ordinary")
	check(state.get_capacity() == 1 and not state.cistern_cure_slot_unlocked, "nothing of the chest is paid at the clear")
	var coins_at_clear: int = int(gp.get_wallet_view(&"gunslinger").coins)
	await resolve_ordinary(arena)
	place_pending(arena)
	if not require(chests.get_chest_point(chest) is Vector3, "the Cistern chest was physically placed in the room"):
		return
	var before: Dictionary = await open_with_key(arena, chest)
	if not require(bool(before.get("opened", false)), "the real E key opened the Cistern chest"):
		return
	check(state.get_capacity() == 1 and not state.cistern_cure_slot_unlocked
		and state.cures == mini(int(before.cures) + 1, state.get_capacity()),
		"no slot: the Cure follows the normal pouch rule (%d/%d)" % [state.cures, state.get_capacity()])
	check(state.level == int(before.level) + 1 and state.pending_level_ups == int(before.pending) + 1
		and state.qualifying_choices() == 0, "one bonus level queued as ONE ordinary choice")
	var run_receipt: Dictionary = gp.get_run_economy(arena.progress_run)
	check(int(gp.get_wallet_view(&"gunslinger").coins) >= coins_at_clear + 100 and int(chests.trial_claims_credited) == 1
		and int(run_receipt.trial_coins) == 100 and int(run_receipt.trial_points) == 2,
		"the genuine opening paid the fixed 100 Coins / 2 Skill Points once (run receipt)")
	check(not chests.try_open() and not state.unlock_cistern_cure_slot() and state.get_capacity() == 1,
		"no duplicate payout and no slot")
	await frames(3)
	if not require(int(arena.flow_state) == FLOW_UPGRADE, "the real upgrade menu opened"):
		return
	# Any collected-XP heads queued before it resolve first (ordinary).
	for attempt in range(8):
		if head_view(arena)[0] == "cistern_chest" or int(arena.flow_state) != FLOW_UPGRADE:
			break
		check(head_view(arena)[1] == false and head_view(arena)[2] == false, "an earlier XP head never offers Insight")
		await press_card(arena, first_ordinary(lu.current_offer))
	if not require(head_view(arena)[0] == "cistern_chest" and not bool(lu.offer_context.get("insight", true)),
			"the Cistern chest choice is an ordinary head"):
		return
	check(not String(arena.upgrade_menu.get_header_text()).contains("+1 Insight") and not lu.current_offer.has(INSIGHT_CARD),
		"no Insight line and no Insight card")
	var rank_before := state.insight.get_rank()
	var ranks_before := upgrades.get_total_ranks()
	check(await press_card(arena, first_ordinary(lu.current_offer)), "an ordinary card is chosen through the real menu")
	check(state.insight.get_rank() == rank_before and upgrades.get_total_ranks() == ranks_before + 1,
		"the ordinary card used the Cistern choice (the rank never moves in a run)")
	await resolve_ordinary(arena)
	check(state.qualifying_choices() == 0, "nothing qualifying remains")
	var reserved: int = chests.model.reserved_count
	var level_after := state.level
	root.gui_release_focus()
	await tap_key(KEY_E)
	check(int(chests.model.reserved_count) == reserved and int(trial.reward_claims) == 1 and state.level == level_after
		and state.get_capacity() == 1 and int(gp.get_run_economy(arena.progress_run).trial_coins) == 100,
		"another press, the pressure and the clear pay nothing more (no second currency claim)")
	paused = false
	done("cistern_completion")


# ------------------------------------- real producers: queue head changes --

func _test_mixed_sources_queue() -> void:
	var arena: Node = await new_arena(MODE_ENDLESS, 0, oasis_pool({&"fresh_insight": 100.0, &"sharpened_sight": 100.0,
		&"swift_sands": 100.0}))
	if not composed(arena):
		return
	var state: RunState = arena.run_state
	var quest: InsightQuestState = state.insight.quest
	var chests: Node = arena.reward_chests
	# 1. Oasis. CHANGED CONTRACT (shared progression): Sharpened Sight is removed; even
	#    a weight for it in (test) data never draws it and a stale claim is
	#    refused. The blessing claim queues NO choice; the XP choice already
	#    waiting stays an ordinary head.
	paused = true
	fill_bar_silently(state, 0)
	if not require(state.pending_level_ups == 1 and await open_oasis(arena), "a real oasis offer with an XP choice waiting"):
		return
	check(not arena.oasis.rewards.option_ids().has(&"sharpened_sight") and arena.oasis.rewards.option_ids().has(&"fresh_insight"),
		"the oasis shows Fresh Insight (Fresh Inspiration) but never Sharpened Sight")
	check(not claim_oasis(arena, &"sharpened_sight") and state.insight.get_rank() == 0 and state.pending_level_ups == 1
		and arena.oasis.rewards.has_offer(), "a stale Sharpened Sight claim is refused; nothing changes")
	check(claim_oasis(arena, &"swift_sands") and state.insight.get_rank() == 0 and state.pending_level_ups == 1,
		"a blessing claim: no rank, no queued choice")
	paused = false
	var heads: Array = await drain_heads(arena)
	check(heads == [["xp", false, false]], "the waiting XP head stays unqualified (%s)" % str(heads))
	# 2. Oasis again: Fresh Insight is an ORDINARY bonus level behind XP.
	paused = true
	await reset_oasis(arena)
	fill_bar_silently(state, 0)
	if not require(await open_oasis(arena), "a second real oasis offer"):
		paused = false
		return
	check(claim_oasis(arena, &"fresh_insight") and state.insight.get_rank() == 0, "Fresh Insight claimed (no rank)")
	paused = false
	heads = await drain_heads(arena)
	check(heads == [["xp", false, false], ["bonus", false, false]],
		"XP then the Fresh Insight bonus level: both unqualified, no Insight card (%s)" % str(heads))
	# The Lost Tracks need Insight 1: the gated fixture path (CHANGED CONTRACT:
	# no live grant source exists any more).
	state.insight.set_rank(1)
	# 3. Quest: the real Lost Tracks bundle, collected physically, gives
	#    ordinary XP heads only.
	var reached: String = InsightQuestDriver.reach(arena, &"trace_3", root)
	if not require(reached.is_empty() and InsightQuestDriver.claim(arena, &"trace_3", root),
			"the real quest claimed Lost Tracks " + reached):
		return
	var bundle: Dictionary = quest.get_reward(&"lost_tracks")
	check(bool(bundle.get("paid", false)) and int(bundle.get("record", 0)) > 0, "the Lost Tracks bundle exists as ONE Shard record")
	# Test tool: the bar 1 XP short of a level, so the collected bundle levels.
	fill_bar_silently(state, 1)
	heads = await collect_heads(arena, bundle.point)
	var quest_ok := not heads.is_empty()
	for head: Array in heads:
		if head != ["xp", false, false]:
			quest_ok = false
	check(quest_ok, "the collected quest bundle levels are ordinary XP heads (%s)" % str(heads))
	# 4. Saint: the real summon and kill reserve an UNQUALIFIED chest level.
	state.insight.set_rank(3)
	reached = InsightQuestDriver.reach(arena, &"thirsting_saint", root)
	if not require(reached.is_empty(), "the real quest revealed the Mirrored Oasis " + reached):
		return
	arena.discovery.field.ensure_sites()
	var mirror: Variant = arena.discovery.field.get_point(&"thirsting_saint")
	if not require(mirror is Vector3, "the mirror is placed"):
		return
	arena.player.global_position = (mirror as Vector3) + Vector3(0.0, 0.0, 1.4)
	arena.discovery.field.mark_discontinuity()
	root.gui_release_focus()
	if not require(bool(arena.discovery.try_interaction(&"thirsting_saint")), "the real mirror interaction opens"):
		return
	await frames(3)
	arena.discovery.choose(arena.discovery.model.token, InsightDiscoveryModel.ACCEPT)
	await frames(3)
	if not require(bool(arena.bosses.is_optional_event_active()), "the voluntary summon began"):
		return
	arena.bosses.advance(10.0, arena.elapsed_time)
	var saint: Node = arena.bosses.get_boss()
	if not require(is_instance_valid(saint), "the Saint rose"):
		return
	kill(saint)
	await frames(1)
	var saint_chest := chest_by_source(arena, &"optional_boss")
	if not require(saint_chest > 0, "the real Saint kill reserved its chest"):
		return
	check(chests.model.provenance_of(saint_chest) == [{"source": &"saint_chest", "insight": false, "count": 1}],
		"the Saint chest level is explicitly unqualified")
	await drain_heads(arena)
	place_pending(arena)
	if not require(chests.get_chest_point(saint_chest) is Vector3, "the Saint chest was placed"):
		return
	var saint_open: Dictionary = await open_with_key(arena, saint_chest, true)
	if not require(bool(saint_open.get("opened", false)), "the real E key opened the Saint chest"):
		return
	check(state.qualifying_choices() == 0, "nothing queued by XP/Oasis/quest/Saint ever qualifies")
	await frames(3)
	heads = await drain_heads(arena)
	check(heads == [["xp", false, false], ["saint_chest", false, false]],
		"XP then the Saint chest: both unqualified heads (%s)" % str(heads))
	paused = false
	done("mixed_sources")


# ------------------------------------------- directional progress (arena) --

func _test_directional_arena() -> void:
	var arena: Node = await new_arena()
	if not composed(arena):
		return
	var state: RunState = arena.run_state
	var quest: InsightQuestState = state.insight.quest
	var field: Node = arena.discovery.field
	# Insight 3 EARLY: all three ranks before the first trace (CHANGED
	# CONTRACT, shared progression: the gated fixture path stands in for the permanent
	# rank a shared Insight 3 binds at run start).
	state.insight.set_rank(3)
	paused = true
	# INSIGHT TIMING (updated fixture): the first trace's guaranteed time
	# passes through the real Insight tick.
	InsightQuestDriver.elapse_wait(arena, &"trace_1")
	for index in range(16):
		arena.advance_frame(STEP)
	check(quest.has_placement(&"trace_1") and not quest.has_placement(&"trace_2") and not quest.has_placement(&"trace_3")
		and not quest.has_placement(&"memory_cache") and not quest.has_placement(&"echo_shrine")
		and not quest.has_placement(&"thirsting_saint") and field.get_point(&"memory_cache") == null
		and field.get_point(&"echo_shrine") == null, "Insight 3 early: only the first trace exists; no station is skipped")
	paused = false
	if not require(InsightQuestDriver.claim(arena, &"trace_1", root), "trace 1 claimed through the real interaction"):
		return
	await frames(2)
	paused = true
	for index in range(12):
		arena.advance_frame(STEP)
	if not require(quest.segment_state() == InsightQuestState.Segment.WALKING, "the heading froze"):
		paused = false
		return
	var segment: Dictionary = quest.segment()
	var heading: Vector2 = segment.heading
	var from2: Vector2 = segment.from
	var dir := Vector3(heading.x, 0.0, heading.y)
	var side := Vector3(-heading.y, 0.0, heading.x)
	var start := Vector3(from2.x, arena.player.global_position.y, from2.y)
	arena.player.global_position = start
	field.mark_discontinuity()
	arena.advance_frame(STEP)
	# Waiting.
	for index in range(180):
		arena.advance_frame(STEP)
	check(is_zero_approx(quest.segment_progress()), "waiting adds nothing")
	# Back-and-forth: only the farthest NET point counts.
	var here := start
	for loop in range(10):
		here = walk_arena(arena, here, start + dir * 4.0)
		here = walk_arena(arena, here, start)
	check(absf(quest.segment_progress() - 4.0) < 0.3 and quest.segment_state() == InsightQuestState.Segment.WALKING,
		"back-and-forth counts only the farthest net point (%.2f)" % quest.segment_progress())
	# Circling ahead of the frontier adds no accumulated distance.
	for index in range(240):
		var angle := TAU * float(index) / 120.0
		arena.player.global_position = start + dir * 3.0 + Vector3(cos(angle), 0.0, sin(angle))
		arena.advance_frame(STEP)
	check(quest.segment_progress() < 4.5, "circling does not walk the trail (%.2f)" % quest.segment_progress())
	# Walk on to 7 m, then teleport ahead: nothing counts.
	arena.player.global_position = start + dir * 4.0
	field.mark_discontinuity()
	arena.advance_frame(STEP)
	here = walk_arena(arena, start + dir * 4.0, start + dir * 7.0)
	var walked := quest.segment_progress()
	check(absf(walked - 7.0) < 0.3, "walking along the heading counts (%.2f)" % walked)
	arena.player.global_position = start + dir * 11.9
	arena.advance_frame(STEP)
	arena.advance_frame(STEP)
	check(absf(quest.segment_progress() - walked) < 0.01 and quest.segment_state() == InsightQuestState.Segment.WALKING,
		"a teleport ahead adds nothing")
	# Travel: the Cistern round trip adds nothing (no sampling below ground,
	# every arrival is a discontinuity). The trial is aborted by invalid
	# authoring data (test tool, no reward) so the return opens.
	var trial: Node = null
	for encounter: Node in arena.encounters:
		if encounter.get("wave_plan") is Array and encounter.get("reward_chest_id") != null:
			trial = encounter
	if not require(trial != null, "the Cistern trial encounter exists"):
		paused = false
		return
	trial.wave_plan = [[{"id": "no_such_enemy_file", "count": 1}]]
	arena.player.global_position = start + dir * 7.0
	field.mark_discontinuity()
	arena.advance_frame(STEP)
	paused = false
	arena.travel.debug_enabled = true
	if not require(bool(arena.travel.debug_travel_now(true)), "travel to the Cistern"):
		return
	await frames(8)
	paused = true
	for index in range(30):
		arena.advance_frame(0.1)
	check(arena.get_area_id() == &"cistern" and int(trial.phase) == TRIAL_ABORTED and field.sites.is_empty()
		and absf(quest.segment_progress() - walked) < 0.01, "below ground nothing samples or shows")
	paused = false
	if not require(bool(arena.travel.debug_travel_now(true)), "travel back to the surface"):
		return
	await frames(8)
	paused = true
	arena.advance_frame(STEP)
	arena.advance_frame(STEP)
	check(arena.get_area_id() == &"surface" and absf(quest.segment_progress() - walked) < 0.01
		and quest.segment_state() == InsightQuestState.Segment.WALKING, "the travel arrival adds nothing; progress is kept")
	# A legitimate detour around a real obstacle (world layer 1) on the line.
	var obstacle := StaticBody3D.new()
	obstacle.collision_layer = 1
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(1.4, 2.0, 1.4)
	shape.shape = box
	obstacle.add_child(shape)
	arena.add_child(obstacle)
	obstacle.global_position = start + dir * 9.5 + Vector3(0.0, 1.0, 0.0)
	arena.player.global_position = start + dir * 7.0
	field.mark_discontinuity()
	arena.advance_frame(STEP)
	here = walk_arena(arena, start + dir * 7.0, start + dir * 8.0 + side * 2.5)
	here = walk_arena(arena, here, start + dir * 11.0 + side * 2.5)
	here = walk_arena(arena, here, start + dir * 12.0)
	here = walk_arena(arena, here, start + dir * 13.0)
	check(quest.segment_state() == InsightQuestState.Segment.ARRIVED,
		"a detour around an obstacle inside the corridor still arrives (%.2f)" % quest.segment_progress())
	for index in range(16):
		arena.advance_frame(STEP)
	var second: Variant = quest.get_placement(&"trace_2")
	check(second is Vector3 and flat(second, obstacle.global_position) > 1.5, "the next trace is placed clear of the obstacle")
	check(not quest.has_placement(&"trace_3") and not quest.has_placement(&"memory_cache"),
		"rank 3 still walks the sequence one station at a time")
	arena.remove_child(obstacle)
	obstacle.queue_free()
	paused = false
	done("directional_arena")


# ---------------------------------------------------------- insight timing --

# Upper bound of real ticks for a placement/heading search (a failed bounded
# cycle waits the rules' retry_seconds of active play before the next one).
const PLACEMENT_TICKS := 200


func timing_rules(first: EncounterTimingPolicy) -> InsightQuestRules:
	# A TEST-ONLY copy of the shipped rules with another first-trace policy
	# (the shared resource is never edited).
	var rules: InsightQuestRules = (load("res://data/insight/insight_quest_rules.tres") as InsightQuestRules).sanitized()
	rules.first_trace_timing = first
	return rules


func timer_value(quest: InsightQuestState, station: StringName, key: String) -> Variant:
	return quest.timer_snapshot(station).get(key, null)


func insight_frames(arena: Node, count: int, until: StringName = &"") -> bool:
	# Real Insight ticks through the Arena's per-frame seam
	# (DiscoveryController.advance) without the other run systems (no shard
	# pickup can open a modal). True once `until` is placed.
	var quest: InsightQuestState = arena.run_state.insight.quest
	for index in range(count):
		if until != &"" and quest.has_placement(until):
			return true
		arena.discovery.advance(STEP)
	return until != &"" and quest.has_placement(until)


func freeze_and_arrive(arena: Node) -> bool:
	# The field freezes the open segment's heading on real ticks; the walk
	# itself is skipped (covered by the trail sections).
	var quest: InsightQuestState = arena.run_state.insight.quest
	for index in range(PLACEMENT_TICKS):
		if quest.segment_state() == InsightQuestState.Segment.WALKING:
			return quest.debug_arrive()
		arena.discovery.advance(STEP)
	return false


func _test_timing_policy() -> void:
	var shipped: InsightQuestRules = load("res://data/insight/insight_quest_rules.tres")
	var first: EncounterTimingPolicy = shipped.first_trace_timing
	if not require(first != null and shipped.cache_timing != null and shipped.shrine_timing != null
			and shipped.mirror_timing != null, "the shipped rules carry the four timing policies"):
		return
	check(first.kind == EncounterTimingPolicy.Kind.ODDS and is_equal_approx(first.earliest_seconds, 120.0)
		and is_equal_approx(first.roll_interval_seconds, 30.0) and is_equal_approx(first.base_chance, 0.30)
		and is_equal_approx(first.chance_step, 0.15) and is_equal_approx(first.guarantee_seconds, 240.0),
		"first trace: odds from 120 s, every 30 s, 30 %% +15 points, guaranteed at 240 s")
	check(shipped.cache_timing.is_deterministic() and is_equal_approx(shipped.cache_timing.earliest_seconds, 45.0)
		and shipped.shrine_timing.is_deterministic() and is_equal_approx(shipped.shrine_timing.earliest_seconds, 60.0)
		and shipped.mirror_timing.is_deterministic() and is_equal_approx(shipped.mirror_timing.earliest_seconds, 90.0),
		"cache 45 s, shrine 60 s, mirror 90 s: deterministic due times")
	var chances: Array = []
	for failures in range(6):
		chances.append(first.chance_after(failures))
	check(is_equal_approx(chances[0], 0.30) and is_equal_approx(chances[1], 0.45) and is_equal_approx(chances[2], 0.60)
		and is_equal_approx(chances[3], 0.75) and is_equal_approx(chances[4], 0.90) and is_equal_approx(chances[5], 1.0),
		"each failed roll adds 15 percentage points, capped at 100 %% (%s)" % str(chances))
	var defaults := InsightQuestRules.new().sanitized()
	check(is_equal_approx(defaults.timing_for(&"trace_1").guarantee_seconds, 240.0)
		and is_equal_approx(defaults.timing_for(&"thirsting_saint").earliest_seconds, 90.0)
		and defaults.timing_for(&"trace_2") == null and defaults.timing_for(&"trace_3") == null,
		"code defaults equal the shipped data; the walked traces have no timer")
	# Sanitizing.
	var broken := EncounterTimingPolicy.new()
	broken.kind = EncounterTimingPolicy.Kind.ODDS
	broken.earliest_seconds = NAN
	broken.roll_interval_seconds = -5.0
	broken.base_chance = 4.0
	broken.guarantee_seconds = INF
	var clean := broken.sanitized()
	check(is_zero_approx(clean.earliest_seconds) and clean.roll_interval_seconds >= 1.0 and clean.base_chance <= 1.0
		and clean.guarantee_seconds == -1.0 and not clean.has_guarantee(), "malformed policy values fall back to safe ones")
	check(is_equal_approx(EncounterTimingPolicy.odds(200.0, 30.0, 0.3, 0.1, 100.0).guarantee_seconds, 200.0),
		"a guarantee earlier than the earliest time is raised to it")
	# The shared resource is never written: a timer works on its own copy.
	var shared_before := [first.earliest_seconds, first.base_chance, first.guarantee_seconds, first.roll_interval_seconds]
	var probe := EncounterTimer.new(first, 5)
	probe.tick(300.0, true, false)
	check(probe.policy != first and probe.is_pending()
		and [first.earliest_seconds, first.base_chance, first.guarantee_seconds, first.roll_interval_seconds] == shared_before,
		"a timer runs on a sanitized copy; the shared policy holds no run state")
	# Exact roll times (a policy that never wins keeps the cadence visible).
	var never := EncounterTimingPolicy.odds(120.0, 30.0, 0.0, 0.0, 240.0)
	var cadence := EncounterTimer.new(never, 11)
	var roll_times: Array = []
	var seen := 0
	for second in range(260):
		cadence.tick(1.0, true, false)
		if cadence.rolls != seen:
			roll_times.append(cadence.elapsed())
			seen = cadence.rolls
	check(roll_times == [120.0, 150.0, 180.0, 210.0], "rolls at exactly 120/150/180/210 s (%s)" % str(roll_times))
	check(cadence.is_pending() and cadence.guaranteed and cadence.rolls == 4 and cadence.failures() == 4,
		"the 240 s guarantee accepts without a fifth roll")
	var edge := EncounterTimer.new(never, 1)
	edge.tick(119.9, true, false)
	var before_edge := edge.rolls
	edge.tick(0.1, true, false)
	check(before_edge == 0 and edge.rolls == 1, "nothing at 119.9 s, the first roll at 120 s")
	# Odds over fixed seeds (deterministic): 30 % then 45 %.
	var first_hits := 0
	var second_hits := 0
	var second_trials := 0
	for seed_value in range(1, 2001):
		var timer := EncounterTimer.new(first, seed_value)
		timer.tick(120.0, true, false)
		if timer.is_pending():
			first_hits += 1
			continue
		timer.tick(30.0, true, false)
		second_trials += 1
		if timer.is_pending():
			second_hits += 1
	var first_rate := float(first_hits) / 2000.0
	var second_rate := float(second_hits) / float(maxi(1, second_trials))
	check(first_rate > 0.26 and first_rate < 0.34, "the first roll wins about 30 %% (%.3f over 2000 seeds)" % first_rate)
	check(second_rate > 0.40 and second_rate < 0.50, "after one failure about 45 %% (%.3f)" % second_rate)
	var twin_a := EncounterTimer.new(first, 77)
	var twin_b := EncounterTimer.new(first, 77)
	for step in range(20):
		twin_a.tick(15.0, true, false)
		twin_b.tick(15.0, true, false)
	check(twin_a.to_snapshot() == twin_b.to_snapshot(), "the same seed replays the same outcome")
	# Isolated stream: the global RNG is untouched by any roll.
	seed(4242)
	var expected := randi()
	seed(4242)
	for seed_value in range(50):
		var isolated := EncounterTimer.new(first, seed_value)
		isolated.tick(120.0, true, false)
		isolated.tick(30.0, true, false)
	check(randi() == expected, "rolling never reads or advances the global random stream")
	randomize()
	# One roll per tick: no missed-slot burst.
	var long := EncounterTimer.new(EncounterTimingPolicy.odds(120.0, 30.0, 0.0, 0.0, -1.0), 3)
	long.tick(1000.0, true, false)
	check(long.rolls == 1 and long.is_waiting(), "one 1000 s frame rolls ONCE (no catch-up of missed slots)")
	long.tick(29.0, true, false)
	var mid_rolls := long.rolls
	long.tick(1.0, true, false)
	check(mid_rolls == 1 and long.rolls == 2, "the next roll waits a full eligible interval")
	# Late eligibility.
	var late := EncounterTimer.new(never, 4)
	late.tick(230.0, false, false)
	check(late.rolls == 0 and late.is_waiting(), "ineligible time rolls nothing")
	late.tick(0.0, true, false)
	check(late.rolls == 1, "a late eligibility rolls once, never the missed 120/150/180/210 s slots")
	late.tick(10.0, true, false)
	check(late.is_pending() and late.guaranteed and late.rolls == 1, "the 240 s guarantee follows without another roll")
	var later := EncounterTimer.new(never, 4)
	later.tick(300.0, false, false)
	later.tick(0.0, true, false)
	check(later.is_pending() and later.guaranteed and later.rolls == 0, "eligible only after 240 s: guaranteed at once, no roll")
	# Blocked: no roll and no RNG, not even past the guarantee.
	var held := EncounterTimer.new(first, 9)
	var fresh_state := held.rng_state()
	held.tick(130.0, true, true)
	held.tick(200.0, true, true)
	check(held.rolls == 0 and held.rng_state() == fresh_state and held.is_waiting() and held.blocked_ticks == 2,
		"blocked time: no roll and the stream never advances")
	held.tick(0.0, true, false)
	check(held.is_pending() and held.guaranteed and held.rolls == 0 and held.rng_state() == fresh_state,
		"the blocker cleared after 240 s: guaranteed without a roll")
	# Deterministic due time, pending survival, consume once.
	var due := EncounterTimer.new(EncounterTimingPolicy.due_time(45.0), 2)
	var due_state := due.rng_state()
	due.tick(44.9, true, false)
	var waited := due.is_waiting()
	due.tick(0.1, true, true)
	var blocked_at_due := due.is_waiting()
	due.tick(0.0, true, false)
	check(waited and blocked_at_due and due.is_pending() and due.rolls == 0 and due.rng_state() == due_state,
		"due time: not at 44.9 s, held by a blocker at 45 s, accepted once unblocked, never random")
	due.tick(100.0, false, true)
	check(due.is_pending() and is_zero_approx(due.seconds_until_certain()), "an accepted chance survives ineligibility and blockers")
	check(due.consume() and not due.consume() and due.is_consumed() and due.consume_refusals == 1,
		"consume() succeeds exactly once")
	check(not EncounterTimer.new(never, 1).consume(), "nothing can be consumed before acceptance")
	# Snapshot.
	var mid := EncounterTimer.new(never, 21)
	mid.tick(160.0, true, false)
	mid.tick(10.0, true, false)
	var copy := EncounterTimer.new(never, 999)
	check(copy.restore_snapshot(mid.to_snapshot()) and copy.to_snapshot() == mid.to_snapshot(), "a timer snapshot round-trips")
	mid.tick(20.0, true, false)
	copy.tick(20.0, true, false)
	check(mid.rolls == 2 and mid.to_snapshot() == copy.to_snapshot(), "a restored timer continues identically")
	check(not copy.setup(first, 1) and not EncounterTimer.new().restore_snapshot({"version": 9}),
		"a started timer keeps its policy and stream; an unknown version is refused")
	done("timing_policy")


func _test_timing_quest() -> void:
	# Late rank (a policy that never wins a roll keeps the counts exact).
	var late := new_quest()
	late.configure(timing_rules(EncounterTimingPolicy.odds(120.0, 30.0, 0.0, 0.0, 240.0)))
	late.advance_timing(200.0, 0)
	check(is_equal_approx(late.timing_clock(), 200.0) and int(timer_value(late, &"trace_1", "rolls")) == 0
		and not late.needs_placement(&"trace_1", 0), "Insight 0 for 200 s: the clock runs, nothing is rolled")
	late.advance_timing(STEP, 1)
	check(int(timer_value(late, &"trace_1", "rolls")) == 1, "the rank arriving late rolls ONCE (no catch-up)")
	late.advance_timing(STEP, 1)
	check(int(timer_value(late, &"trace_1", "rolls")) == 1 and not late.needs_placement(&"trace_1", 1),
		"the next frame does not re-roll")
	late.advance_timing(40.0, 1)
	check(late.needs_placement(&"trace_1", 1) and bool(timer_value(late, &"trace_1", "guaranteed"))
		and int(timer_value(late, &"trace_1", "rolls")) == 1, "the 240 s guarantee then allows the placement")
	check(late.owed_rewards().is_empty() and late.completed_count() == 0, "an accepted chance is no reward and no completion")
	# Blocker: no roll, no RNG, no placement.
	var blocked := new_quest()
	var fresh_rng := int(timer_value(blocked, &"trace_1", "rng_state"))
	blocked.advance_timing(130.0, 1, "Finish the boss first")
	check(int(timer_value(blocked, &"trace_1", "rolls")) == 0 and int(timer_value(blocked, &"trace_1", "rng_state")) == fresh_rng
		and blocked.is_timing_held() and not blocked.needs_placement(&"trace_1", 1), "a run blocker: no roll, no RNG, no placement")
	blocked.advance_timing(0.0, 1)
	check(int(timer_value(blocked, &"trace_1", "rolls")) == 1 and not blocked.is_timing_held(), "the blocker cleared: exactly one roll")
	# Exact threshold with a sure chance.
	var sure := new_quest()
	sure.configure(timing_rules(EncounterTimingPolicy.odds(120.0, 30.0, 1.0, 0.0, 240.0)))
	sure.advance_timing(119.9, 1)
	var early := sure.needs_placement(&"trace_1", 1)
	sure.advance_timing(0.1, 1)
	check(not early and sure.needs_placement(&"trace_1", 1) and int(timer_value(sure, &"trace_1", "rolls")) == 1,
		"the first trace is never due before 120 active seconds and is at exactly 120 s")
	# Guaranteed fallback after four failed rolls.
	var unlucky := new_quest()
	unlucky.configure(timing_rules(EncounterTimingPolicy.odds(120.0, 30.0, 0.0, 0.0, 240.0)))
	for second in range(239):
		unlucky.advance_timing(1.0, 1)
	var rolled := int(timer_value(unlucky, &"trace_1", "rolls"))
	var before_guarantee := unlucky.needs_placement(&"trace_1", 1)
	unlucky.advance_timing(1.0, 1)
	check(rolled == 4 and not before_guarantee and unlucky.needs_placement(&"trace_1", 1)
		and bool(timer_value(unlucky, &"trace_1", "guaranteed")), "four failed rolls, then guaranteed at 240 s")
	# Accepted but unplaced: retried, never re-rolled, consumed once.
	var retry := new_quest()
	retry.advance_timing(retry.timing_wait(&"trace_1"), 1)
	if not require(retry.is_timing_pending(&"trace_1"), "the guarantee accepted the first trace"):
		return
	var accepted_rolls := int(timer_value(retry, &"trace_1", "rolls"))
	retry.advance_timing(STEP, 1, "Finish the boss first")
	check(retry.is_timing_pending(&"trace_1") and not retry.needs_placement(&"trace_1", 1)
		and not retry.record_placement(&"trace_1", Vector3.ZERO, 1), "a blocker holds the accepted chance; placement is refused")
	retry.advance_timing(STEP, 0)
	check(retry.is_timing_pending(&"trace_1") and not retry.needs_placement(&"trace_1", 0), "a lost eligibility keeps it too")
	for attempt in range(30):
		retry.advance_timing(1.0, 1)
	check(retry.is_timing_pending(&"trace_1") and int(timer_value(retry, &"trace_1", "rolls")) == accepted_rolls
		and retry.needs_placement(&"trace_1", 1), "frames without a valid placement never re-roll and never lose it")
	check(retry.record_placement(&"trace_1", Vector3(4, 0, 0), 1)
		and int(timer_value(retry, &"trace_1", "status")) == EncounterTimer.Status.CONSUMED
		and not retry.record_placement(&"trace_1", Vector3(8, 0, 0), 1) and retry.get_placement(&"trace_1") == Vector3(4, 0, 0),
		"the genuine placement consumes it exactly once")
	check(retry.owed_rewards().is_empty(), "no reward exists before a genuine claim")
	# Cooldowns after the GENUINE prior claims; the walk stays a prerequisite.
	var chain := new_quest()
	chain.advance_timing(chain.timing_wait(&"trace_1"), 3)
	chain.record_placement(&"trace_1", Vector3(0, 0, 0), 3)
	chain.complete_station(&"trace_1", 3, 50)
	chain.freeze_heading(Vector2(1, 0), Vector3(17, 0, 0))
	chain.debug_arrive()
	check(chain.record_placement(&"trace_2", Vector3(17, 0, 0), 3), "trace 2 has no timer (the walk is its gate)")
	chain.complete_station(&"trace_2", 3, 50)
	chain.freeze_heading(Vector2(0, 1), Vector3(17, 0, 17))
	chain.debug_arrive()
	chain.record_placement(&"trace_3", Vector3(17, 0, 17), 3)
	chain.advance_timing(100.0, 3)
	check(not chain.is_timing_armed(&"memory_cache"), "no cache timer before the genuine Lost Tracks completion")
	chain.complete_station(&"trace_3", 3, 50)
	check(chain.is_timing_armed(&"memory_cache") and is_equal_approx(chain.timing_wait(&"memory_cache"), 45.0),
		"the cache timer starts at the completion: 45 s")
	chain.advance_timing(45.0, 3)
	check(not chain.is_timing_pending(&"memory_cache") and not chain.needs_placement(&"memory_cache", 3),
		"45 s passed but the cache segment was not walked: directional travel stays a prerequisite")
	chain.freeze_heading(Vector2(-1, 0), Vector3(0, 0, 17))
	chain.debug_arrive()
	chain.advance_timing(0.0, 3)
	check(chain.needs_placement(&"memory_cache", 3), "walked and due: the cache may be placed")
	chain.record_placement(&"memory_cache", Vector3(0, 0, 17), 3)
	chain.advance_timing(100.0, 3)
	check(not chain.is_timing_armed(&"echo_shrine"), "placing the cache starts nothing; only the genuine claim does")
	chain.complete_station(&"memory_cache", 3, 50)
	check(is_equal_approx(chain.timing_wait(&"echo_shrine"), 60.0), "the shrine timer starts at the cache claim: 60 s")
	chain.freeze_heading(Vector2(0, -1), Vector3(0, 0, 0))
	chain.debug_arrive()
	chain.advance_timing(59.9, 3)
	var shrine_early := chain.needs_placement(&"echo_shrine", 3)
	chain.advance_timing(0.1, 3)
	check(not shrine_early and chain.needs_placement(&"echo_shrine", 3), "the shrine: not at 59.9 s, due at 60 s")
	chain.record_placement(&"echo_shrine", Vector3(0, 0, 0), 3)
	chain.complete_station(&"echo_shrine", 3, 50)
	check(chain.mirror_revealed() and not chain.needs_placement(&"thirsting_saint", 3)
		and is_equal_approx(chain.timing_wait(&"thirsting_saint"), 90.0), "the mirror timer starts at the shrine claim: 90 s")
	chain.advance_timing(89.9, 3)
	var saved := chain.to_snapshot()
	var clock_saved := chain.timing_clock()
	var mirror_early := chain.needs_placement(&"thirsting_saint", 3)
	chain.advance_timing(0.1, 3)
	check(not mirror_early and chain.needs_placement(&"thirsting_saint", 3), "the mirror: not at 89.9 s, due at 90 s")
	# Snapshots: the waits survive; data without timing waits the full time.
	var restored := new_quest()
	check(restored.restore_snapshot(saved) and absf(restored.timing_wait(&"thirsting_saint") - 0.1) < 0.001
		and is_equal_approx(restored.timing_clock(), clock_saved) and not restored.needs_placement(&"thirsting_saint", 3),
		"a snapshot keeps the Insight clock and the remaining wait")
	var legacy := saved.duplicate(true)
	legacy.erase("timing")
	var conservative := new_quest()
	check(conservative.restore_snapshot(legacy) and is_equal_approx(conservative.timing_wait(&"thirsting_saint"), 90.0)
		and int(timer_value(conservative, &"trace_1", "status")) == EncounterTimer.Status.CONSUMED,
		"data without timing waits the full time (never an instant station); placed stations stay consumed")
	var pending_quest := new_quest()
	pending_quest.advance_timing(pending_quest.timing_wait(&"trace_1"), 1)
	var carried := new_quest()
	check(carried.restore_snapshot(pending_quest.to_snapshot()) and carried.is_timing_pending(&"trace_1")
		and carried.needs_placement(&"trace_1", 1), "an accepted, unplaced chance survives a snapshot")
	# Isolated stream at the quest level.
	seed(777)
	var expected := randi()
	seed(777)
	var isolated := new_quest()
	for index in range(10):
		isolated.advance_timing(30.0, 1)
	check(randi() == expected, "Insight timing never reads or advances the global random stream")
	randomize()
	done("timing_quest")


func _test_timing_pause_and_travel() -> void:
	var arena: Node = await new_arena()
	if not composed(arena):
		return
	var state: RunState = arena.run_state
	var quest: InsightQuestState = state.insight.quest
	var field: Node = arena.discovery.field
	state.insight.set_rank(1)
	paused = true
	var start := quest.timing_clock()
	for index in range(6):
		arena.advance_frame(STEP)
	check(absf(quest.timing_clock() - start - 6.0 * STEP) < 0.0001, "PLAYING surface frames advance the Insight clock")
	# Pause: no run frame, no Insight time (also on real frames).
	paused = false
	arena.toggle_pause()
	if not require(int(arena.flow_state) == FLOW_PAUSED, "the run is paused"):
		return
	var at_pause := quest.timing_clock()
	var run_at_pause: float = arena.elapsed_time
	arena.advance_frame(60.0)
	await frames(6)
	check(quest.timing_clock() == at_pause and float(arena.elapsed_time) == run_at_pause, "pause advances no Insight time")
	arena.toggle_pause()
	await frames(2)
	if not require(int(arena.flow_state) == FLOW_PLAYING, "the run resumed"):
		return
	# Test fixture: the first trace is ACCEPTED by the model's own tick and the
	# run leaves before any placement frame.
	paused = true
	quest.advance_timing(quest.timing_wait(&"trace_1"), 1)
	if not require(quest.is_timing_pending(&"trace_1") and not quest.has_placement(&"trace_1"),
			"fixture: the first trace is accepted but not placed"):
		paused = false
		return
	var accepted_rolls := int(timer_value(quest, &"trace_1", "rolls"))
	var trial: Node = null
	for encounter: Node in arena.encounters:
		if encounter.get("wave_plan") is Array and encounter.get("reward_chest_id") != null:
			trial = encounter
	if not require(trial != null, "the Cistern trial encounter exists"):
		paused = false
		return
	# Invalid authoring data aborts the trial (no reward) so the return opens.
	trial.wave_plan = [[{"id": "no_such_enemy_file", "count": 1}]]
	paused = false
	arena.travel.debug_enabled = true
	if not require(bool(arena.travel.debug_travel_now(true)), "travel to the Cistern"):
		return
	await frames(8)
	if not require(arena.get_area_id() == &"cistern", "the run arrived in the Cistern"):
		return
	var below := quest.timing_clock()
	var run_below: float = arena.elapsed_time
	paused = true
	for index in range(30):
		arena.advance_frame(0.1)
	check(quest.timing_clock() == below and float(arena.elapsed_time) > run_below + 2.9,
		"below ground the run clock runs but the Insight clock does not (travel and other areas)")
	check(quest.is_timing_pending(&"trace_1") and not quest.has_placement(&"trace_1") and field.sites.is_empty()
		and field.get_point(&"trace_1") == null, "the accepted trace waits: nothing appears below ground")
	paused = false
	if not require(bool(arena.travel.debug_travel_now(true)), "travel back to the surface"):
		return
	await frames(8)
	paused = true
	check(arena.get_area_id() == &"surface" and insight_frames(arena, PLACEMENT_TICKS, &"trace_1"),
		"back on the surface the accepted trace is placed")
	check(int(timer_value(quest, &"trace_1", "status")) == EncounterTimer.Status.CONSUMED
		and int(timer_value(quest, &"trace_1", "rolls")) == accepted_rolls and int(field.notices_sent) == 1,
		"placed once, never re-rolled, one reveal notice")
	paused = false
	done("timing_pause_travel")


func _test_timing_boss_blocker() -> void:
	var arena: Node = await new_arena()
	if not composed(arena):
		return
	var state: RunState = arena.run_state
	var quest: InsightQuestState = state.insight.quest
	state.insight.set_rank(1)
	var fresh_rng := int(timer_value(quest, &"trace_1", "rng_state"))
	var boss: Node3D = await spawn_scheduled_boss(arena)
	if not require(boss != null and not String(arena.interaction_block_reason()).is_empty(), "a real scheduled boss fights"):
		return
	paused = true
	var clock := quest.timing_clock()
	arena.discovery.advance(130.0)
	check(quest.timing_clock() - clock >= 129.99 and quest.is_timing_held()
		and int(timer_value(quest, &"trace_1", "rolls")) == 0 and int(timer_value(quest, &"trace_1", "rng_state")) == fresh_rng
		and not quest.has_placement(&"trace_1"), "under a boss the Insight clock runs but nothing rolls: no RNG, no trace")
	arena.discovery.advance(115.0)
	insight_frames(arena, 6)
	check(quest.timing_clock() >= 245.0 and not quest.is_timing_pending(&"trace_1")
		and int(timer_value(quest, &"trace_1", "rolls")) == 0 and not quest.has_placement(&"trace_1"),
		"even past the 240 s guarantee the boss holds the first trace")
	paused = false
	kill(boss)
	await frames(2)
	await resolve_ordinary(arena)
	paused = true
	if not require(String(arena.interaction_block_reason()).is_empty(), "the boss fight ended (no blocker)"):
		paused = false
		return
	check(insight_frames(arena, PLACEMENT_TICKS, &"trace_1") and bool(timer_value(quest, &"trace_1", "guaranteed"))
		and int(timer_value(quest, &"trace_1", "rolls")) == 0 and int(timer_value(quest, &"trace_1", "rng_state")) == fresh_rng
		and int(timer_value(quest, &"trace_1", "status")) == EncounterTimer.Status.CONSUMED,
		"the blocker cleared: the guarantee places the trace once, still without a roll")
	check(quest.owed_rewards().is_empty() and not quest.is_completed(&"trace_1"), "no reward or completion without the genuine claim")
	paused = false
	done("timing_boss")


func _test_timing_claim_chain() -> void:
	var arena: Node = await new_arena()
	if not composed(arena):
		return
	var state: RunState = arena.run_state
	var quest: InsightQuestState = state.insight.quest
	var discovery: Node = arena.discovery
	var field: Node = discovery.field
	state.insight.set_rank(3)
	paused = true
	# First trace: nothing before 120 s; the guarantee through the real tick.
	# The arena's own setup frames already ticked the armed timer, so the lead
	# tick is measured from its actual elapsed time: lead + three real frames
	# end exactly one frame short of the earliest roll.
	var earliest: float = quest.rules.first_trace_timing.earliest_seconds
	if not require(quest.is_timing_armed(&"trace_1") and is_equal_approx(earliest, 120.0),
			"the first-trace timer is armed with its 120 s earliest roll"):
		paused = false
		return
	var at_setup := float(timer_value(quest, &"trace_1", "elapsed"))
	var last_quiet := earliest - STEP
	if not require(at_setup >= 0.0 and at_setup + 3.0 * STEP < last_quiet and int(timer_value(quest, &"trace_1", "rolls")) == 0,
			"setup left room below the earliest roll (%.4f s already active)" % at_setup):
		paused = false
		return
	discovery.advance(last_quiet - 3.0 * STEP - at_setup)
	insight_frames(arena, 3)
	var quiet_elapsed := float(timer_value(quest, &"trace_1", "elapsed"))
	check(absf(quiet_elapsed - last_quiet) < EncounterTimer.EPSILON
		and quiet_elapsed + EncounterTimer.EPSILON < earliest
		and not quest.has_placement(&"trace_1") and int(timer_value(quest, &"trace_1", "rolls")) == 0
		and int(timer_value(quest, &"trace_1", "status")) == EncounterTimer.Status.WAITING,
		"real ticks: no roll and no trace before 120 active seconds (%.4f s)" % quiet_elapsed)
	InsightQuestDriver.elapse_wait(arena, &"trace_1")
	if not require(insight_frames(arena, PLACEMENT_TICKS, &"trace_1"), "the first trace is placed through the real field"):
		paused = false
		return
	check(int(timer_value(quest, &"trace_1", "status")) == EncounterTimer.Status.CONSUMED
		and bool(timer_value(quest, &"trace_1", "guaranteed")), "one long tick past 240 s: guaranteed (one decision, no burst)")
	# An open card is a paused choice: no run frame, no Insight time.
	var trace_point: Vector3 = quest.get_placement(&"trace_1")
	arena.player.global_position = trace_point + Vector3(0.0, 0.0, 1.4)
	field.mark_discontinuity()
	root.gui_release_focus()
	if not require(bool(discovery.try_interaction(&"trace_1")) and int(arena.flow_state) == FLOW_DISCOVERY,
			"the trace card opens through the real interaction"):
		paused = false
		return
	var menu_clock := quest.timing_clock()
	arena.advance_frame(30.0)
	await frames(2)
	check(int(arena.flow_state) == FLOW_DISCOVERY and quest.timing_clock() == menu_clock, "an open card advances no Insight time")
	discovery.choose(discovery.model.token, InsightDiscoveryModel.ACCEPT)
	await frames(2)
	paused = true
	if not require(quest.is_completed(&"trace_1"), "trace 1 claimed for real"):
		paused = false
		return
	var reached: String = InsightQuestDriver.reach(arena, &"trace_3", root)
	if not require(reached.is_empty() and InsightQuestDriver.claim(arena, &"trace_3", root),
			"the real quest claimed the Lost Tracks " + reached):
		paused = false
		return
	# Each timed station: due exactly its time after the GENUINE prior claim.
	var steps := [[&"memory_cache", 45.0, true], [&"echo_shrine", 60.0, true], [&"thirsting_saint", 90.0, false]]
	for entry: Array in steps:
		var station: StringName = entry[0]
		var seconds: float = entry[1]
		check(quest.is_timing_armed(station) and absf(quest.timing_wait(station) - seconds) < 0.001,
			"%s: its timer starts at the genuine previous claim (%.0f s)" % [station, seconds])
		if bool(entry[2]) and not require(freeze_and_arrive(arena), "%s: the segment froze and arrived" % station):
			paused = false
			return
		discovery.advance(maxf(0.0, quest.timing_wait(station) - 0.5))
		insight_frames(arena, 12)
		check(not quest.has_placement(station) and not quest.is_timing_pending(station),
			"%s: 0.3 s before its due time nothing appears" % station)
		discovery.advance(0.3)
		if not require(insight_frames(arena, PLACEMENT_TICKS, station), "%s: placed at its due time" % station):
			paused = false
			return
		check(int(timer_value(quest, station, "status")) == EncounterTimer.Status.CONSUMED and int(timer_value(quest, station, "rolls")) == 0,
			"%s: a deterministic due time, consumed by the placement" % station)
		if station != &"thirsting_saint" and not require(InsightQuestDriver.claim(arena, station, root),
				"%s: claimed through the real interaction" % station):
			paused = false
			return
	var paid_once := true
	for id in InsightQuestState.REWARD_IDS:
		var reward: Dictionary = quest.get_reward(id)
		if reward.is_empty() or not bool(reward.get("paid", false)) or int(reward.get("record", 0)) <= 0:
			paid_once = false
	check(paid_once and quest.owed_rewards().is_empty() and int(discovery.pay_owed_rewards()) == 0
		and int(discovery.rewards_paid) == 3, "the three quest rewards were reserved and deposited exactly once")
	# The Saint cannot start while another boss is active; the offer remains.
	field.ensure_sites()
	var mirror: Vector3 = quest.get_placement(&"thirsting_saint")
	arena.player.global_position = mirror + Vector3(0.0, 0.0, 1.4)
	field.mark_discontinuity()
	root.gui_release_focus()
	if not require(bool(discovery.try_interaction(&"thirsting_saint")) and bool(discovery.model.is_summon()),
			"the mirror card opens through the real interaction"):
		paused = false
		return
	var token: int = discovery.model.token
	var ledger := (state.insight.to_snapshot().discoveries as Array).size()
	arena.bosses.debug_force_event(arena.elapsed_time)
	arena.bosses.advance(0.0, arena.elapsed_time)
	if not require(bool(arena.bosses.is_event_active()), "a scheduled boss event is underway"):
		paused = false
		return
	check(not String(arena.optional_boss.summon_block_reason()).is_empty(), "the summon permission names the other boss")
	discovery.choose(token, InsightDiscoveryModel.ACCEPT)
	await frames(2)
	check(not bool(arena.bosses.is_optional_event_active()) and int(arena.flow_state) == FLOW_DISCOVERY
		and int(discovery.model.token) == token and bool(discovery.model.is_summon())
		and (state.insight.to_snapshot().discoveries as Array).size() == ledger and state.insight.get_reserved_count() == 0,
		"the Saint cannot start under another boss; the same offer stays open and nothing is consumed")
	discovery.choose(token, InsightDiscoveryModel.LEAVE)
	await frames(2)
	check(int(arena.flow_state) != FLOW_DISCOVERY and quest.has_placement(&"thirsting_saint")
		and quest.is_available(&"thirsting_saint", 3) and not state.insight.has_discovered(&"insight.thirsting_saint"),
		"Leave: the mirror and its voluntary summon remain for later")
	paused = false
	done("timing_chain")
