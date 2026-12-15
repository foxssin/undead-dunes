extends SceneTree

# ---------------------------------------------------------------------------
# RESONANCE ITEM PICKUPS: the existing Resonance buff (7 m, 30 active s, one
# run-owned owner) also pulls usable ground Cures and other ground Resonance
# Glands of the current area to the player. Headless; REAL arenas under all
# four persistence leases; the real input/locale/audio/progress files are
# compared by SHA-256 before and after (nothing is written to them).
#
#   pure rules    the shared motion rule (no overshoot, own floor height, the
#                 PULL_MAX_STEP cap, invalid input), the inclusive 7 m range,
#                 the model's gland flights (area filter, bounds clamp,
#                 landing, closed ledger, no random draw)
#   inactive      no buff: Cures and glands within 7 m never move; the first
#                 gland keeps its 0.75 m acquisition (0.8 m stays); taking
#                 one starts the buff, which pulls from the NEXT step only
#                 (bounded chain), and the pulled gland refreshes on arrival
#   radius        6.99 m flies, 7.01 m stays (Cure and gland); a pulled Cure
#                 is never stored at 7 m nor at the feet in the frame step:
#                 only the following physics overlap stores it, exactly once
#                 (pouch, statistics, `changed`, one cure_pickup voice)
#   pouch         a full healthy pouch starts nothing (position/age/lifetime
#                 untouched); a freed slot lets exactly the budget fly; an
#                 infection makes a Cure HEAL (not store), with one heal
#                 voice, one infection_cleared and the identity choice
#   identities    rescue Cure (identity cleared on collection, rescue
#                 statistics) and a reward chest's full-pouch Cure (boss
#                 source; no second award path)
#   eligibility   a Cure that becomes unusable mid-flight lands where it is
#                 (alive, ageing); two Cures at the feet with one slot: one
#                 stored, the other stays on the ground, never orbits the
#                 player, and flies again once a slot frees
#   glands        two pulled glands refresh twice (one sound each), never
#                 again for a consumed record
#   bad steps     NaN/INF/negative/zero steps move nothing; a reentrant
#                 advance() from a `changed` listener is refused (one step of
#                 motion only)
#   expiry        a large step is capped (4.5 m), a step straddling the buff
#                 expiry moves only its active share and lands everything;
#                 an expired gland/Cure is never collected (expiry wins)
#   freeze        pause (even with real unpaused frames) freezes flights and
#                 the buff; the OASIS modal pulls nothing
#   travel        flights are cancelled at the area change (positions and
#                 owners kept); nothing is pulled or collected off-area; the
#                 carried rescue Cure stays ONE node (not collected by the
#                 carry) and is pulled normally afterwards; a Cistern gland
#                 within 7 m is pulled and collected (replaces the old
#                 Shard-only expectation); the return resumes the pull; the
#                 trial-complete seam is applied only AFTER the real arrival
#                 and the one-shot home portal is still retired on return
#   SECURED       the finale lands every flight; SECURED neither pulls nor
#                 collects Cures/glands; the shard sweep leaves them alone
#   result        flights land, nothing moves or is collected afterwards;
#                 Restart starts without flights or buff
#   streams       genuine kills with the buff active advance the Cure and
#                 gland streams exactly once per roll; caps unchanged
#   oasis         Resonant Water (the real oasis claim) drives the SAME pull;
#                 the EN/DE/PL card line names Cures and glands
#   shard XP      shards collected during the pull pay their exact XP
# Waits are fixed step counts; no wall-clock promise is made. Test seams
# (documented where used): the gland's own cooldown, the buff's remaining
# time, an item's age, the pouch counters on run-owned models and the Cistern
# trial phase (set after the real arrival underground). Item probes take raw
# Variants and travel observers hold Cures through WeakRefs, so a collected
# (freed) pickup is never passed to a typed parameter or a lambda capture.
#
# Autoload-dependent production classes (the controllers) are reached only
# through the live arena at runtime, never named in this script.
#
# Run (from the project root, after a fresh import):
#   <godot_console.exe> --headless --path . --audio-driver Dummy \
#       --script res://tests/regression/resonance_item_pickups.gd
# Prints "RESONANCE ITEM PICKUPS checks=N failures=M"; exits 1 on failure.
# ---------------------------------------------------------------------------

const ARENA_SCENE := "res://scenes/run/arena.tscn"
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const WALKER := "res://data/enemies/walker.tres"
const OASIS_RULES := "res://data/run/standard_oasis_reward_rules.tres"
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
# Oasis catalogue (player health and damage, docs/ARCHITECTURE.md "Medkits"): mend_wounds is part
# of the pool now; listed so a test-only pool zeroes it like every other id.
const OASIS_IDS: Array[StringName] = [&"drink", &"supplies", &"fresh_insight", &"resonant_water",
	&"cleansing_spring", &"offering", &"swift_sands", &"suns_fury", &"desert_hunter", &"steady_pulse",
	&"oasis_ward", &"buried_talisman", &"mend_wounds"]
const MODE_ENDLESS := 0
const MODE_SURVIVAL := 1
const FLOW_PLAYING := 0
const FLOW_PAUSED := 1
const FLOW_UPGRADE := 2
const FLOW_RESULT := 3
const FLOW_OASIS := 5
const FLOW_AREA_TRAVEL := 6
const FLOW_MUTATION := 7
const FLOW_SECURED := 10
const TRIAL_COMPLETE := 4
const STEP := 0.05
const SEED := 6464
const EPS := 0.002

var checks := 0
var failures := 0
var gi: Node
var gl: Node
var ga: Node
var gp: Node
var session: Node
var original_accumulated_input := true


func check(value: bool, label: String) -> void:
	checks += 1
	if not value:
		failures += 1
		print("FAIL: ", label)


func frames(count: int = 3) -> void:
	for index in range(count):
		await process_frame


func physics_frames(count: int) -> void:
	for index in range(count):
		await physics_frame


func _initialize() -> void:
	run.call_deferred()


func run() -> void:
	original_accumulated_input = Input.use_accumulated_input
	Input.use_accumulated_input = false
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
	gi.reset_settings()
	gl.set_locale_now("en")
	_test_pure_rules()
	await _test_inactive_and_chain()
	await _test_radius_and_store()
	await _test_full_pouch_and_slot()
	await _test_infection_heals()
	await _test_rescue_and_reward()
	await _test_eligibility_loss()
	await _test_arrival_revalidation()
	await _test_gland_refreshes()
	await _test_bad_steps_and_reentry()
	await _test_large_step_and_buff_expiry()
	await _test_item_expiry_wins()
	await _test_pause_freeze()
	await _test_travel_return_and_carry()
	await _test_secured()
	await _test_result_and_restart()
	await _test_streams_and_caps()
	await _test_oasis_resonant_water()
	await _test_shard_xp_exact()
	paused = false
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
	var after := _file_stamps()
	for path: String in PERSISTED:
		check(String(after[path]) == String(stamps[path]), "real user file unchanged byte-for-byte: %s" % path)
	ga.stop_all_sfx()
	ga.stop_music(0.0)
	Input.use_accumulated_input = original_accumulated_input
	await create_timer(0.3, true, false, true).timeout
	print("RESONANCE ITEM PICKUPS checks=%d failures=%d" % [checks, failures])
	quit(0 if failures == 0 else 1)


# ------------------------------------------------------------------ helpers --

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


func new_arena(character: int = 0, mode: int = MODE_ENDLESS, oasis_rules: Resource = null) -> Node:
	# A real arena, tree paused after setup (exact stepped timing: only
	# advance_frame/steps move PLAYING time, settle() runs real physics).
	paused = false
	session.selected_character = character
	session.selected_mode = mode
	var arena: Node = (load(ARENA_SCENE) as PackedScene).instantiate()
	arena.set("travel_fade_seconds", 0.0)
	for property in ["upgrade_seed", "loot_seed", "spawn_seed", "boss_seed", "oasis_seed", "area_seed"]:
		arena.set(property, SEED)
	if oasis_rules != null:
		arena.set("oasis_reward_rules", oasis_rules)
	change_scene_to_node(arena)
	await frames(4)
	paused = true
	arena.director.spawning_enabled = false
	arena.player.set_physics_process(false)
	arena.run_state.immunity_remaining = 9999.0
	# No shard collection in this suite may open a level-up by accident.
	arena.run_state.level = 5000
	root.gui_release_focus()
	return arena


func to_title() -> void:
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(6)


func settle(count: int = 6) -> void:
	# REAL physics steps (the Arena's collect_touching runs there); the
	# fixture's paused tree is restored afterwards.
	paused = false
	await physics_frames(count)
	paused = true


func quiet_gap() -> void:
	# The `cure` sound group throttles starts closer than 50 ms (wall time);
	# exact single-voice checks wait this long first.
	await create_timer(0.08, true, false, true).timeout


func flat(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()


func feet_of(arena: Node) -> Vector3:
	var feet: Vector3 = arena.player.global_position
	return feet


func steps(arena: Node, seconds: float, step: float = STEP) -> void:
	for index in range(roundi(seconds / step)):
		if int(arena.flow_state) != FLOW_PLAYING:
			return
		arena.advance_frame(step)


func resolve_modals(arena: Node) -> void:
	# Real UPGRADE/MUTATION choices until PLAYING/SECURED/RESULT; then the
	# fixture's paused tree is restored.
	for attempt in range(80):
		var state := int(arena.flow_state)
		if state == FLOW_PLAYING or state == FLOW_SECURED or state == FLOW_RESULT:
			paused = true
			return
		await frames(2)
		state = int(arena.flow_state)
		if state == FLOW_UPGRADE and not arena.level_ups.current_offer.is_empty():
			arena.level_ups.choose(arena.level_ups.current_offer[0])
		elif state == FLOW_MUTATION:
			arena.mutation.choose(arena.mutation.get_offer_token(), MutationState.DECLINE)
	await frames(1)
	paused = true


func grant(arena: Node) -> bool:
	# The buff through its existing reward entry (the path Resonant Water
	# uses; accepted in PLAYING). Same owner, same 30 s / 7 m.
	return bool(arena.resonance.grant_reward_buff())


func cure_at(arena: Node, offset: Vector3, rescue: bool = false) -> Node3D:
	var cure: Node3D = arena.cures.spawn_cure(feet_of(arena) + offset, rescue)
	return cure


func gland_at(arena: Node, point: Vector3) -> int:
	# The controller's real kill entry with a certain chance; the gland's
	# OWN cooldown is cleared first (test seam on the run-owned model).
	arena.resonance.model.cooldown_remaining = 0.0
	var result: StringName = arena.resonance.on_enemy_killed(point, 1.0, false, false)
	var id: int = arena.resonance.model.last_drop_id
	return id if result == ResonanceGlandModel.DROP_SUCCESS else 0


func gland(arena: Node, id: int) -> Dictionary:
	var model: ResonanceGlandModel = arena.resonance.model
	return model.get_record(id)


func gland_pos(arena: Node, id: int) -> Vector3:
	var record := gland(arena, id)
	return record.pos if not record.is_empty() else Vector3.INF


# Item probes take a RAW Variant: a collected Cure is queue_free()d, and a
# freed object passed to a typed (Node3D) parameter raises a SCRIPT ERROR
# before any is_instance_valid() guard inside could run. Validity is decided
# on the Variant first; only a valid object is cast and read.
func valid_item(cure: Variant) -> Node3D:
	if typeof(cure) != TYPE_OBJECT or not is_instance_valid(cure):
		return null
	var node: Node3D = cure as Node3D
	return node


func is_pulled(cure: Variant) -> bool:
	var node: Node3D = valid_item(cure)
	return node != null and bool(node.get("pulled"))


func is_live(cure: Variant) -> bool:
	var node: Node3D = valid_item(cure)
	return node != null and not bool(node.get("consumed"))


func picked(arena: Node, source: StringName, key: String) -> int:
	var table: Dictionary = arena.cures.economy.picked_up
	return int((table[source] as Dictionary)[key])


func sfx(id: StringName) -> int:
	var counts: Dictionary = ga.sfx_counts
	return int(counts.get(id, 0))


func infect(arena: Node) -> void:
	# A REAL infecting hit (immunity lifted for it), then the rescue episode
	# is marked as granted so no marked carrier spawns in these fixtures.
	var state: RunState = arena.run_state
	state.immunity_remaining = 0.0
	state.register_hit()
	state.immunity_remaining = 9999.0
	state.mark_rescue_granted()
	arena.cures.on_infection_started()


func fly_to_feet(arena: Node, cure: Variant, limit: int = 40) -> int:
	# PLAYING frames until the Cure reached the feet (or left play). Raw
	# Variant like is_live(): the Cure may be freed (expired/collected).
	var used := 0
	for index in range(limit):
		if not is_live(cure) or int(arena.flow_state) != FLOW_PLAYING:
			return used
		var node: Node3D = valid_item(cure)
		if flat(node.global_position, feet_of(arena)) < 0.001:
			return used
		arena.advance_frame(STEP)
		used += 1
	return used


func walker_def(chance: float = -1.0) -> EnemyDefinition:
	var shipped := load(WALKER) as EnemyDefinition
	if chance < 0.0:
		return shipped
	var copy := shipped.duplicate() as EnemyDefinition
	copy.cure_drop_chance = chance
	return copy


func spawn(arena: Node, point: Vector3, definition: EnemyDefinition = null) -> Node3D:
	var enemy: Node3D = arena.director.spawn_definition(definition if definition != null else walker_def(), {}, point)
	if enemy != null:
		enemy.set_physics_process(false)
	return enemy


func emerge(enemy: Node) -> void:
	enemy.set_physics_process(false)
	for step in range(16):
		if bool(enemy.call("can_take_damage")):
			return
		enemy.call("_physics_process", 0.5)


func kill(enemy: Node) -> void:
	if not is_instance_valid(enemy) or bool(enemy.get("is_dead")):
		return
	emerge(enemy)
	enemy.call("take_hit", float(enemy.get("health")) + 1.0)


func finale_boss(arena: Node) -> Node3D:
	# The REAL Timed finale path (timer -> warning -> BossDirector spawn).
	arena.elapsed_time = 299.9
	arena.advance_frame(0.1)
	steps(arena, 3.5, 0.1)
	var boss: Node3D = arena.bosses.get_boss()
	if boss != null:
		emerge(boss)
	return boss


func pool_rules(weights: Dictionary) -> OasisRewardRules:
	# A TEST-ONLY copy of the shipped oasis rules where only the given options
	# can be drawn. The shared file is untouched.
	var shipped: OasisRewardRules = load(OASIS_RULES)
	var rules := OasisRewardRules.new()
	rules.supplies_xp_fraction = shipped.supplies_xp_fraction
	rules.supplies_min_xp = shipped.supplies_min_xp
	rules.drink_immunity_seconds = shipped.drink_immunity_seconds
	var blessings: Array[BlessingDefinition] = shipped.blessings.duplicate()
	rules.blessings = blessings
	var all := {}
	for id in OASIS_IDS:
		all[id] = 0.0
	for id: Variant in weights.keys():
		all[StringName(id)] = float(weights[id])
	rules.option_weights = all
	return rules


# -------------------------------------------------------------- pure rules --

func _test_pure_rules() -> void:
	check(is_equal_approx(ResonanceGlandModel.BUFF_RADIUS, 7.0) and is_equal_approx(ResonanceGlandModel.BUFF_SECONDS, 30.0),
		"the pull uses the existing buff: 7 m for 30 s")
	check(is_equal_approx(ResonanceGlandModel.PULL_MAX_STEP, MutationShardModel.MAX_STEP),
		"one pull step is capped like a shard step (MutationShardModel.MAX_STEP)")
	check(ResonanceGlandModel.PULL_SPEED > 8.0 * 1.5 and ResonanceGlandModel.PULL_SPEED * STEP < 1.0,
		"the pull outruns the fastest walk (12 m/s) and moves < 1 m per 0.05 s frame")
	# The inclusive range.
	check(ResonanceGlandModel.is_within_pull(Vector3(7.0, 0.0, 0.0), Vector3.ZERO, 7.0)
		and ResonanceGlandModel.is_within_pull(Vector3(0.0, 3.0, -6.99), Vector3.ZERO, 7.0)
		and not ResonanceGlandModel.is_within_pull(Vector3(7.01, 0.0, 0.0), Vector3.ZERO, 7.0)
		and not ResonanceGlandModel.is_within_pull(Vector3(4.96, 0.0, 4.96), Vector3.ZERO, 7.0),
		"exactly 7.0 m is in range (horizontal, height ignored); 7.01 m and a 7.01 m diagonal are not")
	check(not ResonanceGlandModel.is_within_pull(Vector3(NAN, 0.0, 0.0), Vector3.ZERO, 7.0)
		and not ResonanceGlandModel.is_within_pull(Vector3.ZERO, Vector3(INF, 0.0, 0.0), 7.0)
		and not ResonanceGlandModel.is_within_pull(Vector3.ZERO, Vector3.ZERO, NAN)
		and not ResonanceGlandModel.is_within_pull(Vector3.ZERO, Vector3.ZERO, 0.0), "invalid input is never in range")
	# The motion rule.
	var origin := Vector3(6.0, 0.3, 0.0)
	var moved := ResonanceGlandModel.pull_point(origin, Vector3(0.0, 1.0, 0.0), STEP)
	check(moved.is_equal_approx(Vector3(6.0 - ResonanceGlandModel.PULL_SPEED * STEP, 0.3, 0.0)),
		"one step moves PULL_SPEED x step horizontally and keeps the item's own height (%s)" % moved)
	var capped := ResonanceGlandModel.pull_point(origin, Vector3.ZERO, 1.0)
	check(absf(flat(capped, origin) - ResonanceGlandModel.PULL_SPEED * MutationShardModel.MAX_STEP) < EPS,
		"a 1 s step is capped at %.2f m (no teleport)" % (ResonanceGlandModel.PULL_SPEED * MutationShardModel.MAX_STEP))
	var near := ResonanceGlandModel.pull_point(Vector3(0.5, 0.2, 0.0), Vector3(0.0, 0.0, 0.0), 1.0)
	check(near.is_equal_approx(Vector3(0.0, 0.2, 0.0)), "it stops exactly at the feet (no overshoot)")
	var still := Vector3(3.0, 0.0, 1.0)
	check(ResonanceGlandModel.pull_point(still, Vector3.ZERO, NAN) == still and ResonanceGlandModel.pull_point(still, Vector3.ZERO, -0.1) == still
		and ResonanceGlandModel.pull_point(still, Vector3.ZERO, INF) == still and ResonanceGlandModel.pull_point(still, Vector3.ZERO, 0.0) == still
		and ResonanceGlandModel.pull_point(still, Vector3(NAN, 0.0, 0.0), STEP) == still, "invalid or zero steps never move an item")
	# The model's gland flights.
	var model := ResonanceGlandModel.new(ResonanceGlandModel.derive_seed(SEED))
	var rng0 := model.rng.state
	model.try_drop(1.0, &"surface", Vector3(5.0, 0.0, 0.0))
	var surface_id := model.last_drop_id
	model.cooldown_remaining = 0.0
	model.try_drop(1.0, &"cistern", Vector3(2.0, 0.0, 0.0))
	var cistern_id := model.last_drop_id
	var rng1 := model.rng.state
	check(rng1 != rng0, "two real gland rolls happened")
	check(model.pull(&"surface", Vector3.ZERO, 7.0, STEP) == 1 and bool(model.get_record(surface_id).flying)
		and not bool(model.get_record(cistern_id).flying) and (model.get_record(cistern_id).pos as Vector3) == Vector3(2.0, 0.0, 0.0),
		"only the current area's gland flies; the Cistern gland never moves")
	check(absf((model.get_record(surface_id).pos as Vector3).x - (5.0 - ResonanceGlandModel.PULL_SPEED * STEP)) < EPS
		and model.flight_starts == 1 and model.pickups == 0, "it moved one step and nothing was taken")
	var far := ResonanceGlandModel.new(ResonanceGlandModel.derive_seed(SEED + 1))
	far.try_drop(1.0, &"surface", Vector3(0.0, 0.0, 7.01))
	check(far.pull(&"surface", Vector3.ZERO, 7.0, STEP) == 0 and far.flying_count() == 0, "a gland at 7.01 m never starts")
	check(model.pull(&"surface", Vector3.ZERO, 7.0, NAN) == 0 and model.pull(&"surface", Vector3(INF, 0.0, 0.0), 7.0, STEP) == 0,
		"an invalid step or feet pulls nothing")
	check(model.land_flights() == 1 and model.flying_count() == 0 and model.flight_stops == 1
		and (model.get_record(surface_id).pos as Vector3).is_equal_approx(Vector3(5.0 - ResonanceGlandModel.PULL_SPEED * STEP, 0.0, 0.0)),
		"landing keeps the current position")
	# Bounds: a pulled point is clamped into the area.
	var boxed := ResonanceGlandModel.new(ResonanceGlandModel.derive_seed(SEED + 2))
	boxed.try_drop(1.0, &"cistern", Vector3(1.0, 0.0, 1.0))
	boxed.pull(&"cistern", Vector3(-3.0, 0.0, 1.0), 7.0, 1.0, Rect2(0.0, 0.0, 10.0, 10.0))
	var boxed_pos: Vector3 = (boxed.records()[0] as Dictionary).pos
	check(is_equal_approx(boxed_pos.x, 0.0) and AreaBounds.contains(Rect2(0.0, 0.0, 10.0, 10.0), boxed_pos),
		"a pulled gland never leaves its area's bounds (%s)" % boxed_pos)
	# A pulled gland is still taken only by collect_near (PICKUP_REACH).
	model.pull(&"surface", Vector3.ZERO, 7.0, STEP)
	for step in range(10):
		model.pull(&"surface", Vector3.ZERO, 7.0, STEP)
		model.collect_near(&"surface", Vector3.ZERO)
	check(model.get_record(surface_id).is_empty() and model.pickups == 1 and model.pulled_pickups == 1 and model.is_active(),
		"the pulled gland was taken once at its arrival and started the buff")
	check(model.rng.state == rng1, "pulling and landing never draw a random number")
	model.close()
	check(model.pull(&"cistern", Vector3(2.0, 0.0, 0.0), 7.0, STEP) == 0 and not bool(model.get_record(cistern_id).flying),
		"a closed ledger pulls nothing")


# ---------------------------------------------------------------- inactive --

func _test_inactive_and_chain() -> void:
	var arena: Node = await new_arena()
	var res: Node = arena.resonance
	var model: ResonanceGlandModel = res.model
	var feet := feet_of(arena)
	var cure := cure_at(arena, Vector3(3.0, 0.0, 0.0))
	var far_id := gland_at(arena, feet + Vector3(-3.0, 0.0, 0.0))
	var close_id := gland_at(arena, feet + Vector3(0.0, 0.0, 0.8))
	check(cure != null and far_id > 0 and close_id > 0 and not res.is_active(), "no buff: a Cure 3 m, glands 3 m and 0.8 m away")
	var cure0: Vector3 = cure.global_position
	var far0 := gland_pos(arena, far_id)
	var close0 := gland_pos(arena, close_id)
	steps(arena, 1.0)
	check(cure.global_position == cure0 and not is_pulled(cure) and gland_pos(arena, far_id) == far0
		and gland_pos(arena, close_id) == close0 and int(res.flight_count()) == 0,
		"without Resonance nothing within 7 m moves")
	check(model.pickups == 0 and not res.is_active(), "the first gland keeps its 0.75 m reach: 0.8 m is not taken")
	# Walking 0.1 m closer takes it: the buff starts in that step and pulls
	# from the NEXT step only (bounded chain).
	arena.player.global_position = feet + Vector3(0.0, 0.0, 0.1)
	var sounds: int = res.sound_requests
	arena.advance_frame(STEP)
	check(model.pickups == 1 and model.activations == 1 and res.is_active() and int(res.sound_requests) == sounds + 1,
		"0.7 m: the first gland is taken by the ordinary proximity pickup (one sound)")
	check(gland_pos(arena, far_id) == far0 and cure.global_position == cure0 and int(model.flight_starts) == 0,
		"the activation step pulls nothing yet")
	arena.advance_frame(STEP)
	check(bool(gland(arena, far_id).flying) and is_pulled(cure) and int(res.flight_count()) == 2,
		"the next step pulls the 3 m gland and the 3 m Cure")
	for index in range(10):
		arena.advance_frame(STEP)
		if gland(arena, far_id).is_empty():
			break
	check(gland(arena, far_id).is_empty() and model.pickups == 2 and model.pulled_pickups == 1 and model.refreshes == 1
		and is_equal_approx(res.remaining_seconds(), ResonanceGlandModel.BUFF_SECONDS) and int(res.sound_requests) == sounds + 2,
		"the pulled gland was taken at its arrival: one refresh to exactly 30 s, one more sound")
	await to_title()


# ------------------------------------------------------- radius and store --

func _test_radius_and_store() -> void:
	var arena: Node = await new_arena()
	var res: Node = arena.resonance
	var model: ResonanceGlandModel = res.model
	var state: RunState = arena.run_state
	var feet := feet_of(arena)
	var inside := cure_at(arena, Vector3(6.99, 0.0, 0.0))
	var outside := cure_at(arena, Vector3(-7.01, 0.0, 0.0))
	var gin := gland_at(arena, feet + Vector3(0.0, 0.0, 6.99))
	var gout := gland_at(arena, feet + Vector3(0.0, 0.0, -7.01))
	check(grant(arena) and inside != null and outside != null and gin > 0 and gout > 0, "Resonance active; items at 6.99 m and 7.01 m")
	var outside0: Vector3 = outside.global_position
	var gout0 := gland_pos(arena, gout)
	var notices := [0]
	var count_changed := func() -> void:
		notices[0] += 1
	arena.cures.changed.connect(count_changed)
	arena.advance_frame(STEP)
	var hop := ResonanceGlandModel.PULL_SPEED * STEP
	check(is_pulled(inside) and absf(flat(inside.global_position, feet) - (6.99 - hop)) < EPS,
		"6.99 m: the Cure flies (one visible %.2f m step)" % hop)
	check(bool(gland(arena, gin).flying) and absf(flat(gland_pos(arena, gin), feet) - (6.99 - hop)) < EPS, "6.99 m: the gland flies")
	check(not is_pulled(outside) and outside.global_position == outside0 and not bool(gland(arena, gout).flying)
		and gland_pos(arena, gout) == gout0, "7.01 m: neither the Cure nor the gland moves")
	check(state.cures == 0 and model.pickups == 0 and int(notices[0]) == 0 and is_equal_approx(res.remaining_seconds(), 30.0 - STEP),
		"nothing is granted at flight start (pouch, gland pickup, notification, buff time)")
	check(is_equal_approx(inside.global_position.y, feet.y) and is_equal_approx((gland_pos(arena, gin)).y, float(arena.areas.current.floor_y)),
		"both stay on their own ground height")
	var used := fly_to_feet(arena, inside)
	check(is_live(inside) and flat(inside.global_position, feet) < 0.001 and used >= 6,
		"the Cure reached the feet over %d more visible frames" % used)
	check(gland(arena, gin).is_empty() and model.pulled_pickups == 1, "the gland was taken at its arrival (0.75 m)")
	check(state.cures == 0 and int(notices[0]) == 0 and not bool(inside.get("consumed")),
		"frame steps never store a Cure, even at the feet (only the physics overlap does)")
	var stored := picked(arena, &"normal", "stored")
	var collected := state.cures_collected
	await quiet_gap()
	var voices := sfx(&"cure_pickup")
	await settle(6)
	check(not is_live(inside) and state.cures == 1 and state.cures_collected == collected + 1
		and picked(arena, &"normal", "stored") == stored + 1 and int(notices[0]) == 1,
		"the next physics overlap stored it EXACTLY once (pouch, statistics, one `changed`)")
	check(sfx(&"cure_pickup") == voices + 1, "one cure_pickup voice")
	await settle(4)
	check(state.cures == 1 and state.cures_collected == collected + 1 and int(notices[0]) == 1 and sfx(&"cure_pickup") == voices + 1,
		"nothing is collected or sounded twice")
	arena.cures.changed.disconnect(count_changed)
	await to_title()


# -------------------------------------------------------------- pouch rules --

func _test_full_pouch_and_slot() -> void:
	var arena: Node = await new_arena()
	var state: RunState = arena.run_state
	state.cures = state.get_capacity()
	var a := cure_at(arena, Vector3(3.0, 0.0, 0.0))
	var b := cure_at(arena, Vector3(-3.0, 0.0, 1.0))
	check(grant(arena) and a != null and b != null and arena.cures.resonance_pull_budget() == 0,
		"Resonance active, a full healthy pouch (budget 0), two Cures 3 m away")
	var a0: Vector3 = a.global_position
	var b0: Vector3 = b.global_position
	var lifetime := float(a.get("lifetime"))
	steps(arena, 1.0)
	check(a.global_position == a0 and b.global_position == b0 and not is_pulled(a) and not is_pulled(b)
		and int(arena.cures.resonance_pull_starts) == 0, "unusable Cures never start: same positions, no flight")
	check(is_equal_approx(float(a.get("age")), 1.0) and is_equal_approx(float(a.get("lifetime")), lifetime) and is_live(a) and is_live(b),
		"they age normally with their normal lifetime")
	state.cures = state.get_capacity() - 1
	arena.advance_frame(STEP)
	check(is_pulled(a) and not is_pulled(b) and b.global_position == b0 and int(arena.cures.resonance_pull_starts) == 1,
		"a freed slot lets exactly ONE Cure fly on the next step (budget 1)")
	fly_to_feet(arena, a)
	await settle(6)
	check(not is_live(a) and state.cures == state.get_capacity(), "it was stored; the pouch is full again")
	steps(arena, 0.5)
	check(is_live(b) and not is_pulled(b) and b.global_position == b0, "the other Cure stays where it lay (no overfill)")
	await to_title()


func _test_infection_heals() -> void:
	var arena: Node = await new_arena()
	var state: RunState = arena.run_state
	infect(arena)
	check(state.is_infected() and state.cures == 0 and arena.cures.resonance_pull_budget() == state.get_capacity() + 1,
		"infected: the budget is one heal plus the free slots")
	var cure := cure_at(arena, Vector3(4.0, 0.0, 0.0))
	check(grant(arena) and cure != null, "Resonance active, one ordinary Cure 4 m away")
	var cleared := [0]
	var count_cleared := func() -> void:
		cleared[0] += 1
	arena.cures.infection_cleared.connect(count_cleared)
	fly_to_feet(arena, cure)
	check(state.is_infected() and is_live(cure), "the flight itself heals nothing")
	var used := state.cures_used
	var healed := picked(arena, &"normal", "healed")
	var stored := picked(arena, &"normal", "stored")
	await quiet_gap()
	var voices := sfx(&"cure_heal")
	await settle(6)
	check(not state.is_infected() and state.cures == 0 and state.cures_used == used + 1,
		"the arrival HEALED the infection (cured, not stored)")
	check(picked(arena, &"normal", "healed") == healed + 1 and picked(arena, &"normal", "stored") == stored
		and int(cleared[0]) == 1 and sfx(&"cure_heal") == voices + 1, "heal statistics, one infection_cleared, one heal voice")
	check(int(arena.flow_state) == FLOW_MUTATION, "the real recovery opens the identity choice")
	arena.cures.infection_cleared.disconnect(count_cleared)
	await resolve_modals(arena)
	check(int(arena.flow_state) == FLOW_PLAYING and state.cures == 0 and int(cleared[0]) == 1, "resolved once; nothing repeated")
	await to_title()


func _test_rescue_and_reward() -> void:
	var arena: Node = await new_arena()
	var state: RunState = arena.run_state
	var cures: Node = arena.cures
	infect(arena)
	var rescue := cure_at(arena, Vector3(5.0, 0.0, 0.0), true)
	check(grant(arena) and rescue != null and bool(cures.has_rescue_pickup()) and cures.rescue_pickup == rescue,
		"infected; THE rescue Cure lies 5 m away")
	fly_to_feet(arena, rescue)
	check(cures.rescue_pickup == rescue and StringName(rescue.get("source")) == &"rescue" and bool(rescue.get("is_rescue")),
		"in flight it keeps its rescue identity and source")
	var healed := picked(arena, &"rescue", "healed")
	await settle(6)
	check(not state.is_infected() and not bool(cures.has_rescue_pickup()) and picked(arena, &"rescue", "healed") == healed + 1,
		"the rescue Cure healed on arrival and cleared the rescue slot (rescue statistics)")
	await resolve_modals(arena)
	# A reward chest's Cure with a full pouch is a boss-source ground Cure.
	state.cures = state.get_capacity()
	var spawned := int((cures.economy.spawned as Dictionary)[&"boss"])
	var live_before: int = cures.live_pickups().size()
	var result: StringName = cures.grant_reward_cure(feet_of(arena) + Vector3(4.0, 0.0, 0.0), CureEconomyModel.SOURCE_BOSS)
	var live: Array = cures.live_pickups()
	var reward: Node3D = live[live.size() - 1] if live.size() > live_before else null
	check(result == RunState.PICKUP_FULL and reward != null and StringName(reward.get("source")) == &"boss",
		"a full pouch leaves the chest's Cure on the ground (boss source)")
	var reward0: Vector3 = reward.global_position if reward != null else Vector3.ZERO
	steps(arena, 0.5)
	check(reward != null and not is_pulled(reward) and reward.global_position == reward0, "full pouch: the reward Cure is not pulled")
	state.cures = 0
	fly_to_feet(arena, reward)
	var stored := picked(arena, &"boss", "stored")
	await settle(6)
	check(not is_live(reward) and state.cures == 1 and picked(arena, &"boss", "stored") == stored + 1
		and int((cures.economy.spawned as Dictionary)[&"boss"]) == spawned + 1,
		"a freed slot: it flew and was stored once; spawned once (no second award path)")
	await to_title()


func _test_eligibility_loss() -> void:
	var arena: Node = await new_arena()
	var state: RunState = arena.run_state
	# CHANGED CONTRACT (shared progression): the run Cistern slot is retired; this
	# fixture gives THIS run's private sanitized rules copy a 2-slot pouch
	# (never the shared resource; the shared pouch node is bound at run start).
	state.rules.cure_capacity = 2
	check(not state.unlock_cistern_cure_slot() and state.get_capacity() == 2, "a second pouch slot (explicit run fixture)")
	var a := cure_at(arena, Vector3(4.0, 0.0, 0.0))
	var b := cure_at(arena, Vector3(-4.0, 0.0, 0.0))
	var c := cure_at(arena, Vector3(0.0, 0.0, 4.0))
	check(grant(arena) and a != null and b != null and c != null, "Resonance active, three Cures 4 m away, two free slots")
	var c0: Vector3 = c.global_position
	arena.advance_frame(STEP)
	check(is_pulled(a) and is_pulled(b) and not is_pulled(c) and c.global_position == c0, "exactly the budget (two) flies")
	# A slot fills mid-flight (e.g. a chest Cure): one flight is now unusable.
	state.cures = 1
	var b1: Vector3 = b.global_position
	var age_b := float(b.get("age"))
	arena.advance_frame(STEP)
	check(is_pulled(a) and not is_pulled(b) and b.global_position == b1 and is_live(b),
		"the flight beyond the budget landed at its current ground position, still alive")
	check(float(b.get("age")) > age_b and flat(b1, feet_of(arena)) > 2.0, "it keeps ageing where it stopped (not at the player)")
	fly_to_feet(arena, a)
	await settle(6)
	steps(arena, 0.5)
	check(not is_live(a) and state.cures == 2 and b.global_position == b1 and c.global_position == c0
		and not is_pulled(b) and not is_pulled(c), "one stored (pouch 2 of 2); the others never move again (no overfill)")
	await to_title()


func _test_arrival_revalidation() -> void:
	# Two usable Cures reach the feet together; one slot is taken before the
	# physics overlap. The overlap stores one; the other is revalidated as
	# FULL, lands under the player and never orbits; a later slot lets it
	# fly again and be stored (it is never stuck).
	var arena: Node = await new_arena()
	var state: RunState = arena.run_state
	# CHANGED CONTRACT (shared progression): explicit 2-slot fixture (see above).
	state.rules.cure_capacity = 2
	var a := cure_at(arena, Vector3(3.0, 0.0, 0.0))
	var b := cure_at(arena, Vector3(-3.0, 0.0, 0.0))
	check(grant(arena) and a != null and b != null, "Resonance active, two Cures 3 m away, two free slots")
	fly_to_feet(arena, a)
	fly_to_feet(arena, b)
	var feet := feet_of(arena)
	check(is_pulled(a) and is_pulled(b) and flat(a.global_position, feet) < 0.001 and flat(b.global_position, feet) < 0.001,
		"both reached the feet, both still uncollected")
	state.cures = 1
	var collected := state.cures_collected
	await settle(6)
	var left: Node3D = b if is_live(b) else a
	check(state.cures == 2 and state.cures_collected == collected + 1 and (is_live(a) != is_live(b)),
		"the overlap stored exactly one; the pouch is full (never overfilled)")
	check(is_live(left) and not is_pulled(left), "the other one landed (FULL at arrival): no flight left")
	var rest: Vector3 = left.global_position
	arena.player.global_position = feet + Vector3(0.0, 0.0, 2.0)
	steps(arena, 0.5)
	check(left.global_position == rest and not is_pulled(left), "the player walks away: the unusable Cure stays put (no orbit)")
	state.cures = 1
	arena.advance_frame(STEP)
	check(is_pulled(left), "a freed slot: it flies again on the next step")
	fly_to_feet(arena, left)
	await settle(6)
	check(not is_live(left) and state.cures == 2 and state.cures_collected == collected + 2, "and is stored once")
	await to_title()


# ------------------------------------------------------------------- glands --

func _test_gland_refreshes() -> void:
	var arena: Node = await new_arena()
	var res: Node = arena.resonance
	var model: ResonanceGlandModel = res.model
	var feet := feet_of(arena)
	check(grant(arena), "Resonance active")
	steps(arena, 4.0)
	check(absf(res.remaining_seconds() - 26.0) < 0.01, "four seconds used (%.2f left)" % res.remaining_seconds())
	var g1 := gland_at(arena, feet + Vector3(5.0, 0.0, 0.0))
	var g2 := gland_at(arena, feet + Vector3(0.0, 0.0, -6.5))
	var sounds: int = res.sound_requests
	var refreshes := model.refreshes
	var first_frame := -1
	var second_frame := -1
	for index in range(20):
		arena.advance_frame(STEP)
		if first_frame < 0 and gland(arena, g1).is_empty():
			first_frame = index
			check(is_equal_approx(res.remaining_seconds(), ResonanceGlandModel.BUFF_SECONDS),
				"the first pulled gland refreshed to exactly 30 s on arrival")
		if second_frame < 0 and gland(arena, g2).is_empty():
			second_frame = index
			check(is_equal_approx(res.remaining_seconds(), ResonanceGlandModel.BUFF_SECONDS),
				"the second pulled gland refreshed to exactly 30 s (never 60 s)")
			break
	check(first_frame >= 3 and second_frame > first_frame, "both flew visibly and arrived in order (%d, %d)" % [first_frame, second_frame])
	check(model.refreshes == refreshes + 2 and model.pulled_pickups == 2 and int(res.sound_requests) == sounds + 2,
		"two arrivals: two refreshes, two sounds")
	steps(arena, 0.5)
	check(model.refreshes == refreshes + 2 and int(res.sound_requests) == sounds + 2 and model.pickups == 2,
		"a consumed record never refreshes or sounds again")
	await to_title()


# ---------------------------------------------------------------- bad steps --

func _test_bad_steps_and_reentry() -> void:
	var arena: Node = await new_arena()
	var res: Node = arena.resonance
	var model: ResonanceGlandModel = res.model
	var feet := feet_of(arena)
	var cure := cure_at(arena, Vector3(5.0, 0.0, 0.0))
	var g := gland_at(arena, feet + Vector3(-5.0, 0.0, 0.0))
	check(grant(arena) and cure != null and g > 0, "Resonance active, a Cure and a gland 5 m away")
	var cure0: Vector3 = cure.global_position
	var g0 := gland_pos(arena, g)
	var ignored := model.ignored_deltas
	var bad: Array[float] = [NAN, INF, -1.0]
	for delta in bad:
		res.advance(delta)
	check(cure.global_position == cure0 and gland_pos(arena, g) == g0 and int(res.flight_count()) == 0
		and model.ignored_deltas == ignored + 3, "NaN, +INF and -1 steps are rejected whole: nothing moves or starts")
	res.advance(0.0)
	check(cure.global_position == cure0 and gland_pos(arena, g) == g0 and int(res.pull_steps) == 0,
		"a zero step is valid but has no active share: nothing moves")
	check(int(arena.cures.advance_resonance_pull(NAN, feet, 7.0)) == 0 and int(arena.cures.advance_resonance_pull(STEP, Vector3(NAN, 0.0, 0.0), 7.0)) == 0
		and cure.global_position == cure0 and not is_pulled(cure), "the Cure pull service rejects invalid steps and feet")
	# Whole-step reentrancy: a `changed` listener (fired by a gland taken in
	# this step) calling advance() again is refused, so the Cure moves ONE step.
	var taken := gland_at(arena, feet + Vector3(0.0, 0.0, 0.3))
	var reentry := func() -> void:
		arena.resonance.advance(1.0)
	res.changed.connect(reentry)
	var refused: int = res.reentry_refused
	arena.advance_frame(STEP)
	res.changed.disconnect(reentry)
	check(taken > 0 and gland(arena, taken).is_empty() and int(res.reentry_refused) == refused + 1,
		"the reentrant advance() was refused")
	check(absf(flat(cure0, cure.global_position) - ResonanceGlandModel.PULL_SPEED * STEP) < EPS
		and absf(flat(g0, gland_pos(arena, g)) - ResonanceGlandModel.PULL_SPEED * STEP) < EPS,
		"exactly one step of motion in that frame (Cure and gland)")
	await to_title()


# ------------------------------------------------------------------- expiry --

func _test_large_step_and_buff_expiry() -> void:
	var arena: Node = await new_arena()
	var res: Node = arena.resonance
	var model: ResonanceGlandModel = res.model
	var feet := feet_of(arena)
	var cure := cure_at(arena, Vector3(6.9, 0.0, 0.0))
	var g := gland_at(arena, feet + Vector3(-6.9, 0.0, 0.0))
	check(grant(arena) and cure != null and g > 0, "Resonance active, a Cure and a gland 6.9 m away")
	var cap := ResonanceGlandModel.PULL_SPEED * ResonanceGlandModel.PULL_MAX_STEP
	arena.advance_frame(1.0)
	check(absf(flat(cure.global_position, feet) - (6.9 - cap)) < EPS and absf(flat(gland_pos(arena, g), feet) - (6.9 - cap)) < EPS,
		"a 1 s hitch moves each item at most %.2f m" % cap)
	# Test seam: 0.05 s of buff left; the next 0.25 s step straddles expiry.
	model.buff_remaining = 0.05
	var expirations := model.buff_expirations
	var cure1: Vector3 = cure.global_position
	var g1 := gland_pos(arena, g)
	arena.advance_frame(0.25)
	var share := ResonanceGlandModel.PULL_SPEED * 0.05
	check(absf(flat(cure1, cure.global_position) - share) < EPS and absf(flat(g1, gland_pos(arena, g)) - share) < EPS,
		"only the active 0.05 s share moved them (%.2f m, not %.2f m)" % [share, ResonanceGlandModel.PULL_SPEED * 0.25])
	check(not res.is_active() and model.buff_expirations == expirations + 1 and not is_pulled(cure)
		and not bool(gland(arena, g).flying) and int(res.flight_count()) == 0, "the buff expired and every flight landed")
	var cure2: Vector3 = cure.global_position
	var g2 := gland_pos(arena, g)
	var cure_age := float(cure.get("age"))
	var g_age := float(gland(arena, g).age)
	steps(arena, 0.5)
	check(cure.global_position == cure2 and gland_pos(arena, g) == g2 and float(cure.get("age")) > cure_age
		and float(gland(arena, g).age) > g_age and is_live(cure) and model.pickups == 0,
		"after expiry they lie where they stopped, keep ageing and are not collected (no lingering magnet)")
	check(is_equal_approx(res.collection_radius(), MutationShardModel.PICKUP_RADIUS), "the shard radius is 1.75 m again")
	await to_title()


func _test_item_expiry_wins() -> void:
	var arena: Node = await new_arena()
	var res: Node = arena.resonance
	var model: ResonanceGlandModel = res.model
	var state: RunState = arena.run_state
	var feet := feet_of(arena)
	check(grant(arena), "Resonance active")
	# A gland in flight reaching its lifetime in this step: expiry wins.
	var g := gland_at(arena, feet + Vector3(3.0, 0.0, 0.0))
	arena.advance_frame(STEP)
	check(bool(gland(arena, g).flying), "the gland flies")
	var sounds: int = res.sound_requests
	var expired := model.ground_expired
	# Test seam: its age right before its lifetime (the record itself).
	var flying_record := gland(arena, g)
	flying_record.age = ResonanceGlandModel.GROUND_LIFETIME - 0.01
	arena.advance_frame(STEP)
	check(gland(arena, g).is_empty() and model.ground_expired == expired + 1 and model.pickups == 0
		and int(res.sound_requests) == sounds, "it expired in flight: never taken, no sound")
	# A gland already within reach whose lifetime ends in this step.
	var at_feet := gland_at(arena, feet + Vector3(0.0, 0.0, 0.5))
	var feet_record := gland(arena, at_feet)
	feet_record.age = ResonanceGlandModel.GROUND_LIFETIME - 0.01
	arena.advance_frame(STEP)
	check(at_feet > 0 and gland(arena, at_feet).is_empty() and model.ground_expired == expired + 2 and model.pickups == 0,
		"an expired gland at the feet is never taken (expiry wins)")
	# A Cure in flight whose lifetime ends: removed by the lifetime pass first.
	var cure := cure_at(arena, Vector3(4.0, 0.0, 0.0))
	arena.advance_frame(STEP)
	check(is_pulled(cure), "the Cure flies")
	var lost := int((arena.cures.economy.expired as Dictionary)[&"normal"])
	cure.set("age", float(cure.get("lifetime")) - 0.01)
	arena.advance_frame(STEP)
	check(not is_live(cure) and int((arena.cures.economy.expired as Dictionary)[&"normal"]) == lost + 1,
		"it expired in flight (one expiry statistic)")
	await settle(4)
	check(state.cures == 0 and state.cures_collected == 0, "an expired Cure is never collected")
	await to_title()


# ------------------------------------------------------------------- freeze --

func _test_pause_freeze() -> void:
	var arena: Node = await new_arena()
	var res: Node = arena.resonance
	var state: RunState = arena.run_state
	var feet := feet_of(arena)
	var cure := cure_at(arena, Vector3(5.0, 0.0, 0.0))
	var g := gland_at(arena, feet + Vector3(-5.0, 0.0, 0.0))
	check(grant(arena) and cure != null and g > 0, "Resonance active")
	arena.advance_frame(STEP)
	check(is_pulled(cure) and bool(gland(arena, g).flying), "both fly")
	var cure0: Vector3 = cure.global_position
	var g0 := gland_pos(arena, g)
	var left: float = res.remaining_seconds()
	arena.toggle_pause()
	check(int(arena.flow_state) == FLOW_PAUSED, "paused")
	arena.advance_frame(0.5)
	res.advance(0.5)
	# Real frames and physics steps while the pause menu is open.
	paused = false
	await frames(5)
	await physics_frames(4)
	paused = true
	check(int(arena.flow_state) == FLOW_PAUSED and cure.global_position == cure0 and gland_pos(arena, g) == g0
		and is_equal_approx(res.remaining_seconds(), left) and is_live(cure) and state.cures == 0,
		"pause freezes every flight and the buff; nothing is collected")
	arena.toggle_pause()
	paused = true
	arena.advance_frame(STEP)
	check(absf(flat(cure0, cure.global_position) - ResonanceGlandModel.PULL_SPEED * STEP) < EPS
		and absf(flat(g0, gland_pos(arena, g)) - ResonanceGlandModel.PULL_SPEED * STEP) < EPS
		and is_equal_approx(res.remaining_seconds(), left - STEP), "play resumes the same flights and countdown")
	await to_title()


# ------------------------------------------------------------------- travel --

func cistern_trial(arena: Node) -> Node:
	# The run's Cistern trial encounter (found by its data, not its class).
	for encounter: Node in arena.encounters:
		if encounter.has_method(&"debug_defeat_wave") and StringName(encounter.get("area_id")) == &"cistern":
			return encounter
	return null


func _test_travel_return_and_carry() -> void:
	var arena: Node = await new_arena()
	arena.travel.debug_enabled = true
	# The round trip needs the Cistern's way back. The trial is marked
	# complete only AFTER the real arrival underground (see the seam below):
	# a COMPLETE trial seen by a PLAYING step at home correctly retires the
	# one-shot home portal (the production tombstone), so completing it on the
	# surface before the stepped flight start made the descent impossible.
	var trial: Node = cistern_trial(arena)
	check(trial != null and int(trial.get("phase")) != TRIAL_COMPLETE and not bool(arena.areas.model.home_portal_retired),
		"the run's Cistern trial is untouched and the home portal is not retired")
	if trial == null:
		await to_title()
		return
	var res: Node = arena.resonance
	var model: ResonanceGlandModel = res.model
	var cures: Node = arena.cures
	var state: RunState = arena.run_state
	var start := feet_of(arena)
	infect(arena)
	var rescue := cure_at(arena, Vector3(5.0, 0.0, 0.0), true)
	var ordinary := cure_at(arena, Vector3(0.0, 0.0, 5.0))
	var g := gland_at(arena, start + Vector3(-5.0, 0.0, 0.0))
	check(grant(arena) and rescue != null and ordinary != null and g > 0 and cures.rescue_pickup == rescue,
		"infected and resonant: the rescue Cure, an ordinary Cure and a gland 5 m away")
	arena.advance_frame(STEP)
	check(is_pulled(rescue) and is_pulled(ordinary) and bool(gland(arena, g).flying), "all three fly (budget 2)")
	var ordinary0: Vector3 = ordinary.global_position
	var g0 := gland_pos(arena, g)
	var live0: int = cures.live_pickups().size()
	# The observers hold the Cure nodes only through WeakRefs: a lambda whose
	# captured Object was freed is diagnosed by the engine BEFORE its body
	# runs (a validity check inside would be too late). weakref() returns a
	# Variant, so the WeakRef type is explicit.
	var rescue_ref: WeakRef = weakref(rescue)
	var ordinary_ref: WeakRef = weakref(ordinary)
	var seen := {}
	var on_arrived := func(arrived_at: Vector3) -> void:
		# Runs right after the Arena's own `arrived` handler (area context,
		# then the rescue carry), still inside the AREA_TRAVEL swap.
		seen["arrival"] = arrived_at
		var carried: Node3D = valid_item(rescue_ref.get_ref())
		if carried != null:
			seen["rescue_same"] = cures.rescue_pickup == carried and is_live(carried)
			seen["rescue_area"] = StringName(carried.get("area_id"))
			seen["rescue_pulled"] = is_pulled(carried)
			seen["rescue_present"] = bool(carried.get("present"))
			seen["rescue_pos"] = carried.global_position
		seen["infected"] = state.is_infected()
		seen["live"] = cures.live_pickups().size()
		var surface_cure: Node3D = valid_item(ordinary_ref.get_ref())
		if surface_cure != null:
			seen["ordinary_pos"] = surface_cure.global_position
			seen["ordinary_pulled"] = is_pulled(surface_cure)
			seen["ordinary_present"] = bool(surface_cure.get("present"))
		seen["gland_pos"] = gland_pos(arena, g)
		seen["gland_flying"] = bool(gland(arena, g).get("flying", true))
		seen["gland_area"] = StringName(gland(arena, g).get("area", &""))
		seen["flights"] = int(res.flight_count())
	var hold := func() -> void:
		paused = true
	arena.travel.arrived.connect(on_arrived)
	arena.travel.resolved.connect(hold)
	paused = false
	check(arena.travel.debug_travel_now(true), "travel to the Cistern starts")
	await frames(10)
	paused = true
	arena.travel.arrived.disconnect(on_arrived)
	check(arena.get_area_id() == &"cistern" and int(arena.flow_state) == FLOW_PLAYING, "arrived underground, PLAYING (held)")
	check(bool(trial.call(&"blocks_return")), "the REAL arrival started the Cistern trial: its return is sealed")
	# TEST SEAM (the same one the identity encounter suite uses, applied only
	# AFTER the real arrival, while the fixture holds the tree paused and
	# before any PLAYING step underground): the trial counts as complete, so
	# the way back opens. The area/travel pipeline, the rescue carry and the
	# one-shot home portal tombstone are all left to production.
	trial.set("phase", TRIAL_COMPLETE)
	check(not bool(trial.call(&"blocks_return")) and not bool(arena.areas.model.home_portal_retired),
		"seam: the trial counts as complete, the way back is open")
	check(bool(seen.get("rescue_same", false)) and StringName(seen.get("rescue_area", &"")) == &"cistern"
		and not bool(seen.get("rescue_pulled", true)) and bool(seen.get("rescue_present", false))
		and bool(seen.get("infected", false)) and int(seen.get("live", -1)) == live0,
		"the carried rescue Cure is the SAME node, retagged, not in flight, NOT collected; no duplicate")
	var arrival: Vector3 = seen.get("arrival", Vector3.INF)
	var rescue_at: Vector3 = seen.get("rescue_pos", Vector3.INF)
	check(AreaBounds.contains(arena.areas.get_bounds(), rescue_at) and flat(rescue_at, arrival) <= 3.5,
		"it lies at its usual safe point near the arrival, inside the Cistern")
	check((seen.get("ordinary_pos", Vector3.INF) as Vector3) == ordinary0 and not bool(seen.get("ordinary_pulled", true))
		and not bool(seen.get("ordinary_present", true)), "the surface Cure's flight was cancelled where it was (hidden, surface-owned)")
	check((seen.get("gland_pos", Vector3.INF) as Vector3) == g0 and not bool(seen.get("gland_flying", true))
		and StringName(seen.get("gland_area", &"")) == &"surface" and int(seen.get("flights", -1)) == 0,
		"the surface gland's flight was cancelled where it was; it was not carried")
	# Underground: nothing of the surface moves or is collected, even standing
	# on its spot.
	var arrival_feet := feet_of(arena)
	arena.player.global_position = Vector3(ordinary0.x, arrival_feet.y, ordinary0.z)
	steps(arena, 0.25)
	await settle(4)
	check(is_live(ordinary) and ordinary.global_position == ordinary0 and gland_pos(arena, g) == g0
		and model.area_count(&"surface") == 1 and model.pickups == 0, "no off-area pull or collection")
	arena.player.global_position = arrival_feet
	# The carried rescue Cure is pulled normally in its new area and heals.
	var healed := picked(arena, &"rescue", "healed")
	fly_to_feet(arena, rescue)
	await settle(6)
	check(not state.is_infected() and not is_live(rescue) and picked(arena, &"rescue", "healed") == healed + 1,
		"after the travel it was pulled and healed once, by the normal overlap")
	await resolve_modals(arena)
	# A Cistern gland within 7 m of a resonant player is pulled and collected
	# (this replaces the former Shard-only expectation of cure_resonance.gd).
	var cistern_gland := gland_at(arena, feet_of(arena) + Vector3(2.5, 0.0, 0.0))
	var refreshes := model.refreshes
	steps(arena, 0.5)
	check(cistern_gland > 0 and gland(arena, cistern_gland).is_empty() and model.refreshes == refreshes + 1
		and model.area_count(&"surface") == 1, "a Cistern gland 2.5 m away was pulled in and refreshed the buff")
	# Return: the surface items resume only now, while still resonant. The
	# same observer is safe here: the consumed rescue Cure is reached only
	# through its WeakRef (no freed capture), and it records nothing for it.
	seen.clear()
	arena.travel.arrived.connect(on_arrived)
	paused = false
	check(arena.travel.debug_travel_now(true), "the way back to the surface starts")
	await frames(10)
	paused = true
	arena.travel.arrived.disconnect(on_arrived)
	arena.travel.resolved.disconnect(hold)
	check(arena.get_area_id() == &"surface" and res.is_active(), "back on the surface, still resonant")
	check(seen.has("arrival") and not seen.has("rescue_pos") and not is_live(rescue_ref.get_ref()),
		"the consumed rescue Cure did not come back (observer ran without it)")
	check((seen.get("ordinary_pos", Vector3.INF) as Vector3) == ordinary0 and bool(seen.get("ordinary_present", false))
		and not bool(seen.get("ordinary_pulled", true)) and (seen.get("gland_pos", Vector3.INF) as Vector3) == g0,
		"the surface items are where they stopped, shown again, not yet pulled")
	check(bool(arena.areas.model.home_portal_retired),
		"production still retires the one-shot home portal after the completed trial's return")
	arena.player.global_position = start
	arena.advance_frame(STEP)
	check(is_pulled(ordinary) and bool(gland(arena, g).flying), "the next PLAYING step pulls them again")
	fly_to_feet(arena, ordinary)
	steps(arena, 0.2)
	await settle(6)
	check(not is_live(ordinary) and state.cures == 1 and gland(arena, g).is_empty(), "both arrived and were collected once")
	await to_title()


# ------------------------------------------------------------------ SECURED --

func _test_secured() -> void:
	var arena: Node = await new_arena(0, MODE_SURVIVAL)
	var res: Node = arena.resonance
	var model: ResonanceGlandModel = res.model
	var state: RunState = arena.run_state
	check(grant(arena), "Resonance active in Timed Survival")
	var boss := finale_boss(arena)
	check(boss != null and res.is_active(), "the real finale boss emerged; still resonant")
	if boss == null:
		await to_title()
		return
	var feet := feet_of(arena)
	var cure := cure_at(arena, Vector3(5.0, 0.0, 0.0))
	var g := gland_at(arena, feet + Vector3(-5.0, 0.0, 0.0))
	arena.advance_frame(STEP)
	check(is_pulled(cure) and bool(gland(arena, g).flying), "a Cure and a gland fly before the finale kill")
	var cure0: Vector3 = cure.global_position
	var g0 := gland_pos(arena, g)
	kill(boss)
	check(int(arena.flow_state) == FLOW_SECURED and not is_pulled(cure) and not bool(gland(arena, g).flying)
		and int(res.flight_count()) == 0, "the secured finale landed every flight")
	check(cure.global_position == cure0 and gland_pos(arena, g) == g0, "where they were")
	var left: float = res.remaining_seconds()
	for index in range(30):
		if int(arena.flow_state) != FLOW_SECURED:
			break
		arena.advance_secured(STEP)
	check(cure.global_position == cure0 and gland_pos(arena, g) == g0 and is_live(cure),
		"SECURED frames (and the shard sweep) never move them")
	# Standing on both in SECURED: no gland pickup, no Cure collection.
	arena.player.global_position = Vector3(cure0.x, feet.y, cure0.z)
	await settle(4)
	arena.player.global_position = Vector3(g0.x, feet.y, g0.z)
	for index in range(5):
		if int(arena.flow_state) == FLOW_SECURED:
			arena.advance_secured(STEP)
	await settle(2)
	check(is_live(cure) and state.cures == 0 and not gland(arena, g).is_empty() and model.pickups == 0
		and is_equal_approx(res.remaining_seconds(), left), "SECURED collects neither; the buff stays frozen")
	await to_title()


# ------------------------------------------------------- result and restart --

func _test_result_and_restart() -> void:
	var arena: Node = await new_arena()
	var res: Node = arena.resonance
	var model: ResonanceGlandModel = res.model
	var state: RunState = arena.run_state
	var feet := feet_of(arena)
	var cure := cure_at(arena, Vector3(5.0, 0.0, 0.0))
	var g := gland_at(arena, feet + Vector3(-5.0, 0.0, 0.0))
	check(grant(arena), "Resonance active")
	arena.advance_frame(STEP)
	check(is_pulled(cure) and bool(gland(arena, g).flying), "both fly")
	var cure0: Vector3 = cure.global_position
	var g0 := gland_pos(arena, g)
	arena.finish_run(false, &"hit")
	await frames(2)
	paused = true
	check(int(arena.flow_state) == FLOW_RESULT and not is_pulled(cure) and not bool(gland(arena, g).flying)
		and int(res.flight_count()) == 0 and not res.is_active(), "the result closes Resonance and lands every flight")
	arena.advance_frame(STEP)
	res.advance(STEP)
	arena.player.global_position = Vector3(cure0.x, feet.y, cure0.z)
	await settle(4)
	check(cure.global_position == cure0 and gland_pos(arena, g) == g0 and state.cures == 0 and model.pickups == 0,
		"after the result nothing moves or is collected")
	var old_res: Node = res
	var fresh: Node = await new_arena()
	check(not is_instance_valid(old_res) and not bool(fresh.resonance.is_active()) and int(fresh.resonance.flight_count()) == 0
		and int(fresh.cures.resonance_pull_starts) == 0 and int(fresh.resonance.model.flight_starts) == 0,
		"Restart: a fresh run without buff, flights or pull history")
	await to_title()


# ---------------------------------------------------------- streams and caps --

func _test_streams_and_caps() -> void:
	var arena: Node = await new_arena()
	var res: Node = arena.resonance
	var model: ResonanceGlandModel = res.model
	var cures: Node = arena.cures
	var start := feet_of(arena)
	check(grant(arena), "Resonance active")
	# Pull-only frames draw from no stream.
	var cure := cure_at(arena, Vector3(5.0, 0.0, 0.0))
	gland_at(arena, start + Vector3(-5.0, 0.0, 0.0))
	var loot0: int = cures.loot_rng.state
	var gland0 := model.rng.state
	var rolls0: int = cures.economy.normal_rolls
	steps(arena, 0.6)
	check(is_live(cure) and cures.loot_rng.state == loot0 and model.rng.state == gland0 and cures.economy.normal_rolls == rolls0,
		"pulling for 0.6 s drew no Cure or gland random number")
	# Genuine kills while resonant: each stream advances exactly once per roll.
	var loot_ref := RandomNumberGenerator.new()
	loot_ref.seed = SEED
	loot_ref.state = cures.loot_rng.state
	var gland_ref := RandomNumberGenerator.new()
	gland_ref.seed = ResonanceGlandModel.derive_seed(SEED)
	gland_ref.state = model.rng.state
	var gland_rolls := model.rolls
	var cure_rolls := 0
	for index in range(24):
		var walker := spawn(arena, start + Vector3(-21.0 + float(index % 8) * 3.0, 0.0, 14.0 + floorf(float(index) / 8.0) * 3.0))
		var before: int = cures.economy.normal_rolls
		kill(walker)
		var rolled: int = cures.economy.normal_rolls - before
		for roll in range(rolled):
			loot_ref.randf()
		cure_rolls += rolled
		arena.advance_frame(STEP)
	for roll in range(model.rolls - gland_rolls):
		gland_ref.randf()
	check(cures.loot_rng.state == loot_ref.state, "the Cure stream advanced once per Cure roll (%d rolls)" % cure_rolls)
	check(model.rng.state == gland_ref.state, "the gland stream advanced once per gland roll (%d rolls)" % (model.rolls - gland_rolls))
	# Caps are unchanged by the pull.
	for pickup: Node in cures.live_pickups():
		pickup.call(&"consume")
	var cap: int = arena.run_state.rules.max_cure_pickups
	for index in range(cap):
		cure_at(arena, Vector3(2.0 + float(index), 0.0, 3.0))
	arena.advance_frame(STEP)
	check(cures.live_pickups().size() == cap and cures.spawn_cure(start + Vector3(1.0, 0.0, -3.0), false) == null,
		"the global Cure cap still skips an ordinary drop while Cures fly")
	while model.ground_count() < ResonanceGlandModel.MAX_GROUND:
		if gland_at(arena, start + Vector3(0.0, 0.0, 9.0 + float(model.ground_count()))) == 0:
			break
	model.cooldown_remaining = 0.0
	check(model.ground_count() == ResonanceGlandModel.MAX_GROUND
		and res.on_enemy_killed(start + Vector3(12.0, 0.0, 0.0), 1.0, false, false) == ResonanceGlandModel.DROP_CAP,
		"the gland cap of two still holds")
	await to_title()


# -------------------------------------------------------------------- oasis --

func open_oasis(arena: Node) -> bool:
	# The REAL path: a site, the player in its ring, the completed channel.
	if not is_instance_valid(arena.oases.site) and not bool(arena.oases.debug_spawn_now()):
		return false
	var site: Vector3 = arena.oases.site.global_position
	arena.player.global_position = site + Vector3(0.6, 0.0, 0.0)
	arena.oasis.advance_channel(2.0)
	await frames(3)
	return int(arena.flow_state) == FLOW_OASIS and bool(arena.oasis.rewards.has_offer())


func _test_oasis_resonant_water() -> void:
	var arena: Node = await new_arena(0, MODE_ENDLESS, pool_rules({&"resonant_water": 100.0, &"fresh_insight": 100.0,
		&"swift_sands": 100.0}))
	var res: Node = arena.resonance
	var model: ResonanceGlandModel = res.model
	var state: RunState = arena.run_state
	check(await open_oasis(arena) and arena.oasis.rewards.option_ids().has(&"resonant_water"), "Resonant Water is offered")
	var expected := {"en": ["Cures", "Glands"], "de": ["Heilmittel", "Resonanzdrüsen"], "pl": ["leki", "gruczoły"]}
	for locale: String in ["en", "de", "pl"]:
		gl.set_locale_now(locale)
		var line := LocText.render(arena.oasis.rewards.get_option(&"resonant_water").lines)
		var words: Array = expected[locale]
		check(line.contains(String(words[0])) and line.contains(String(words[1])) and line.contains("7") and not line.contains("{"),
			"%s card line names Cures and glands: %s" % [locale, line])
	gl.set_locale_now("en")
	var feet := feet_of(arena)
	var cure := cure_at(arena, Vector3(4.0, 0.0, 0.0))
	var g := gland_at(arena, feet + Vector3(-4.0, 0.0, 0.0))
	check(cure != null and g > 0, "a Cure and a gland lie 4 m from the drinker")
	var cure0: Vector3 = cure.global_position
	await frames(4)
	check(cure.global_position == cure0 and int(arena.flow_state) == FLOW_OASIS, "the OASIS modal moves nothing")
	var before: int = arena.oasis.claims
	arena.oasis.choose(arena.oasis.rewards.token, &"resonant_water")
	check(int(arena.oasis.claims) == before + 1 and model.reward_grants == 1 and is_equal_approx(res.remaining_seconds(), 30.0),
		"claimed: the SAME buff runs 30 s")
	check(cure.global_position == cure0 and int(res.flight_count()) == 0, "the grant itself pulls nothing")
	await resolve_modals(arena)
	arena.advance_frame(STEP)
	check(is_pulled(cure) and bool(gland(arena, g).flying) and int(res.pull_steps) >= 1,
		"Resonant Water drives the same pull (one owner: no second timer)")
	fly_to_feet(arena, cure)
	await settle(6)
	check(not is_live(cure) and state.cures == 1 and gland(arena, g).is_empty() and model.pulled_pickups == 1,
		"both were collected on arrival through the normal paths")
	await to_title()


# ----------------------------------------------------------------- shard XP --

func _test_shard_xp_exact() -> void:
	var arena: Node = await new_arena()
	var shards: MutationShardModel = arena.shards.model
	var state: RunState = arena.run_state
	var feet := feet_of(arena)
	for index in range(5):
		var angle := TAU * float(index) / 5.0
		arena.shards.drop(feet + Vector3(cos(angle), 0.0, sin(angle)) * 5.0, 3)
	var cure := cure_at(arena, Vector3(0.0, 0.0, 4.5))
	gland_at(arena, feet + Vector3(0.0, 0.0, -4.5))
	var xp0 := state.total_xp
	check(grant(arena), "Resonance active with five 3 XP shards, a Cure and a gland around")
	for index in range(60):
		arena.advance_frame(STEP)
		if shards.moving_count() == 0 and shards.owed == 0 and shards.live_count() == 0:
			break
	await settle(6)
	check(state.total_xp == xp0 + 15 and shards.is_conserved() and shards.live_count() == 0,
		"the shards paid exactly 15 XP while Cures and glands were pulled too")
	check(not is_live(cure) and state.cures == 1 and arena.resonance.model.pulled_pickups == 1,
		"the Cure and the gland were collected; neither paid XP")
	await to_title()
