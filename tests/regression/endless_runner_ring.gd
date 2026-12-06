extends SceneTree

# ---------------------------------------------------------------------------
# ENDLESS RUNNER RING regression (headless; pure models first, then REAL
# composed arenas under all four persistence leases; the real input, locale,
# audio and progress files are compared by SHA-256 before and after).
# Worker-written, NOT RUN by the worker: the coordinator executes it.
#
# Sections (each must reach done(); the summary fails otherwise):
#   rules            shipped tuning (180/30/15 %/120, 24/32/40 at 0/360/600 s,
#                    1.5 s, 4 per frame, 11 m, 45 deg gap), clamping, invalid
#                    data, the shared ring telegraph helpers unchanged for Timed
#   schedule         RunnerRingSchedule: nothing before 180 s, a forbidden due
#                    opportunity draws nothing however long, ONE roll per
#                    opportunity (no catch-up after 500 s), the seeded 15 %
#                    equals an independent RNG with the same seed (4000 rolls),
#                    cooldown measured from the REAL end, frozen 24/32/40,
#                    duplicate/stale accept/finish/retry calls, invalid deltas,
#                    bounded pending retries and cancellation
#   rng_streams      a real arena's roll + plan + warning draw exactly one
#                    value from the ring's own stream and move NO other stream
#   threshold        real arena: the first roll happens at 180 eligible s and
#                    not before; a clean arena (spawning off) never rolls.
#                    FIXTURE CLOCK BASELINE: new_arena's composition frames are
#                    real unpaused PLAYING frames, so the ring clock has
#                    already counted them; the section measures that baseline
#                    (never above the run's own active time, no roll) and
#                    steps EXACTLY to 179.5 / 179.75 / 180.0 from it
#   full_cycle       real warning -> batch -> spawned Runners -> real take_hit
#                    deaths and normal removals -> end -> 120 s cooldown ->
#                    repeat with a frozen larger count; telegraph, gap, marks,
#                    HUD, hold only during the batch, at most 4 per frame,
#                    exact-once ordinary rewards (the GROUND Shard ledger
#                    dropped_total / pending_xp moves by the kills' XP, no XP
#                    is granted before collection, a replayed death drops
#                    nothing), no requeue of removals
#   cap              240 hard cap with ordinary actors: insufficient capacity
#                    keeps ONE pending attempt, bounded retries, lapse, no
#                    eviction; reservation against concurrent spawns; ring
#                    creation AT the cap; hard-cap contention waits then drops
#   boss_priority    boss warning cancels a warning and a partial batch
#                    (hold/reservation released, live actors kept, no extra
#                    kills), a pending attempt is cancelled, a due boss blocks,
#                    exactly one roll after the boss, the boss is never held
#   caravan          a running ring refuses the caravan card with the
#                    localized reason (EN/DE); an accepted caravan route blocks
#                    the ring and cancels a pending attempt; never both
#   placement        real cactus colliders (alternates, blocked band defers),
#                    a real wall ring with one narrow opening (the gap goes
#                    through it), a closed wall defers (no warning, no actor),
#                    bounded queries per frame
#   telegraph_safety the player walking onto a mark (dropped, never spawned in
#                    contact) and scenery appearing on a mark (re-planned and
#                    re-telegraphed before its spawn)
#   lifecycle        pause/upgrade freeze, travel cancels a warning and
#                    freezes the clock in the Cistern (excluded), the return
#                    restores ordinary spawning, travel during a live ring
#                    ends it without rewards, RESULT mid-batch, Restart (a
#                    fresh schedule that counted only the new run's own
#                    composition frames) / Title, other map, invalid
#                    configuration. The Cistern trial is never fought: the
#                    GENUINE trial pipeline aborts on arrival (invalid recipe
#                    data, as in progression_wiring / insight_rework), which
#                    captures and restores the trial's saved spawning flag
#   timed_unchanged  Timed Survival binds no Endless ring; its fixed 1:30 ring
#                    still warns at 90 s with its own hold and text
# Test seam: some arena sections make the NEXT roll opportunity due at once
# (schedule.next_roll_at = clock) and use a chance-1.0 copy of the shipped
# rules; the real 180 s / 30 s / 120 s timing and the 15 % chance are covered
# by the `schedule` and `threshold` sections without any seam. Completion is
# never forced: every end comes from real deaths or real removals.
#
# Run (from the project root, after a fresh import):
#   <godot_console.exe> --headless --path . --audio-driver Dummy \
#       --script res://tests/regression/endless_runner_ring.gd
# Prints "ENDLESS RUNNER RING checks=N failures=M sections=K/12"; exits 1 on
# failure.
# ---------------------------------------------------------------------------

const ARENA_SCENE := "res://scenes/run/arena.tscn"
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const CACTUS_SCENE := "res://scenes/environment/cactus.tscn"
const RULES_PATH := "res://data/encounters/runner_ring.tres"
const WALKER := "res://data/enemies/walker.tres"
const BOSS_ENEMY := "res://data/enemies/dune_abomination.tres"
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
const FLOW_PLAYING := 0
const FLOW_UPGRADE := 2
const FLOW_RESULT := 3
const FLOW_MUTATION := 7
const FLOW_ENCOUNTER := 9
# CisternChallenge.Phase literals (verified against the runtime-loaded script
# in `lifecycle`; the class is never named statically, see LOAD ORDER).
const TRIAL_SCRIPT := "res://scripts/challenges/cistern_challenge.gd"
const TRIAL_IDLE := 0
const TRIAL_ABORTED := 5
const STEP := 1.0 / 60.0
# to_warning(): frames for the roll and the few-frame planning on top of the
# bounded pending-retry window (see warning_frame_bound()).
const WARNING_MARGIN_FRAMES := 30
const OWNER := &"runner_ring"
const INSIGHT_CARD := &"dune_sight"
# LOAD ORDER: RunnerRingEncounter and TimedEventController are NEVER named
# statically in this suite. Both use autoload singletons (GameAudio) in their
# bodies, and a SceneTree --script suite compiles every class it names BEFORE
# the autoloads are registered ("Identifier not found: GameAudio"; the arena's
# ring node would then be left without its script). The suite uses these
# literal values instead and verifies them against the scripts loaded at
# RUNTIME after the arena composed (ring_constants_ok() in composed(); the
# Timed controller in `rules`, which runs after autoload setup).
const RING_SCRIPT := "res://scripts/challenges/runner_ring_encounter.gd"
const TIMED_CONTROLLER_SCRIPT := "res://scripts/timed/timed_event_controller.gd"
const PHASE_IDLE := 0
const PHASE_PLANNING := 1
const PHASE_WARNING := 2
const PHASE_SPAWNING := 3
const PHASE_ACTIVE := 4
const SLOT_WAITING := 0
const SLOT_RETELEGRAPH := 1
const SLOT_SPAWNED := 2
const SLOT_DROPPED := 3
const LANE_DASHES := 4
const SECTIONS: Array[String] = ["rules", "schedule", "rng_streams", "threshold", "full_cycle", "cap", "boss_priority",
	"caravan", "placement", "telegraph_safety", "lifecycle", "timed_unchanged"]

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
	check(ok, "REQUIRED: " + label)
	return ok


func done(section: String) -> void:
	completed_sections.append(section)


func near(a: float, b: float, epsilon: float = 0.0005) -> bool:
	return absf(a - b) <= epsilon


func flat(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()


func frames(count: int = 2) -> void:
	for index in range(count):
		await process_frame


func physics(count: int = 2) -> void:
	for index in range(count):
		await physics_frame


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
	var stamps := _file_stamps()
	var saved_accumulated := Input.use_accumulated_input
	Input.use_accumulated_input = false
	gi.begin_debug_lease()
	gl.begin_debug_lease()
	ga.debug_persistence_leases += 1
	gp.begin_debug_lease({"store": MemoryProfileStore.new(ProfileOwner.local_owner())})
	gi.reset_settings()
	gi._on_keyboard_mouse_activity()
	gl.set_locale_now("en")
	_test_rules()
	_test_schedule()
	await _test_rng_streams()
	await _test_threshold()
	await _test_full_cycle()
	await _test_cap()
	await _test_boss_priority()
	await _test_caravan()
	await _test_placement()
	await _test_telegraph_safety()
	await _test_lifecycle()
	await _test_timed_unchanged()
	paused = false
	var incomplete: Array[String] = []
	for section in SECTIONS:
		if not completed_sections.has(section):
			incomplete.append(section)
	check(incomplete.is_empty() and completed_sections.size() == SECTIONS.size(),
		"every section ran to its end (incomplete: %s)" % str(incomplete))
	change_scene_to_file(TITLE_SCENE)
	await frames(6)
	gi.reset_bindings()
	gi.set_prompt_family(&"auto")
	gi.reset_settings()
	if bool(gl.get("pseudo_enabled")):
		gl.disable_pseudo_locale()
	gl.set_locale_now("en")
	session.selected_character = saved_character
	session.selected_mode = saved_mode
	gp.end_debug_lease()
	ga.debug_persistence_leases = maxi(0, int(ga.debug_persistence_leases) - 1)
	gl.end_debug_lease()
	gi.end_debug_lease()
	Input.use_accumulated_input = saved_accumulated
	var after := _file_stamps()
	for path: String in PERSISTED:
		check(String(after[path]) == String(stamps[path]), "real user file unchanged byte-for-byte: %s" % path)
	ga.stop_all_sfx()
	ga.stop_music(0.0)
	await create_timer(0.3, true, false, true).timeout
	print("ENDLESS RUNNER RING checks=%d failures=%d sections=%d/%d" % [checks, failures, completed_sections.size(),
		SECTIONS.size()])
	quit(0 if failures == 0 else 1)


func _file_stamps() -> Dictionary:
	var result := {}
	for path: String in PERSISTED:
		if not FileAccess.file_exists(path):
			result[path] = "absent"
			continue
		var context := HashingContext.new()
		context.start(HashingContext.HASH_SHA256)
		context.update(FileAccess.get_file_as_bytes(path))
		result[path] = context.finish().hex_encode()
	return result


# ----------------------------------------------------------------- helpers --

func rules_resource(chance: float) -> RunnerRingRules:
	# A copy of the SHIPPED rules with another chance (test seam only).
	var copy := (load(RULES_PATH) as RunnerRingRules).duplicate() as RunnerRingRules
	copy.chance = chance
	return copy


func sane_rules(chance: float = 0.15) -> RunnerRingRules:
	return rules_resource(chance).sanitized()


func with_rules(resource: RunnerRingRules, extra: Callable = Callable()) -> Callable:
	return func(scene: Node) -> void:
		var node := scene.get_node_or_null("Encounters/RunnerRing")
		if node != null:
			node.set("definition", resource)
		if extra.is_valid():
			extra.call(scene)


func new_arena(area_seed: int, configure: Callable = Callable(), mode: int = 0) -> Node:
	paused = false
	session.selected_mode = mode
	session.selected_character = 0
	var scene := load(ARENA_SCENE) as PackedScene
	if scene == null:
		check(false, "REQUIRED: the arena scene loads")
		return null
	var arena: Node = scene.instantiate()
	arena.set("travel_fade_seconds", 0.0)
	arena.set("area_seed", area_seed)
	arena.set("spawn_seed", area_seed + 1)
	arena.set("boss_seed", 7)
	arena.set("upgrade_seed", 11)
	arena.set("loot_seed", 5)
	arena.set("oasis_seed", 3)
	if configure.is_valid():
		configure.call(arena)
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


func ring_of(arena: Node) -> Node:
	return arena.get_node_or_null("Encounters/RunnerRing") if arena != null else null


func ring_constants_ok() -> bool:
	# Runtime-only access to RunnerRingEncounter (see LOAD ORDER above).
	var script := load(RING_SCRIPT) as GDScript
	if script == null or not script.can_instantiate():
		return false
	var phase_map: Dictionary = script.Phase
	var slot_map: Dictionary = script.SlotState
	var dashes: int = script.LANE_DASHES
	return int(phase_map.get("IDLE", -1)) == PHASE_IDLE and int(phase_map.get("PLANNING", -1)) == PHASE_PLANNING \
		and int(phase_map.get("WARNING", -1)) == PHASE_WARNING and int(phase_map.get("SPAWNING", -1)) == PHASE_SPAWNING \
		and int(phase_map.get("ACTIVE", -1)) == PHASE_ACTIVE and phase_map.size() == 5 \
		and int(slot_map.get("WAITING", -1)) == SLOT_WAITING and int(slot_map.get("RETELEGRAPH", -1)) == SLOT_RETELEGRAPH \
		and int(slot_map.get("SPAWNED", -1)) == SLOT_SPAWNED and int(slot_map.get("DROPPED", -1)) == SLOT_DROPPED \
		and slot_map.size() == 4 and dashes == LANE_DASHES


func is_ring(node: Node) -> bool:
	# The node really carries the compiled ring script (not a script-less Node).
	if node == null or not is_instance_valid(node):
		return false
	var attached: Variant = node.get_script()
	return attached is GDScript and (attached as GDScript).resource_path == RING_SCRIPT \
		and (attached as GDScript).can_instantiate()


func bound(arena: Node, node: Node) -> bool:
	# Membership without Array.has(): the typed encounters array rejects a
	# script-less node with an engine error instead of answering false.
	var list: Variant = arena.get("encounters")
	if not (list is Array):
		return false
	for encounter: Variant in (list as Array):
		if is_same(encounter, node):
			return true
	return false


func composed(arena: Node) -> bool:
	# Guards EVERY arena section: no section touches ring/director members
	# before this passed (a failed composition bails without done()).
	if arena == null or not is_instance_valid(arena) or arena.get("director") == null or arena.get("player") == null \
			or arena.get("run_state") == null:
		return require(false, "the arena scene was instantiated and composed")
	if not require(ring_constants_ok(),
			"RunnerRingEncounter compiled after the autoloads; the suite's literal phase/slot values match it"):
		return false
	var ring := ring_of(arena)
	return require(is_ring(ring) and bound(arena, ring) and ring.get("schedule") != null,
		"the Endless arena binds Encounters/RunnerRing")


func prepare(arena: Node) -> void:
	# Ordinary spawning on (a ring needs it), the first boss far away.
	arena.director.spawning_enabled = true
	arena.bosses.schedule.next_event_time = 100000.0


func step(arena: Node, count: int, delta: float = STEP) -> void:
	# Stepped PLAYING frames with the tree paused: exact and frame-rate free.
	paused = true
	for index in range(count):
		if int(arena.flow_state) == FLOW_PLAYING:
			arena.advance_frame(delta)
	paused = false


func make_due(ring: Node) -> void:
	# Test seam: the next roll opportunity is due now (see the header).
	if ring.schedule.state == RunnerRingSchedule.State.WAITING:
		ring.schedule.next_roll_at = ring.schedule.clock


func warning_frame_bound(ring: Node) -> int:
	# A bounded, deterministic wait that RESPECTS the deliberately bounded
	# pending retry (production values unchanged): the first try plus every
	# allowed retry, each pending_retry_seconds of stepped frames apart, plus
	# a margin for the roll and the few-frame planning. A placement that
	# fails once (e.g. one slot without a safe point beside the wagon) is
	# retried by the ring itself with a new gap angle; the fixture only waits.
	var rules: RunnerRingRules = ring.rules
	var per_try: int = ceili(rules.pending_retry_seconds / STEP)
	return WARNING_MARGIN_FRAMES + (rules.max_pending_retries + 1) * per_try


func to_warning(arena: Node, ring: Node, max_frames: int = -1) -> bool:
	make_due(ring)
	var bound_frames: int = max_frames if max_frames > 0 else warning_frame_bound(ring)
	var lapses_before: int = ring.schedule.lapses
	var cancels_before: int = ring.schedule.cancels
	var waited := 0
	for index in range(bound_frames):
		if int(ring.phase) == PHASE_WARNING:
			return true
		# A lapsed or cancelled attempt can never become this warning.
		if int(ring.schedule.lapses) != lapses_before or int(ring.schedule.cancels) != cancels_before:
			break
		step(arena, 1)
		waited += 1
	if int(ring.phase) == PHASE_WARNING:
		return true
	# Failure diagnostic for the coordinator (only printed on failure).
	print("DIAG to_warning frames=%d/%d permission=%s flow=%d area=%s spawning=%s snapshot=%s" % [waited, bound_frames,
		String(ring.permission_reason()), int(arena.flow_state), String(arena.get_area_id()),
		str(bool(arena.director.spawning_enabled)), str(ring.snapshot())])
	return false


func to_active(arena: Node, ring: Node, max_frames: int = 240) -> bool:
	for index in range(max_frames):
		if int(ring.phase) == PHASE_ACTIVE or int(ring.phase) == PHASE_IDLE:
			break
		step(arena, 1)
	return int(ring.phase) == PHASE_ACTIVE


func kill(enemy: Node) -> void:
	if not is_instance_valid(enemy) or bool(enemy.get("is_dead")):
		return
	enemy.call("take_hit", float(enemy.get("health")) + 1.0)


func remove(enemy: Node) -> void:
	# A normal removal without death (like distance cleanup / thinning).
	if is_instance_valid(enemy) and enemy.get_parent() != null:
		enemy.get_parent().remove_child(enemy)
		enemy.queue_free()


func kill_all(ring: Node) -> int:
	var count := 0
	for enemy in ring.live_actors():
		kill(enemy)
		count += 1
	return count


func fill(arena: Node, target: int) -> Array:
	# Ordinary Walkers far from the ring (spawned through the director's own
	# path, unscaled). Returns weak references.
	var walker := load(WALKER) as EnemyDefinition
	var refs: Array = []
	var feet: Vector3 = arena.player.global_position
	var index := 0
	while arena.director.live_enemy_count() < target and index < 600:
		var angle := float(index) * 0.137
		var radius := 26.0 + float(index % 5)
		var enemy: Node3D = arena.director.spawn_definition(walker, {}, Vector3(feet.x + cos(angle) * radius, feet.y,
			feet.z + sin(angle) * radius))
		index += 1
		if enemy == null:
			break
		refs.append(weakref(enemy))
	return refs


func caravan(arena: Node) -> Node:
	return arena.get_node_or_null("Encounters/ForgottenShelter")


func reveal_caravan(arena: Node) -> bool:
	var shelter := caravan(arena)
	var script := load("res://scripts/challenges/identity_encounter.gd") as GDScript
	shelter.phase = int(script.Phase["DORMANT"])
	shelter.appear_at = arena.elapsed_time
	for attempt in range(12):
		step(arena, 1)
		if int(shelter.phase) == int(script.Phase["REVEALED"]):
			break
	return int(shelter.phase) == int(script.Phase["REVEALED"])


func settle(arena: Node) -> void:
	for attempt in range(60):
		if int(arena.flow_state) == FLOW_PLAYING:
			return
		await frames(2)
		var lu: Node = arena.level_ups
		if int(arena.flow_state) == FLOW_UPGRADE and not lu.current_offer.is_empty():
			for id: StringName in lu.current_offer:
				if id != INSIGHT_CARD:
					lu.choose(id)
					break
		elif int(arena.flow_state) == FLOW_MUTATION:
			arena.mutation.choose(arena.mutation.get_offer_token(), MutationState.DECLINE)
	await frames(2)


func defeat_boss(arena: Node) -> bool:
	# The real boss path: finish the warning, make it hittable, kill it.
	arena.bosses.advance(10.0, arena.elapsed_time)
	var boss: Node3D = arena.bosses.get_boss()
	if boss != null:
		boss.set_physics_process(false)
		for attempt in range(8):
			if boss.can_take_damage():
				break
			boss._physics_process(1.0)
		kill(boss)
		await frames(2)
	for index in range(900):
		if not bool(arena.bosses.is_event_active()) and not bool(arena.bosses.is_boss_alive()):
			break
		step(arena, 1)
	await settle(arena)
	return boss != null and not bool(arena.bosses.is_event_active()) and not bool(arena.bosses.is_boss_alive())


func trial_of(arena: Node) -> Node:
	return arena.get_node_or_null("Encounters/CisternTrial")


func travel(arena: Node) -> bool:
	# The real travel sequence (test travel tool) WITHOUT fighting the Cistern
	# trial. Before the first descent the trial's private recipe copy gets
	# invalid authoring data (as progression_wiring / insight_rework do), so
	# the GENUINE trial pipeline runs on arrival: it captures the surface's
	# spawning flag (its saved ownership), aborts without reward, restores
	# ordinary spawning and unseals the return. (The former fixture forced
	# phase = COMPLETE without that capture: the trial's saved flag stayed at
	# its default false and the post-clear pressure switched ordinary
	# spawning OFF on the way back - invalid fixture state, not gameplay.)
	var trial := trial_of(arena)
	if trial != null and int(trial.phase) == TRIAL_IDLE:
		trial.wave_plan = [[{"id": "no_such_enemy_file", "count": 1}]]
	arena.travel.debug_enabled = true
	var started: bool = arena.travel.debug_travel_now(true)
	await frames(10)
	return started


func to_title() -> void:
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(5)


func stream_states(arena: Node) -> Dictionary:
	# Every OTHER seeded stream of the run (state integers).
	var result := {}
	var shelter := caravan(arena)
	var pairs := [["loot", arena.cures, "loot_rng"], ["upgrade", arena.level_ups, "rng"],
		["reroll", arena.level_ups, "reroll_rng"], ["oasis_rewards", arena.oasis.rewards, "rng"],
		["gland", arena.resonance.model, "rng"], ["enemy_sequence", arena.director.model, "rng"],
		["markers", arena.director, "marker_rng"], ["boss_placement", arena.bosses, "placement_rng"],
		["boss_optional", arena.bosses, "optional_rng"], ["areas", arena.areas.model, "rng"],
		["caravan_existence", shelter, "rng"], ["caravan_route", shelter, "route_rng"]]
	for pair: Array in pairs:
		var owner_object: Object = pair[1]
		if owner_object == null:
			result[pair[0]] = "missing"
			continue
		var stream: Variant = owner_object.get(String(pair[2]))
		result[pair[0]] = (stream as RandomNumberGenerator).state if stream is RandomNumberGenerator else "missing"
	var field: Variant = arena.oasis.field
	if field != null and field.get("model") != null:
		var oasis_rng: Variant = field.model.get("rng")
		result["oasis_appearance"] = (oasis_rng as RandomNumberGenerator).state if oasis_rng is RandomNumberGenerator else "missing"
	return result


# -------------------------------------------------------------------- rules --

func _test_rules() -> void:
	var shipped := load(RULES_PATH) as RunnerRingRules
	if not require(shipped != null, "the shipped Runner ring rules load"):
		return
	var r := shipped.sanitized()
	check(near(r.first_roll_seconds, 180.0) and near(r.roll_interval_seconds, 30.0) and near(r.chance, 0.15)
		and near(r.cooldown_seconds, 120.0), "shipped schedule: 180 s, every 30 s, 15 %, 120 s cooldown")
	check(r.count_for(0.0) == 24 and r.count_for(359.9) == 24 and r.count_for(360.0) == 32 and r.count_for(599.9) == 32
		and r.count_for(600.0) == 40 and r.count_for(5000.0) == 40, "ring size 24 / 32 from 6:00 / 40 from 10:00")
	check(r.count_for(NAN) == 24, "a non-finite run time uses the first size")
	check(near(r.warning_seconds, 1.5) and r.spawns_per_frame == 4 and near(r.ring_radius, 11.0)
		and near(r.gap_degrees, 45.0) and r.plan_queries_per_frame == 48, "1.5 s warning, 4 per frame, 11 m, one 45 deg gap")
	check(r.is_valid() and r.enemy != null and r.enemy.id == &"runner" and not r.enemy.is_boss_definition(),
		"the existing Runner definition is reused")
	var wild := RunnerRingRules.new()
	wild.chance = 7.0
	wild.first_roll_seconds = INF
	wild.size_counts = PackedInt32Array([500, -3])
	wild.size_from_seconds = PackedFloat32Array([100.0, 50.0])
	wild.spawns_per_frame = 99
	wild.gap_degrees = 1.0
	wild.max_pending_retries = -5
	var s := wild.sanitized()
	check(near(s.chance, 1.0) and near(s.first_roll_seconds, 180.0) and s.size_counts[0] == RunnerRingRules.MAX_RING_COUNT
		and s.size_counts[1] == 1 and s.size_from_seconds[1] >= s.size_from_seconds[0] and s.spawns_per_frame == 8
		and near(s.gap_degrees, 20.0) and s.max_pending_retries == 0, "out-of-range data is clamped, never trusted")
	check(not s.is_valid() and not s.problem().is_empty(), "no enemy: invalid configuration")
	var boss_rules := RunnerRingRules.new()
	boss_rules.enemy = load(BOSS_ENEMY)
	check(not boss_rules.sanitized().is_valid(), "a boss can never join the ring")
	# The shared telegraph vocabulary keeps the Timed ring identical. The
	# controller is loaded at RUNTIME (it uses GameAudio, see LOAD ORDER).
	var timed_script := load(TIMED_CONTROLLER_SCRIPT) as GDScript
	if not require(timed_script != null and timed_script.can_instantiate(),
			"the Timed event controller compiles after the autoloads"):
		return
	var timed_sound: StringName = timed_script.RING_SOUND
	var timed_color: Color = timed_script.RING_COLOR
	check(timed_sound == &"runner_shriek" and timed_color == Color(1.0, 0.55, 0.15)
		and timed_sound == RingTelegraph.RING_SOUND and timed_color == RingTelegraph.RING_COLOR,
		"the Timed ring keeps its cue and colour")
	var material: StandardMaterial3D = timed_script.call("_material", Color(1, 0, 0, 0.5))
	var torus: MeshInstance3D = timed_script.call("_torus", 11.0, 0.22, material)
	if not require(material != null and torus != null, "the Timed ring helpers build a material and a torus"):
		return
	var mesh := torus.mesh as TorusMesh
	check(mesh != null and near(mesh.inner_radius, 10.78, 0.001) and near(mesh.outer_radius, 11.0) and mesh.rings == 48
		and torus.scale == Vector3(1.0, 0.3, 1.0) and near(torus.position.y, 0.06)
		and material.shading_mode == BaseMaterial3D.SHADING_MODE_UNSHADED
		and material.transparency == BaseMaterial3D.TRANSPARENCY_ALPHA, "the Timed ring torus/material are unchanged")
	torus.free()
	done("rules")


# ----------------------------------------------------------------- schedule --

func _test_schedule() -> void:
	var rules := sane_rules(0.15)
	var m := RunnerRingSchedule.new(rules, 12345)
	check(m.clock == 0.0 and m.rolls == 0 and m.state == RunnerRingSchedule.State.WAITING and m.event_token == 0
		and m.frozen_count == 0 and m.ended_clock < 0.0 and m.accepts == 0 and m.ends == 0
		and near(m.next_roll_at, rules.first_roll_seconds) and not m.is_due(),
		"a fresh pure schedule starts at clock 0 with no roll, token or end; first opportunity at 180 s")
	check(not m.advance(NAN) and not m.advance(INF) and not m.advance(-1.0) and m.rejected_deltas == 3 and m.clock == 0.0,
		"non-finite and negative deltas are rejected")
	m.advance(179.9)
	check(not m.is_due() and m.roll(true) == RunnerRingSchedule.ROLL_NONE and m.rolls == 0, "no roll before 180 s")
	m.advance(0.1)
	check(m.is_due(), "the first opportunity is due at 180 eligible seconds")
	var before := m.rng.state
	check(m.roll(false) == RunnerRingSchedule.ROLL_NONE and m.rolls == 0 and m.is_due(),
		"a forbidden opportunity stays ONE due opportunity without a draw")
	m.advance(500.0)
	check(m.is_due() and m.roll(false) == RunnerRingSchedule.ROLL_NONE and m.rng.state == before and m.blocked_checks == 2,
		"a long block (500 s) never draws and never stacks opportunities")
	var result := m.roll(true)
	check(m.rolls == 1 and result != RunnerRingSchedule.ROLL_NONE and near(m.next_roll_at, m.clock + 30.0),
		"exactly one roll when permitted; the next one interval later")
	check(m.roll(true) == RunnerRingSchedule.ROLL_NONE and m.rolls == 1, "no catch-up burst in the same frame")
	# The seeded 15 % chance equals an independent stream with the same seed.
	var reference := RandomNumberGenerator.new()
	reference.seed = 777
	var model := RunnerRingSchedule.new(rules, 777)
	var matches := true
	var successes := 0
	for index in range(4000):
		model.advance(180.0 if index == 0 else 30.0)
		var expected := reference.randf() < 0.15
		var got := model.roll(true)
		if (got == RunnerRingSchedule.ROLL_SUCCESS) != expected or got == RunnerRingSchedule.ROLL_NONE:
			matches = false
		if got == RunnerRingSchedule.ROLL_SUCCESS:
			successes += 1
			model.cancel_pending()
	var rate := float(successes) / 4000.0
	check(matches and model.rolls == 4000, "every roll is one draw of the ring's own seeded stream (< 0.15)")
	check(rate > 0.13 and rate < 0.17, "the observed chance is about 15 %% (%.4f)" % rate)
	var twin := RunnerRingSchedule.new(rules, 777)
	twin.advance(180.0)
	var first := RunnerRingSchedule.new(rules, 777)
	first.advance(180.0)
	check(twin.roll(true) == first.roll(true) and twin.rng.state == first.rng.state, "the same seed reproduces the rolls")
	# Cooldown from the REAL end; frozen counts; stale/duplicate calls.
	var c := RunnerRingSchedule.new(sane_rules(1.0), 5)
	c.advance(180.0)
	check(c.roll(true) == RunnerRingSchedule.ROLL_SUCCESS and c.is_pending(), "chance 1.0: the roll succeeds")
	var token := c.accept(200.0)
	check(token == 1 and c.frozen_count == 24 and c.is_running(), "accept freezes 24 and issues a token")
	c.advance(75.0)
	check(not c.is_due() and c.roll(true) == RunnerRingSchedule.ROLL_NONE, "no roll while the ring runs")
	check(c.accept(700.0) == 0 and c.frozen_count == 24, "a second accept is refused; the count stays frozen")
	check(c.finish(token) and near(c.ended_clock, 255.0) and near(c.next_roll_at, 375.0),
		"the cooldown starts at the real END (255 s -> next at 375 s)")
	check(not c.finish(token) and not c.finish(token + 1) and not c.finish(0) and c.ends == 1,
		"duplicate, stale and forged finishes are refused")
	c.advance(119.9)
	check(not c.is_due(), "119.9 s after the end: still cooling down")
	c.advance(0.1)
	check(c.is_due() and c.roll(true) == RunnerRingSchedule.ROLL_SUCCESS, "120 s after the end: one new roll")
	check(c.accept(359.99) == 2 and c.frozen_count == 24, "24 just before 6:00")
	c.advance(10.0)
	check(c.frozen_count == 24 and c.finish(2), "the frozen count never follows the run time")
	for pair: Array in [[360.0, 32], [599.0, 32], [600.0, 40], [1500.0, 40]]:
		var sized := RunnerRingSchedule.new(sane_rules(1.0), 9)
		sized.advance(180.0)
		sized.roll(true)
		sized.accept(float(pair[0]))
		check(sized.frozen_count == int(pair[1]), "accepted at %.0f s: %d Runners" % [float(pair[0]), int(pair[1])])
	# Pending retries are bounded; a lapse never re-rolls at once.
	var p := RunnerRingSchedule.new(sane_rules(1.0), 9)
	p.advance(180.0)
	p.roll(true)
	var lapsed_at := -1
	for index in range(100):
		if p.note_retry():
			lapsed_at = index
			break
	check(lapsed_at == rules.max_pending_retries and not p.is_pending() and p.lapses == 1 and p.rolls == 1,
		"the pending attempt lapses after 1 + %d failed tries, one roll in total" % rules.max_pending_retries)
	check(not p.is_due() and p.next_roll_at >= 210.0 - 0.001, "no immediate re-roll after a lapse")
	check(not p.note_retry() and p.rejected_calls >= 1, "a retry without a pending attempt is refused")
	var q := RunnerRingSchedule.new(sane_rules(1.0), 3)
	q.advance(180.0)
	q.roll(true)
	q.advance(5.0)
	check(q.cancel_pending() and not q.cancel_pending() and near(q.next_roll_at, 210.0) and q.cancels == 1,
		"a cancelled attempt waits for its normal next opportunity (once)")
	var late := RunnerRingSchedule.new(sane_rules(1.0), 3)
	late.advance(180.0)
	late.roll(true)
	late.advance(45.0)
	late.cancel_pending()
	check(near(late.next_roll_at, 255.0) and not late.is_due(), "a cancel after the anchor passed waits a full interval")
	done("schedule")


# -------------------------------------------------------------- rng streams --

func _test_rng_streams() -> void:
	var arena: Node = await new_arena(41, with_rules(rules_resource(1.0)))
	if not composed(arena):
		return
	var ring := ring_of(arena)
	prepare(arena)
	make_due(ring)
	var before := stream_states(arena)
	var own_before: int = ring.schedule.rng.state
	paused = true
	for index in range(8):
		ring.advance(STEP)
		if int(ring.phase) == PHASE_WARNING:
			break
	paused = false
	check(int(ring.phase) == PHASE_WARNING, "roll, plan and warning through the ring's own advance")
	var after := stream_states(arena)
	var moved: Array[String] = []
	for key: String in before:
		if str(before[key]) == "missing":
			moved.append(key + " (missing)")
		elif before[key] != after.get(key):
			moved.append(key)
	check(moved.is_empty(), "no other run stream moved (loot/Cure, gland, upgrade, reroll, Oasis, caravan, director, boss, area): %s" % str(moved))
	var reference := RandomNumberGenerator.new()
	reference.state = own_before
	reference.randf()
	check(ring.schedule.rng.state == reference.state and ring.schedule.rolls == 1, "exactly one draw of the ring's own stream")
	await to_title()
	done("rng_streams")


# ---------------------------------------------------------------- threshold --

func _test_threshold() -> void:
	var arena: Node = await new_arena(43, with_rules(rules_resource(1.0)))
	if not composed(arena):
		return
	var ring := ring_of(arena)
	# FIXTURE CLOCK BASELINE. new_arena() awaited real, unpaused PLAYING frames
	# while the scene composed, and the ring clock legitimately counted them
	# (a fresh run: never more than the run's own active time, no roll yet).
	# From here on every statement up to to_title() is synchronous and step()
	# advances the PAUSED tree explicitly, so no further real frame can add
	# time: the eligible-second marks below are exact, not tolerances.
	var base: float = ring.schedule.clock
	check(base >= 0.0 and base <= float(arena.elapsed_time) + 0.000001 and ring.schedule.rolls == 0
		and not ring.schedule.is_due() and near(ring.schedule.next_roll_at, 180.0),
		"fixture baseline: the composition frames credited %.3f s (run active time %.3f s), no roll, first at 180 s"
		% [base, float(arena.elapsed_time)])
	arena.bosses.schedule.next_event_time = 100000.0
	# A clean arena (ordinary spawning off) never rolls, but the clock runs.
	var quarters: int = floori((179.5 - base) / 0.25)
	step(arena, quarters, 0.25)
	var rest: float = 179.5 - float(ring.schedule.clock)
	if rest > 0.0:
		step(arena, 1, rest)
	check(near(ring.schedule.clock, 179.5, 0.01) and ring.schedule.rolls == 0 and not ring.schedule.is_due(),
		"179.5 eligible seconds: no opportunity yet (clock %.2f, baseline %.3f)" % [ring.schedule.clock, base])
	arena.director.spawning_enabled = true
	step(arena, 1, 0.25)
	check(ring.schedule.rolls == 0 and int(ring.phase) == PHASE_IDLE, "179.75 s: still no roll")
	step(arena, 1, 0.25)
	check(ring.schedule.rolls == 1 and ring.schedule.successes == 1, "180 s: exactly one roll")
	for index in range(12):
		if int(ring.phase) == PHASE_WARNING:
			break
		step(arena, 1)
	check(int(ring.phase) == PHASE_WARNING and ring.planned_count == 24
		and ring.schedule.frozen_count == 24 and absf(float(ring.schedule.accepted_run_time) - 180.0) < 0.5,
		"the first ring is accepted at 3:00 with 24 Runners")
	check(ring.schedule.rolls == 1, "planning frames never roll again")
	await to_title()
	done("threshold")


# --------------------------------------------------------------- full cycle --

func _test_full_cycle() -> void:
	var arena: Node = await new_arena(47, with_rules(rules_resource(1.0)))
	if not composed(arena):
		return
	var ring := ring_of(arena)
	prepare(arena)
	arena.elapsed_time = 200.0
	var transitions_before: int = arena.director.arrival_hold_transitions
	if not require(await to_warning(arena, ring), "the ring reaches its warning"):
		return
	var rules: RunnerRingRules = ring.rules
	var center: Vector3 = ring.center
	var feet: Vector3 = arena.player.global_position
	check(ring.planned_count == 24 and ring.slots.size() == 24 and int(arena.director.reserved_slots(OWNER)) == 24,
		"24 frozen slots, all 24 reserved in the director")
	var layout: RunnerRingLayout = ring.layout
	var geometry := true
	var spacing := true
	var probe := SiteProbe.new()
	probe.bind(arena.player)
	for index in range(ring.slots.size()):
		var point: Vector3 = ring.slots[index].point
		var distance := flat(point, center)
		if distance < layout.radius - RunnerRingLayout.RADIAL_SHIFT - 0.01 \
				or distance > layout.radius + RunnerRingLayout.RADIAL_SHIFT * 2.0 + 0.01 or layout.in_gap(point):
			geometry = false
		if flat(point, feet) < rules.slot_player_clearance or not probe.area_clear(point, rules.slot_probe_radius):
			geometry = false
		for other in range(index + 1, ring.slots.size()):
			if flat(point, ring.slots[other].point) < RunnerRingLayout.MIN_SLOT_GAP - 0.001:
				spacing = false
	check(geometry, "every slot: on the ring (%.2f m), outside the gap, out of contact, scenery-free" % layout.radius)
	check(spacing, "neighbouring slots keep their spacing")
	check(probe.path_clear(center, layout.escape_end, rules.escape_probe_radius),
		"a player-sized escape lane through the gap is clear")
	check(ring.visible_mark_count() == 24 and ring.visible_lane_count() == LANE_DASHES,
		"24 spawn marks and the dashed escape lane are visible")
	var banner: String = arena.hud.get_timed_text()
	check(banner.contains("RUNNER RING") and banner.contains("Run for the gap!") and not banner.contains("{"),
		"the HUD warning banner (%s)" % banner)
	check(ring.live.is_empty() and not bool(arena.director.is_arrival_held()), "warning: no Runner yet, ordinary arrivals not held")
	check(not ring.activity_block_reason().is_empty(), "a running ring reports a scripted activity")
	# The ring is frozen: the player moves, the centre and slots do not.
	# Warning time actually credited is summed per frame (min(delta, 0.25)).
	var credited := 0.0
	var first_slot: Vector3 = ring.slots[0].point
	arena.player.global_position = feet + Vector3(3.0, 0.0, 0.0)
	step(arena, 1)
	credited += STEP
	check(ring.center == center and (ring.slots[0].point as Vector3) == first_slot, "the ring never follows the player")
	# A hitch credits at most MAX_STEP of the warning.
	var left: float = ring.warning_left
	step(arena, 1, 5.0)
	credited += 0.25
	check(int(ring.phase) == PHASE_WARNING and near(ring.warning_left, left - 0.25, 0.001),
		"a 5 s frame credits only 0.25 s of the warning")
	var spawned_frames: Array[int] = []
	var previous := 0
	var held_frames := 0
	var ordinary_in_batch := 0
	var credited_at_first_spawn := -1.0
	var max_live := 0
	for index in range(400):
		var was_warning := int(ring.phase) == PHASE_WARNING
		var director_before: int = arena.director.spawned_count
		step(arena, 1)
		if was_warning:
			credited += STEP
		var ring_delta := int(ring.spawned_total) - previous
		if ring_delta > 0 and credited_at_first_spawn < 0.0:
			credited_at_first_spawn = credited
		# While the hold is still on at the end of a frame, the director ran
		# held in that frame: every new actor must be the ring's own.
		if int(ring.phase) == PHASE_SPAWNING and bool(arena.director.is_arrival_held()):
			held_frames += 1
			ordinary_in_batch += int(arena.director.spawned_count) - director_before - ring_delta
		spawned_frames.append(ring_delta)
		previous = int(ring.spawned_total)
		max_live = maxi(max_live, int(arena.director.live_enemy_count()))
		if int(ring.phase) == PHASE_ACTIVE:
			break
	check(credited_at_first_spawn >= rules.warning_seconds - 0.001,
		"the first Runner appeared only after the full 1.5 s warning (%.3f s credited)" % credited_at_first_spawn)
	var per_frame_ok := true
	for count in spawned_frames:
		if count > rules.spawns_per_frame:
			per_frame_ok = false
	check(per_frame_ok and int(ring.max_spawns_per_frame) <= 4, "at most 4 Runners per frame (%s)" % str(spawned_frames))
	check(int(ring.phase) == PHASE_ACTIVE and ring.spawned_total == 24 and ring.live.size() == 24,
		"all 24 Runners were created; the event is ACTIVE")
	check(held_frames >= 1 and ordinary_in_batch == 0, "no ordinary arrival while the batch held the director (%d held frames)" % held_frames)
	check(not bool(arena.director.is_arrival_held()) and int(arena.director.reserved_slots(OWNER)) == 0
		and int(arena.director.arrival_hold_transitions) - transitions_before == 2,
		"the hold covered only the batch and was released; nothing stays reserved")
	check(max_live <= 240, "the hard cap held every frame (max %d)" % max_live)
	check(ring.visible_mark_count() == 0 and ring.visible_lane_count() == 0, "the marks are gone after the release")
	var actors: Array = ring.live_actors()
	var faithful := true
	var budget: SpawnBudget = arena.director.model
	for enemy: Node3D in actors:
		if StringName(enemy.definition.id) != &"runner" or bool(enemy.get("is_elite")):
			faithful = false
		# Director-scaled ordinary XP (the run time moved a few frames since).
		if absi(int(enemy.get_xp_reward()) - budget.xp_for(enemy.definition.xp_reward, arena.elapsed_time, false)) > 1 \
				or int(enemy.get("xp_reward_override")) < 0:
			faithful = false
		var on_slot := false
		for slot: Dictionary in ring.slots:
			if flat(enemy.global_position, slot.point) < 0.05:
				on_slot = true
		faithful = faithful and on_slot
	check(faithful and actors.size() == 24, "ordinary, director-scaled Runners standing on their announced slots")
	check(arena.hud.get_timed_text().contains("Runner ring: break through"), "the short objective line after the release")
	# Ordinary arrivals resume after the batch (no permanent suspension).
	var resumed_before: int = arena.director.spawned_count
	step(arena, 1200)
	check(int(arena.director.spawned_count) > resumed_before, "ordinary arrivals resumed after the batch")
	check(not arena.hud.get_timed_text().contains("Runner ring"), "the objective line hides on its own")
	# Genuine deaths pay the ordinary rewards exactly once. A kill DROPS its
	# XP as a GROUND Mutation Shard (MutationShardModel: dropped_total and
	# pending_xp() rise by it); nothing is granted until the shard is
	# collected (total_owed() is COLLECTED-but-ungranted XP, collected_total
	# and the RunState XP stay put). The kills below are synchronous (no frame
	# in between), so no shard can be collected meanwhile.
	var kills_before: int = arena.kill_count
	var ledger: MutationShardModel = arena.shards.model
	var dropped_before: int = ledger.dropped_total
	var pending_before: int = ledger.pending_xp()
	var drops_before: int = ledger.drops
	var collected_before: int = ledger.collected_total
	var owed_before: int = ledger.total_owed()
	var run_xp_before: int = arena.run_state.xp
	var run_total_before: int = arena.run_state.total_xp
	var level_before: int = arena.run_state.level
	var xp_sum := 0
	actors = ring.live_actors()
	for index in range(12):
		xp_sum += int(actors[index].get_xp_reward())
		kill(actors[index])
	check(arena.kill_count == kills_before + 12 and ring.kills_seen == 12, "12 genuine kills through take_hit")
	check(xp_sum > 0 and ledger.dropped_total - dropped_before == xp_sum and ledger.pending_xp() - pending_before == xp_sum
		and ledger.drops - drops_before == 12,
		"each kill dropped exactly its ordinary XP Shard on the ground (%d XP: dropped +%d, pending +%d, %d drops)"
		% [xp_sum, ledger.dropped_total - dropped_before, ledger.pending_xp() - pending_before, ledger.drops - drops_before])
	check(ledger.collected_total == collected_before and ledger.total_owed() == owed_before
		and int(arena.run_state.xp) == run_xp_before and int(arena.run_state.total_xp) == run_total_before
		and int(arena.run_state.level) == level_before, "no XP is granted directly by a kill (only collecting the Shard grants it)")
	check(ledger.is_conserved(), "the Shard ledger stays conserved (dropped == ground + collected)")
	actors[0].defeated.emit(actors[0])
	check(arena.kill_count == kills_before + 12 and ring.kills_seen == 12, "a replayed death counts nothing")
	check(ledger.dropped_total - dropped_before == xp_sum and ledger.pending_xp() - pending_before == xp_sum
		and ledger.drops - drops_before == 12, "a replayed death drops no second Shard")
	check(int(ring.phase) == PHASE_ACTIVE, "spawn completion and half the kills never end the event")
	for index in range(12, actors.size()):
		remove(actors[index])
	step(arena, 1)
	check(ring.removals_seen == 12 and arena.kill_count == kills_before + 12, "12 normal removals pay nothing")
	check(ring.spawned_total == 24, "removed Runners are never re-queued")
	check(int(ring.phase) == PHASE_IDLE and ring.schedule.ends == 1 and ring.events_ended == 1,
		"the event ends when its own Runners are dead or removed")
	var ended: float = ring.schedule.ended_clock
	check(near(ring.schedule.next_roll_at, ended + 120.0, 0.001), "the cooldown is measured from that end")
	check(ring.activity_block_reason().is_empty(), "no scripted activity after the end")
	# 120 s cooldown, then a repeat with a frozen larger count. Ordinary
	# spawning is switched off meanwhile so 2 minutes of arrivals cannot fill
	# the cap (that would only defer the ring, see `cap`); the due opportunity
	# then waits as ONE opportunity until spawning is back.
	arena.elapsed_time = 400.0
	arena.director.spawning_enabled = false
	step(arena, 476, 0.25)
	check(ring.schedule.rolls == 1 and not ring.schedule.is_due(),
		"no opportunity during the 120 s cooldown (clock %.2f, end %.2f)" % [ring.schedule.clock, ended])
	step(arena, 8, 0.25)
	check(ring.schedule.rolls == 1 and ring.schedule.is_due() and ring.schedule.clock >= ended + 120.0,
		"after 120 s the opportunity is due but waits while gameplay forbids it")
	arena.director.spawning_enabled = true
	for index in range(40):
		if int(ring.phase) == PHASE_WARNING:
			break
		step(arena, 1)
	check(ring.schedule.rolls == 2 and int(ring.phase) == PHASE_WARNING and ring.planned_count == 32,
		"then exactly one roll: a 32-Runner ring at 6:4x")
	arena.elapsed_time = 700.0
	if require(await to_active(arena, ring), "the second ring is released"):
		check(ring.spawned_total == 24 + 32 and ring.live.size() == 32 and ring.schedule.frozen_count == 32,
			"the requested count stayed frozen at 32 while the run passed 10:00")
	kill_all(ring)
	step(arena, 1)
	check(ring.schedule.ends == 2 and ring.events_ended == 2 and ring.events_started == 2, "the repeat ended normally")
	await to_title()
	done("full_cycle")


# ---------------------------------------------------------------------- cap --

func _test_cap() -> void:
	var arena: Node = await new_arena(53, with_rules(rules_resource(1.0)))
	if not composed(arena):
		return
	var ring := ring_of(arena)
	prepare(arena)
	arena.elapsed_time = 200.0
	var fillers := fill(arena, 230)
	check(int(arena.director.live_enemy_count()) == 230, "230 ordinary actors live")
	make_due(ring)
	step(arena, 1)
	check(ring.schedule.rolls == 1 and ring.schedule.is_pending() and ring.capacity_failures == 1
		and int(ring.phase) == PHASE_IDLE and int(arena.director.reserved_slot_total()) == 0,
		"10 free slots < 24: ONE pending attempt, no warning, nothing reserved")
	var max_live := 0
	for index in range(15 * 60):
		step(arena, 1)
		max_live = maxi(max_live, int(arena.director.live_enemy_count()))
	check(ring.schedule.lapses == 1 and ring.schedule.rolls == 1 and ring.capacity_failures == 1 + ring.rules.max_pending_retries
		and ring.live.is_empty() and ring.events_started == 0, "bounded retries (1 + %d), then the attempt lapsed; one roll" % ring.rules.max_pending_retries)
	var evicted := 0
	for ref: WeakRef in fillers:
		if ref.get_ref() == null:
			evicted += 1
	check(evicted == 0 and max_live <= 240, "nothing was evicted for the ring; the cap held (max %d)" % max_live)
	# Free room, then a ring is accepted and reserves its slots.
	for index in range(80):
		var ref: WeakRef = fillers[index]
		remove(ref.get_ref())
	if not require(await to_warning(arena, ring), "with room the ring is accepted"):
		return
	check(int(arena.director.reserved_slots(OWNER)) == 24
		and int(arena.director.free_slots()) == maxi(0, 240 - int(arena.director.live_enemy_count()) - 24),
		"the 24 slots are reserved against the hard cap")
	# Concurrent unreserved scripted spawns are refused at live + reserved = 240.
	var walker := load(WALKER) as EnemyDefinition
	var extra := 0
	for index in range(120):
		if arena.director.spawn_definition(walker, {}, arena.player.global_position + Vector3(30.0, 0.0, float(index % 9))) == null:
			break
		extra += 1
	check(int(arena.director.live_enemy_count()) + 24 == 240, "unreserved spawns stop at live + reserved = 240 (%d added)" % extra)
	# Ring creation AT the cap: every reserved Runner is admitted, never more than 240.
	max_live = 0
	for index in range(240):
		step(arena, 1)
		max_live = maxi(max_live, int(arena.director.live_enemy_count()))
		if int(ring.phase) == PHASE_ACTIVE:
			break
	check(ring.live.size() == 24 and int(arena.director.live_enemy_count()) == 240 and max_live <= 240,
		"the whole ring was admitted at the cap (240 live, max %d)" % max_live)
	kill_all(ring)
	step(arena, 1)
	check(int(ring.phase) == PHASE_IDLE, "the ring ended")
	# Corpses stay in the tree while their (paused) death animation would run,
	# so free real room for the next ring by removing more ordinary fillers.
	for index in range(80, 130):
		var ref: WeakRef = fillers[index]
		remove(ref.get_ref())
	# Hard-cap contention (a boss/rescue path took slots): wait, then drop.
	if not require(await to_warning(arena, ring), "a further ring is accepted"):
		return
	var live_before: int = arena.director.live_enemy_count()
	arena.director.max_enemies = live_before + 10
	var dropped_before: int = ring.slots_dropped
	for index in range(400):
		step(arena, 1)
		if int(ring.phase) != PHASE_WARNING and int(ring.phase) != PHASE_SPAWNING:
			break
	check(ring.cap_waits > 0 and ring.slots_dropped - dropped_before == 14 and ring.live.size() == 10
		and int(arena.director.live_enemy_count()) == live_before + 10, "the hard cap is never overrun: 10 admitted, 14 dropped after the wait")
	check(not bool(arena.director.is_arrival_held()) and int(arena.director.reserved_slot_total()) == 0,
		"hold and reservation released after the drop")
	arena.director.max_enemies = 240
	kill_all(ring)
	step(arena, 1)
	check(int(ring.phase) == PHASE_IDLE, "the partial ring ends with its real Runners")
	await to_title()
	done("cap")


# ------------------------------------------------------------ boss priority --

func _test_boss_priority() -> void:
	var arena: Node = await new_arena(59, with_rules(rules_resource(1.0)))
	if not composed(arena):
		return
	var ring := ring_of(arena)
	prepare(arena)
	arena.elapsed_time = 200.0
	check(ring.allows_boss_advance(), "the ring never holds the boss schedule (IDLE)")
	if not require(await to_warning(arena, ring), "warning before the boss"):
		return
	check(ring.allows_boss_advance(), "the ring never holds the boss schedule (WARNING)")
	arena.bosses.debug_force_event(arena.elapsed_time)
	step(arena, 1)
	check(bool(arena.bosses.is_event_active()), "the boss warning starts on time")
	check(int(ring.phase) == PHASE_IDLE and ring.events_cancelled == 1 and ring.live.is_empty()
		and ring.schedule.ends == 1 and ring.last_cancel_reason == &"boss_event", "a boss cancels the unspawned warning")
	check(not bool(arena.director.is_arrival_held()) and int(arena.director.reserved_slot_total()) == 0
		and ring.visible_mark_count() == 0, "hold, reservation and marks released")
	check(near(ring.schedule.next_roll_at, ring.schedule.ended_clock + 120.0, 0.001), "the cooldown starts at the cancellation")
	make_due(ring)
	var rolls: int = ring.schedule.rolls
	step(arena, 120)
	check(ring.schedule.rolls == rolls and ring.schedule.blocked_checks > 0 and ring.schedule.is_due(),
		"during the boss event a due opportunity waits without rolling")
	if not require(await defeat_boss(arena), "the boss was genuinely defeated"):
		return
	arena.bosses.schedule.next_event_time = 100000.0
	step(arena, 3)
	check(ring.schedule.rolls == rolls + 1, "after the boss: exactly ONE roll")
	# A partial batch cancelled by the boss keeps its real Runners.
	for index in range(30):
		if int(ring.phase) == PHASE_WARNING:
			break
		step(arena, 1)
	if not require(int(ring.phase) == PHASE_WARNING, "second warning"):
		return
	for index in range(200):
		step(arena, 1)
		if int(ring.spawned_total) >= 8:
			break
	var spawned: int = ring.spawned_total
	check(spawned >= 8 and spawned < 24 and int(ring.phase) == PHASE_SPAWNING, "a partial batch (%d)" % spawned)
	var kills_before: int = arena.kill_count
	arena.bosses.debug_force_event(arena.elapsed_time)
	step(arena, 1)
	check(int(ring.phase) == PHASE_ACTIVE and ring.live.size() == spawned and ring.spawned_total == spawned
		and ring.events_cancelled == 2, "the boss drops the unspawned slots; the real Runners stay tracked")
	check(not bool(arena.director.is_arrival_held()) and int(arena.director.reserved_slot_total()) == 0,
		"ordinary spawn controls restored at once")
	check(arena.kill_count == kills_before, "the cancellation awards no kill")
	step(arena, 60)
	check(int(ring.phase) == PHASE_ACTIVE and ring.spawned_total == spawned, "nothing more spawns under the boss")
	check(kill_all(ring) == spawned and arena.kill_count == kills_before + spawned, "their genuine deaths still pay normally")
	step(arena, 1)
	check(int(ring.phase) == PHASE_IDLE and near(ring.schedule.next_roll_at, ring.schedule.ended_clock + 120.0, 0.001),
		"the partial event ends with its last Runner; the cooldown starts there")
	await defeat_boss(arena)
	arena.bosses.schedule.next_event_time = 100000.0
	# A pending attempt is cancelled by a boss (no retry storm).
	arena.director.max_enemies = maxi(1, int(arena.director.live_enemy_count()) + 5)
	make_due(ring)
	step(arena, 1)
	check(ring.schedule.is_pending(), "capacity blocks: one pending attempt")
	rolls = ring.schedule.rolls
	arena.bosses.debug_force_event(arena.elapsed_time)
	step(arena, 300)
	check(not ring.schedule.is_pending() and ring.schedule.cancels >= 1 and ring.schedule.rolls == rolls
		and int(ring.phase) == PHASE_IDLE, "the boss cancels the pending attempt; no reroll")
	arena.director.max_enemies = 240
	await defeat_boss(arena)
	# A due scheduled boss blocks too.
	arena.bosses.schedule.next_event_time = arena.elapsed_time
	check(ring.permission_reason() == &"boss_due", "a due scheduled boss blocks a new ring")
	arena.bosses.schedule.next_event_time = 100000.0
	await to_title()
	done("boss_priority")


# ------------------------------------------------------------------ caravan --

func _test_caravan() -> void:
	var arena: Node = await new_arena(61, with_rules(rules_resource(1.0)))
	if not composed(arena):
		return
	var ring := ring_of(arena)
	var shelter := caravan(arena)
	prepare(arena)
	arena.elapsed_time = 200.0
	if not require(shelter != null and reveal_caravan(arena), "the caravan is revealed (unaccepted)"):
		return
	check(ring.permission_reason().is_empty(), "an available but unaccepted caravan blocks nothing")
	arena.player.global_position = shelter.get_approach_point()
	if not require(await to_warning(arena, ring), "a ring starts beside the revealed wagon"):
		return
	var reason := LocText.translate("A Runner ring is closing in. Survive it first.")
	var refused: int = shelter.interactions_refused
	check(not shelter.try_interaction() and int(shelter.interactions_refused) == refused + 1
		and not shelter.model.has_offer() and int(arena.flow_state) == FLOW_PLAYING, "the caravan card does not open during the ring")
	check(String(arena.hud.get_toast_text()).contains(reason), "the toast names the ring (%s)" % arena.hud.get_toast_text())
	check(LocText.translate(shelter.block_reason()) == reason, "the caravan's block reason is the ring's localized reason")
	gl.set_locale_now("de")
	await frames(2)
	var german := LocText.translate("A Runner ring is closing in. Survive it first.")
	check(german != "A Runner ring is closing in. Survive it first." and LocText.translate(shelter.block_reason()) == german,
		"German reason: %s" % german)
	gl.set_locale_now("en")
	await frames(1)
	if require(await to_active(arena, ring), "the ring is released"):
		check(not shelter.try_interaction(), "still refused while the ring's Runners live")
	kill_all(ring)
	step(arena, 1)
	check(int(ring.phase) == PHASE_IDLE and shelter.block_reason().is_empty(), "after the ring the caravan is free")
	# The caravan is accepted; a pending ring attempt is cancelled and no new
	# ring rolls while its route runs.
	arena.director.max_enemies = maxi(1, int(arena.director.live_enemy_count()) + 5)
	make_due(ring)
	step(arena, 1)
	check(ring.schedule.is_pending(), "a ring attempt is pending (capacity)")
	var cancels: int = ring.schedule.cancels
	arena.director.max_enemies = 240
	arena.player.global_position = shelter.get_approach_point()
	root.gui_release_focus()
	if not require(shelter.try_interaction(), "the caravan card opens"):
		return
	await frames(4)
	check(int(arena.flow_state) == FLOW_ENCOUNTER, "the real card is open")
	shelter.choose(shelter.model.token, &"accept")
	await frames(3)
	if not require(shelter.route != null and int(arena.flow_state) == FLOW_PLAYING, "the caravan route started"):
		return
	check(not shelter.activity_block_reason().is_empty(), "an accepted route is a scripted activity")
	step(arena, 1)
	check(ring.schedule.cancels == cancels + 1 and not ring.schedule.is_pending(), "the pending ring attempt was cancelled")
	var rolls: int = ring.schedule.rolls
	make_due(ring)
	step(arena, 120)
	check(ring.schedule.rolls == rolls and ring.permission_reason() == &"other_activity"
		and int(ring.phase) == PHASE_IDLE and ring.live.is_empty(), "no ring rolls or starts during the caravan route")
	await to_title()
	done("caravan")


# ---------------------------------------------------------------- placement --

func _test_placement() -> void:
	var arena: Node = await new_arena(67, with_rules(rules_resource(1.0)))
	if not composed(arena):
		return
	var rules := sane_rules(1.0)
	var feet: Vector3 = arena.player.global_position
	var probe := SiteProbe.new()
	probe.bind(arena.player)
	var plan := func(count: int) -> RunnerRingLayout:
		var layout := RunnerRingLayout.new()
		layout.begin(feet, count, rules, Rect2(), [], 0.0)
		for index in range(40):
			if layout.step(probe, rules.plan_queries_per_frame):
				break
		return layout
	var open: RunnerRingLayout = plan.call(40)
	check(open.succeeded() and open.slots.size() == 40 and near(open.radius, 11.0, 0.01)
		and open.max_frame_queries <= rules.plan_queries_per_frame and open.frames <= 4,
		"open sand: 40 slots on 11 m, <= 48 queries per frame, %d frames" % open.frames)
	check(near(open.step_angle * open.radius, 1.512, 0.01), "40 Runners: 1.51 m between neighbouring slots")
	var nominal: Array[Vector3] = open.slots.duplicate()
	# Real cacti on four nominal slots: alternates are used, every slot clear.
	var cactus_scene := load(CACTUS_SCENE) as PackedScene
	var cacti: Array[Node3D] = []
	for index: int in [3, 11, 22, 35]:
		var cactus := cactus_scene.instantiate() as Node3D
		arena.add_child(cactus)
		cactus.global_position = Vector3(nominal[index].x, 0.0, nominal[index].z)
		cacti.append(cactus)
	await physics(3)
	probe.bind(arena.player)
	check(not probe.area_clear(nominal[3], rules.slot_probe_radius), "the probe sees the real cactus on slot 3")
	var dodged: RunnerRingLayout = plan.call(40)
	var all_clear := dodged.succeeded() and dodged.slots.size() == 40
	if all_clear:
		for point: Vector3 in dodged.slots:
			if not probe.area_clear(point, rules.slot_probe_radius) or dodged.in_gap(point):
				all_clear = false
	check(all_clear, "with cacti on four slots every slot moved to a clear alternate")
	for cactus in cacti:
		cactus.queue_free()
	cacti.clear()
	# A dense cactus band over every slot candidate (9.2 .. 14.6 m), with the
	# escape lane at 0 rad left open: the SLOTS stage fails -> defer.
	for ring_radius: float in [9.2, 10.4, 11.6, 12.8, 14.0, 15.2]:
		var count := int(ceil(TAU * ring_radius / 1.4))
		for index in range(count):
			var angle := TAU * float(index) / float(count)
			if absf(angle_difference(angle, 0.0)) < 0.3:
				continue
			var cactus := cactus_scene.instantiate() as Node3D
			arena.add_child(cactus)
			cactus.global_position = Vector3(feet.x + cos(angle) * ring_radius, 0.0, feet.z + sin(angle) * ring_radius)
			cacti.append(cactus)
	await physics(3)
	probe.bind(arena.player)
	var blocked: RunnerRingLayout = plan.call(24)
	check(blocked.stage == RunnerRingLayout.Stage.FAILED and blocked.failure.contains("slot")
		and blocked.max_frame_queries <= rules.plan_queries_per_frame,
		"a cactus band over every slot defers the ring (%s)" % blocked.failure)
	for cactus in cacti:
		cactus.queue_free()
	cacti.clear()
	await physics(3)
	# A real wall ring at 6 m with ONE narrow opening at 90 degrees.
	var wall := _wall_ring(arena, feet, 6.0, PI * 0.5)
	await physics(3)
	probe.bind(arena.player)
	var narrow: RunnerRingLayout = plan.call(24)
	check(narrow.succeeded() and absf(angle_difference(narrow.gap_angle, PI * 0.5)) < 0.01,
		"the gap goes through the only opening (%.3f rad)" % narrow.gap_angle)
	check(narrow.succeeded() and probe.path_clear(feet, narrow.escape_end, rules.escape_probe_radius),
		"the escape lane through the opening is demonstrably clear for a player-sized body")
	wall.queue_free()
	await physics(2)
	var closed := _wall_ring(arena, feet, 6.0, INF)
	await physics(3)
	probe.bind(arena.player)
	var sealed: RunnerRingLayout = plan.call(24)
	check(sealed.stage == RunnerRingLayout.Stage.FAILED and sealed.failure.contains("escape"),
		"a closed wall: no reachable exit, the plan fails (%s)" % sealed.failure)
	# The real encounter defers: retries, lapse, never a warning or an actor.
	var ring := ring_of(arena)
	prepare(arena)
	arena.elapsed_time = 200.0
	make_due(ring)
	var max_queries := 0
	var warned := false
	for index in range(16 * 60):
		step(arena, 1)
		max_queries = maxi(max_queries, int(ring.max_queries_per_frame))
		if int(ring.phase) == PHASE_WARNING:
			warned = true
	check(not warned and ring.plan_failures >= 1 and ring.schedule.lapses == 1 and ring.events_started == 0
		and ring.live.is_empty() and ring.visible_mark_count() == 0,
		"a sealed player gets no ring: bounded retries, then the attempt lapsed")
	check(max_queries <= rules.plan_queries_per_frame + 2, "planning stayed within its per-frame query budget (%d)" % max_queries)
	closed.queue_free()
	await to_title()
	done("placement")


func _wall_ring(arena: Node, center: Vector3, radius: float, opening: float) -> StaticBody3D:
	# Real static scenery on world layer 1: 40 tangent wall boxes around
	# `center`; the three boxes nearest `opening` are left out (INF = closed).
	var body := StaticBody3D.new()
	body.collision_layer = 1
	body.collision_mask = 0
	arena.add_child(body)
	body.global_position = Vector3(center.x, 0.0, center.z)
	var segments := 40
	for index in range(segments):
		var angle := TAU * float(index) / float(segments)
		if is_finite(opening) and absf(angle_difference(angle, opening)) < TAU / float(segments) * 1.5:
			continue
		var shape := CollisionShape3D.new()
		var box := BoxShape3D.new()
		box.size = Vector3(0.4, 2.0, 1.1)
		shape.shape = box
		body.add_child(shape)
		shape.position = Vector3(cos(angle) * radius, 1.0, sin(angle) * radius)
		shape.rotation = Vector3(0.0, -angle, 0.0)
	return body


# --------------------------------------------------------- telegraph safety --

func _test_telegraph_safety() -> void:
	var arena: Node = await new_arena(71, with_rules(rules_resource(1.0)))
	if not composed(arena):
		return
	var ring := ring_of(arena)
	prepare(arena)
	arena.elapsed_time = 200.0
	if not require(await to_warning(arena, ring), "warning"):
		return
	var rules: RunnerRingRules = ring.rules
	# Scenery appears on slot 6 after the warning was accepted.
	var cactus := (load(CACTUS_SCENE) as PackedScene).instantiate() as Node3D
	arena.add_child(cactus)
	var blocked_point: Vector3 = ring.slots[6].point
	cactus.global_position = Vector3(blocked_point.x, 0.0, blocked_point.z)
	await physics(3)
	# The player walks onto the LAST slot's mark.
	var last: int = ring.slots.size() - 1
	arena.player.global_position = ring.slots[last].point
	var retelegraph_frame := -1
	var spawn_frame := -1
	var unsafe := false
	for index in range(400):
		step(arena, 1)
		var slot6: Dictionary = ring.slots[6] if ring.slots.size() > 6 else {}
		if retelegraph_frame < 0 and not slot6.is_empty() and int(slot6.state) == SLOT_RETELEGRAPH:
			retelegraph_frame = index
			check(ring.visible_mark_count() >= 1, "the re-planned slot shows a new mark")
		if retelegraph_frame >= 0 and spawn_frame < 0 and not slot6.is_empty() and int(slot6.state) == SLOT_SPAWNED:
			spawn_frame = index
		for enemy: Node3D in ring.live_actors():
			if flat(enemy.global_position, arena.player.global_position) < rules.slot_player_clearance - 0.01:
				unsafe = true
		if int(ring.phase) == PHASE_ACTIVE:
			break
	check(not unsafe, "no Runner ever appeared in contact range of the player")
	check(int(ring.slots_dropped) >= 1, "the mark under the player was dropped (no safe replacement near the player)")
	check(retelegraph_frame >= 0 and int(ring.slots_replanned) >= 1, "scenery on a mark: re-planned and re-telegraphed")
	check(spawn_frame >= 0 and float(spawn_frame - retelegraph_frame) * STEP >= rules.retelegraph_seconds - STEP - 0.001,
		"the replacement spawned only after its own warning (%d frames)" % (spawn_frame - retelegraph_frame))
	var probe := SiteProbe.new()
	probe.bind(arena.player)
	var clear := true
	for enemy: Node3D in ring.live_actors():
		if not probe.area_clear(Vector3(enemy.global_position.x, blocked_point.y, enemy.global_position.z), 0.3):
			clear = false
	check(clear, "no Runner stands inside scenery")
	check(int(ring.max_spawns_per_frame) <= 4 and int(ring.max_queries_per_frame)
		<= rules.plan_queries_per_frame + rules.spawns_per_frame * 2 * (1 + RunnerRingLayout.REPLAN_CANDIDATES * 2),
		"bounded admissions (%d) and queries (%d) per frame" % [ring.max_spawns_per_frame, ring.max_queries_per_frame])
	check(int(arena.director.reserved_slot_total()) == 0 and not bool(arena.director.is_arrival_held()),
		"dropped slots released their reservation")
	await to_title()
	done("telegraph_safety")


# ---------------------------------------------------------------- lifecycle --

func _test_lifecycle() -> void:
	var arena: Node = await new_arena(73, with_rules(rules_resource(1.0)))
	if not composed(arena):
		return
	var ring := ring_of(arena)
	prepare(arena)
	arena.elapsed_time = 200.0
	if not require(await to_warning(arena, ring), "warning"):
		return
	# Pause and a choice freeze the warning and the clock.
	var left: float = ring.warning_left
	var clock: float = ring.schedule.clock
	arena.toggle_pause()
	await create_timer(0.3, true, false, true).timeout
	check(near(ring.warning_left, left) and near(ring.schedule.clock, clock), "the pause menu freezes warning and clock")
	arena.toggle_pause()
	await frames(1)
	paused = true
	left = ring.warning_left
	clock = ring.schedule.clock
	arena.run_state.add_xp(arena.run_state.xp_to_next_level())
	arena.check_level_up()
	step(arena, 60)
	check(int(arena.flow_state) == FLOW_UPGRADE and near(ring.warning_left, left) and near(ring.schedule.clock, clock),
		"an upgrade choice freezes it too")
	paused = false
	await settle(arena)
	# Travel during the warning cancels it; the Cistern is excluded and frozen.
	var trial := trial_of(arena)
	var trial_script := load(TRIAL_SCRIPT) as GDScript
	var trial_phases: Dictionary = trial_script.Phase if trial_script != null else {}
	if not require(trial != null and int(trial_phases.get("IDLE", -1)) == TRIAL_IDLE
			and int(trial_phases.get("ABORTED", -1)) == TRIAL_ABORTED and int(trial.phase) == TRIAL_IDLE,
			"the Cistern trial is composed and untouched; the suite's trial phase literals match it"):
		return
	var surface_spawning: bool = arena.director.spawning_enabled
	check(await travel(arena), "the real travel to the Cistern starts")
	check(arena.get_area_id() == &"cistern", "travelled to the Cistern")
	step(arena, 1)
	check(int(trial.phase) == TRIAL_ABORTED and int(trial.reward_claims) == 0 and not bool(trial.blocks_return()),
		"the genuine trial pipeline aborted on arrival (no reward, return unsealed)")
	check(int(ring.phase) == PHASE_IDLE and ring.live.is_empty() and ring.visible_mark_count() == 0
		and not bool(arena.director.is_arrival_held()) and int(arena.director.reserved_slot_total()) == 0
		and ring.last_cancel_reason == &"off_area", "going off-area cancels the unspawned warning safely")
	clock = ring.schedule.clock
	make_due(ring)
	var rolls: int = ring.schedule.rolls
	step(arena, 240)
	check(near(ring.schedule.clock, clock) and ring.schedule.rolls == rolls and not ring.is_eligible_area(),
		"Cistern: the ring clock is frozen and nothing rolls")
	check(await travel(arena), "the real return travel starts")
	check(arena.get_area_id() == &"surface", "back on the surface")
	check(surface_spawning and bool(arena.director.spawning_enabled) == surface_spawning
		and ring.permission_reason().is_empty() and ring.is_eligible_area(),
		"the return restored ordinary spawning: the ring may roll again (%s)" % String(ring.permission_reason()))
	# Travel during a live ring: travel clean-up removes the Runners (no reward).
	if require(await to_warning(arena, ring), "warning on the surface again") and require(await to_active(arena, ring), "released"):
		var kills_before: int = arena.kill_count
		var ends_before: int = ring.schedule.ends
		var removals_before: int = ring.removals_seen
		var spawned: int = ring.live.size()
		check(spawned > 0, "a live ring is on the surface before the travel (%d Runners)" % spawned)
		check(await travel(arena), "the real travel with a live ring starts")
		step(arena, 1)
		check(ring.live.is_empty() and ring.removals_seen - removals_before == spawned and arena.kill_count == kills_before
			and ring.schedule.ends == ends_before + 1, "travel clean-up ends the ring without kills or rewards")
		check(await travel(arena), "the second return travel starts")
		check(arena.get_area_id() == &"surface" and bool(arena.director.spawning_enabled),
			"back on the surface with ordinary spawning")
	# RESULT mid-batch: nothing more spawns, a late death counts nothing.
	if require(await to_warning(arena, ring), "warning before the result"):
		for index in range(200):
			step(arena, 1)
			if int(ring.spawned_total) > 0 and int(ring.phase) == PHASE_SPAWNING:
				break
		var spawned_total: int = ring.spawned_total
		var survivors: Array = ring.live_actors()
		arena.finish_run(false)
		await frames(4)
		check(int(arena.flow_state) == FLOW_RESULT and not bool(arena.director.is_arrival_held())
			and int(arena.director.reserved_slot_total()) == 0, "the result releases hold and reservation")
		ring.advance(STEP)
		check(ring.spawned_total == spawned_total and ring.visible_mark_count() == 0, "nothing spawns after the result")
		var kills: int = arena.kill_count
		var seen: int = ring.kills_seen
		if not survivors.is_empty():
			kill(survivors[0])
		check(arena.kill_count == kills and ring.kills_seen == seen, "a late death after the result counts nothing")
	# Restart: fresh state; the old node is freed. The old schedule object is
	# kept (RefCounted, no node) to prove the new run never reuses it.
	var old_ref: WeakRef = weakref(ring)
	var old_schedule: RunnerRingSchedule = ring.schedule
	var old_clock: float = old_schedule.clock
	arena = await new_arena(73, with_rules(rules_resource(1.0)))
	if not composed(arena):
		return
	ring = ring_of(arena)
	# The old ring is freed at the end of a frame; the tree stays PAUSED for
	# these frames so the new run credits no further time while we wait.
	paused = true
	await frames(2)
	check(old_ref != null and old_ref.get_ref() == null, "Restart freed the old ring")
	# new_arena()'s composition frames were real unpaused PLAYING frames on
	# the surface, so the NEW ring's clock legitimately counted them. A clean
	# Restart = a new schedule that counted ONLY this run's own active time
	# (never more than the new arena's elapsed_time; the old ring had reached
	# old_clock) with no roll, token, end or moved opportunity carried over.
	var fresh: RunnerRingSchedule = ring.schedule
	check(fresh != null and not is_same(fresh, old_schedule) and fresh.clock >= 0.0
		and fresh.clock <= float(arena.elapsed_time) + 0.000001 and fresh.rolls == 0 and fresh.successes == 0
		and fresh.accepts == 0 and fresh.ends == 0 and fresh.event_token == 0 and fresh.ended_clock < 0.0
		and fresh.state == RunnerRingSchedule.State.WAITING and near(fresh.next_roll_at, 180.0)
		and int(ring.phase) == PHASE_IDLE and ring.live.is_empty() and int(ring.events_started) == 0
		and not bool(arena.director.is_arrival_held()) and int(arena.director.reserved_slot_total()) == 0,
		"Restart starts clean (clock %.3f of this run's %.3f active s; the old ring had %.3f s and %d rolls)"
		% [fresh.clock if fresh != null else -1.0, float(arena.elapsed_time), old_clock, old_schedule.rolls])
	paused = false
	# Another map: never eligible (clock frozen).
	var other_map := func(scene: Node) -> void:
		var node := scene.get_node_or_null("Encounters/RunnerRing")
		if node != null:
			node.set("map_id", &"another_map")
	arena = await new_arena(79, with_rules(rules_resource(1.0), other_map))
	if not composed(arena):
		return
	ring = ring_of(arena)
	prepare(arena)
	make_due(ring)
	step(arena, 120)
	check(not ring.is_eligible_area() and ring.schedule.rolls == 0 and ring.schedule.clock == 0.0, "another map never gets this ring")
	# Invalid configuration: never rolls.
	var broken := rules_resource(1.0)
	broken.enemy = load(BOSS_ENEMY)
	arena = await new_arena(83, with_rules(broken))
	if not composed(arena):
		return
	ring = ring_of(arena)
	prepare(arena)
	make_due(ring)
	step(arena, 60)
	check(not String(ring.configuration_error).is_empty() and ring.schedule.rolls == 0 and ring.live.is_empty(),
		"invalid data: a configuration error, never a ring (%s)" % ring.configuration_error)
	old_ref = weakref(ring)
	await to_title()
	await frames(2)
	check(old_ref != null and old_ref.get_ref() == null, "Title freed the ring")
	done("lifecycle")


# ---------------------------------------------------------- timed unchanged --

func _test_timed_unchanged() -> void:
	var arena: Node = await new_arena(89, Callable(), 1)
	if arena == null or not is_instance_valid(arena) or arena.get("timed_events") == null or arena.get("director") == null \
			or arena.get("hud") == null or not (arena.get("encounters") is Array):
		require(false, "a Timed Survival arena composes its timeline")
		return
	await frames(2)
	check(arena.encounters.is_empty() and arena.get_node_or_null("Encounters/RunnerRing") == null,
		"Timed Survival binds no Endless Runner ring")
	var schedule: TimedEventSchedule = arena.timed_events.model.schedule
	check(near(schedule.ring_seconds, 90.0) and schedule.ring_count == 18 and near(schedule.ring_radius, 11.0),
		"the fixed Timed ring keeps 1:30, 18 Runners, 11 m")
	arena.director.spawning_enabled = true
	arena.elapsed_time = 89.9
	step(arena, 12)
	check(arena.timed_events.model.phase_of(TimedEventModel.EVENT_RING) == TimedEventModel.Phase.WARNING
		and bool(arena.director.timeline_hold) and not bool(arena.director.is_arrival_held()),
		"the Timed ring warns at 90 s with its own timeline hold (the encounter hold is unused)")
	check(String(arena.hud.get_timed_text()).contains("Break through the circle!"), "its banner text is unchanged")
	await to_title()
	done("timed_unchanged")
