extends SceneTree

# ---------------------------------------------------------------------------
# CURE & RESONANCE: the Cure pixel-art ampoule and the Resonance Gland drop.
# Headless; real arenas under all four persistence leases; the real
# input/locale/audio/progress files are compared by SHA-256 before and after.
#
#   shard radius  the explicit, sanitized collection radius of
#                 MutationShardModel: the default keeps the 3x3 query and the
#                 1.75 m boundary; 7 m reaches OUTER buckets (positive and
#                 negative cell coordinates, diagonals, the exact reach edge),
#                 other areas stay untouched, invalid radii fall back, the
#                 return to 1.75 m keeps flights already under way, exact XP
#   gland model   seed derivation and repeatability, gate order (no chance,
#                 bad point, cooldown, cap across areas) with no random draw
#                 when suppressed, the cooldown starting only at a real drop,
#                 the 20 s ground lifetime (also off-area), 0.75 m reach, the
#                 exact 30 s buff, refresh without stacking, two glands at
#                 once, invalid deltas, the closed ledger
#   art           the 12x16 ampoule (crisp, shared, billboard, turquoise
#                 fluid, cross label, rescue 1.35x) and the 14x12 gland
#                 (crisp, shared, wider than tall, luminous core, flat
#                 additive glow pool); neither reads as a violet shard
#   composition   the controller right after the shards, chests last, wired
#                 once, a fixed pool of two slots, no light/Area3D/body,
#                 nothing under Pickups, its own RNG stream
#   bad delta     the REAL controller's advance(NaN / +INF / -1) next to an
#                 uncollected gland: no pickup, buff, radius, cooldown or
#                 ground-age change, no sound/tint/changed/visual pass,
#                 counted once each; the next finite step collects once
#   cure pickups  normal/rescue ampoules share cached meshes, the PixelShadows
#                 blot, unchanged trigger/lifetimes/sources, the expiry blink,
#                 area presence, the real physics collection, and a reward
#                 chest's full-pouch overflow as an ordinary ground ampoule
#   kills         genuine kills roll the SAME unscaled chance independently;
#                 the Cure RNG advances exactly once per Cure roll (no gland
#                 draw); both drops from one kill; a full pouch still allows a
#                 gland; the gland cap never suppresses a Cure; carrier/boss/
#                 zero-chance/replayed/removed enemies never drop a gland
#   buff          pickup + the same frame's 7 m shard step, exact XP, one
#                 sound, the player tint, the EN/DE/PL HUD line without
#                 per-frame rewrites or bracketed prompts, refresh, expiry
#                 keeping a flight, the return to 1.75 m, a whole-step
#                 reentrant listener, a level-up queued by collected shards
#   freeze        every non-PLAYING flow state (gate check), pause, a real
#                 upgrade choice, the result (closed, hidden, no stale
#                 callbacks) and Restart (fresh, nothing kept)
#   areas         travel freezes the buff; surface glands are hidden and
#                 uncollectable underground but keep ageing; the cap spans
#                 both areas
#   finale        Timed Survival: the boss never drops a gland, same-frame
#                 kills in SECURED never do, the buff stays frozen through the
#                 SECURED sweep, which still pays every shard exactly
# Waits are fixed step counts; no wall-clock promise is made.
#
# Autoload-dependent production classes (the controllers) are reached only
# through the live arena at runtime, never named in this script.
#
# Run (from the project root, after a fresh import):
#   <godot_console.exe> --headless --path . --audio-driver Dummy \
#       --script res://tests/regression/cure_resonance.gd
# Prints "CURE RESONANCE checks=N failures=M"; exits 1 on failure.
# ---------------------------------------------------------------------------

const ARENA_SCENE := "res://scenes/run/arena.tscn"
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const RUN_FLOW_SCRIPT := "res://scripts/run/run_flow.gd"
const GLAND_CONTROLLER_SCRIPT := "res://scripts/resonance/resonance_gland_controller.gd"
const WALKER := "res://data/enemies/walker.tres"
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
const MODE_ENDLESS := 0
const MODE_SURVIVAL := 1
const FLOW_PLAYING := 0
const FLOW_PAUSED := 1
const FLOW_UPGRADE := 2
const FLOW_RESULT := 3
const FLOW_TRANSITION := 4
const FLOW_OASIS := 5
const FLOW_AREA_TRAVEL := 6
const FLOW_MUTATION := 7
const FLOW_DISCOVERY := 8
const FLOW_ENCOUNTER := 9
const FLOW_SECURED := 10
const STEP := 0.05
const SEED := 4242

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
	_test_shard_radius_query()
	_test_gland_model_gates_and_seed()
	_test_gland_model_timers()
	_test_art()
	_test_flow_gate()
	await _test_composition()
	await _test_invalid_controller_delta()
	await _test_cure_ampoules()
	await _test_cure_collection_and_overflow()
	await _test_kills_and_independent_rng()
	await _test_pickup_radius_and_hud()
	await _test_level_up_and_freeze()
	await _test_result_and_restart()
	await _test_area_presence()
	await _test_secured_finale()
	await _test_all_characters()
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
	print("CURE RESONANCE checks=%d failures=%d" % [checks, failures])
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


func new_arena(character: int = 0, mode: int = MODE_ENDLESS) -> Node:
	paused = false
	session.selected_character = character
	session.selected_mode = mode
	var arena: Node = (load(ARENA_SCENE) as PackedScene).instantiate()
	arena.set("travel_fade_seconds", 0.0)
	for property in ["upgrade_seed", "loot_seed", "spawn_seed", "boss_seed", "oasis_seed", "area_seed"]:
		arena.set(property, SEED)
	change_scene_to_node(arena)
	await frames(4)
	arena.director.spawning_enabled = false
	arena.player.set_physics_process(false)
	arena.run_state.immunity_remaining = 9999.0
	root.gui_release_focus()
	return arena


func to_title() -> void:
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(6)


func flat(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()


func walker_def(chance: float = -1.0) -> EnemyDefinition:
	# The shipped walker, or a TEST-ONLY copy with another drop chance (the
	# shared resource is never modified).
	var shipped := load(WALKER) as EnemyDefinition
	if chance < 0.0:
		return shipped
	var copy := shipped.duplicate() as EnemyDefinition
	copy.cure_drop_chance = chance
	return copy


func spawn(arena: Node, point: Vector3, definition: EnemyDefinition = null, modifiers: Dictionary = {}) -> Node3D:
	var enemy: Node3D = arena.director.spawn_definition(definition if definition != null else walker_def(),
		modifiers, point)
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


func steps(arena: Node, seconds: float, step: float = STEP) -> void:
	for index in range(roundi(seconds / step)):
		if int(arena.flow_state) != FLOW_PLAYING:
			return
		arena.advance_frame(step)


func resolve_modals(arena: Node) -> void:
	for attempt in range(80):
		var state := int(arena.flow_state)
		if state == FLOW_PLAYING or state == FLOW_SECURED or state == FLOW_RESULT:
			return
		await frames(2)
		state = int(arena.flow_state)
		if state == FLOW_UPGRADE and not arena.level_ups.current_offer.is_empty():
			arena.level_ups.choose(arena.level_ups.current_offer[0])
		elif state == FLOW_MUTATION:
			arena.mutation.choose(arena.mutation.get_offer_token(), MutationState.DECLINE)
	await frames(1)


func collect_playing(arena: Node, max_frames: int = 200) -> int:
	# PLAYING frames until nothing flies or is owed (choices resolved through
	# the real modal); bounded.
	var used := 0
	for attempt in range(max_frames):
		var state := int(arena.flow_state)
		if state == FLOW_PLAYING:
			if arena.shards.model.moving_count() == 0 and arena.shards.model.owed == 0:
				return used
			arena.advance_frame(STEP)
			used += 1
		elif state == FLOW_UPGRADE or state == FLOW_MUTATION:
			await resolve_modals(arena)
			paused = true
		else:
			return used
	return used


func settle_secured(arena: Node, max_frames: int = 400) -> int:
	var used := 0
	for attempt in range(max_frames):
		var state := int(arena.flow_state)
		if state == FLOW_RESULT:
			return used
		if state == FLOW_SECURED:
			if arena.shards.is_settled() and int(arena.run_state.pending_level_ups) == 0 \
					and not bool(arena.mutation.has_pending_choice()):
				return used
			arena.advance_secured(STEP)
			used += 1
		else:
			await resolve_modals(arena)
			paused = true
	return used


func finale_boss(arena: Node) -> Node3D:
	# The REAL finale path (timer -> warning -> BossDirector spawn).
	arena.elapsed_time = 299.9
	arena.advance_frame(0.1)
	steps(arena, 3.5, 0.1)
	var boss: Node3D = arena.bosses.get_boss()
	if boss != null:
		emerge(boss)
	return boss


func force_gland(arena: Node, point: Vector3) -> StringName:
	# The controller's real kill entry with a certain chance; the gland's
	# OWN cooldown is cleared first (test seam on the run-owned model, the
	# Cure economy is never touched).
	arena.resonance.model.cooldown_remaining = 0.0
	return arena.resonance.on_enemy_killed(point, 1.0, false, false)


func attract_count(model: MutationShardModel) -> int:
	var count := 0
	for record: Dictionary in model.records():
		if int(record.state) == MutationShardModel.State.ATTRACT:
			count += 1
	return count


func state_at(model: MutationShardModel, point: Vector3) -> int:
	for record: Dictionary in model.records():
		if flat(record.pos, point) < 0.05:
			return int(record.state)
	return -1


# ------------------------------------------------------------ shard radius --

func _test_shard_radius_query() -> void:
	check(MutationShardModel.query_reach(MutationShardModel.PICKUP_RADIUS) == 1,
		"the default 1.75 m radius keeps the original 3x3 bucket query")
	check(MutationShardModel.query_reach(2.0) == 1 and MutationShardModel.query_reach(2.01) == 2
		and MutationShardModel.query_reach(6.0) == 3 and MutationShardModel.query_reach(7.0) == 4,
		"the query reach is ceil(radius / CELL_SIZE): 7 m visits 4 cells in every direction")
	check(MutationShardModel.sanitized_radius(NAN) == MutationShardModel.PICKUP_RADIUS
		and MutationShardModel.sanitized_radius(INF) == MutationShardModel.PICKUP_RADIUS
		and MutationShardModel.sanitized_radius(-2.0) == MutationShardModel.PICKUP_RADIUS
		and MutationShardModel.sanitized_radius(0.0) == MutationShardModel.PICKUP_RADIUS,
		"invalid radii fall back to the default")
	check(MutationShardModel.sanitized_radius(500.0) == MutationShardModel.MAX_PICKUP_RADIUS
		and MutationShardModel.query_reach(500.0) == MutationShardModel.MAX_QUERY_REACH
		and MutationShardModel.MAX_QUERY_REACH == ceili(MutationShardModel.MAX_PICKUP_RADIUS / MutationShardModel.CELL_SIZE),
		"a huge radius is clamped: the bucket loop stays bounded")
	check(is_equal_approx(MutationShardModel.MERGE_RADIUS, 1.2) and is_equal_approx(MutationShardModel.CELL_SIZE, 2.0)
		and is_equal_approx(MutationShardModel.PICKUP_RADIUS, 1.75), "merge radius, cell size and the default radius are unchanged")
	# Positive cell coordinates: the player at the far corner of cell (0, 0).
	var model := MutationShardModel.new()
	var player := Vector3(1.99, 0.0, 1.99)
	var inside := Vector3(3.69, 0.0, 1.99)
	var outer := Vector3(8.9, 0.0, 1.99)
	var diagonal := Vector3(6.89, 0.0, 6.89)
	var beyond := Vector3(1.99, 0.0, 9.09)
	var diagonal_beyond := Vector3(-3.01, 0.0, -3.01)
	var points: Array[Vector3] = [inside, outer, diagonal, beyond, diagonal_beyond]
	var values := [2, 4, 5, 6, 7]
	for index in range(points.size()):
		model.drop(&"surface", points[index], int(values[index]))
	check(model.live_count() == 5, "five separate shards (no merge between them)")
	model.advance(0.0, player, &"surface")
	check(model.moving_count() == 1 and state_at(model, inside) == MutationShardModel.State.ATTRACT
		and model.last_query_reach == 1, "the default frame activates only the 1.7 m shard (3x3 query)")
	model.advance(0.0, player, &"surface", 7.0)
	check(state_at(model, outer) == MutationShardModel.State.ATTRACT and state_at(model, diagonal) == MutationShardModel.State.ATTRACT,
		"7 m reaches the shard 6.91 m away in OUTER cell (4, 0) and the 6.93 m diagonal in cell (3, 3)")
	check(state_at(model, beyond) == MutationShardModel.State.GROUND and state_at(model, diagonal_beyond) == MutationShardModel.State.GROUND,
		"7.10 m and the 7.07 m diagonal stay on the ground")
	check(model.last_query_reach == 4 and model.max_query_reach_seen == 4 and is_equal_approx(model.last_radius, 7.0),
		"the wide frame used the adapted reach")
	var got := 0
	for step in range(40):
		got += int(model.advance(STEP, player, &"surface", 7.0).xp)
	check(got == 11 and model.owed == 11 and model.live_count() == 2 and model.is_conserved(),
		"exactly the three activated shards were collected (11 XP); the ledger is conserved")
	# Negative cell coordinates: the player at the near corner of cell (-1, -1).
	var negative := MutationShardModel.new()
	var player_n := Vector3(-1.99, 0.0, -1.99)
	var west := Vector3(-8.9, 0.0, -1.99)
	var north := Vector3(-1.99, 0.0, -8.9)
	var east := Vector3(4.9, 0.0, -1.99)
	var corner := Vector3(-6.89, 0.0, -6.89)
	var south_beyond := Vector3(-1.99, 0.0, 5.06)
	for point: Vector3 in [west, north, east, corner, south_beyond]:
		negative.drop(&"surface", point, 3)
	var cistern := negative.drop(&"cistern", player_n + Vector3(3.0, 0.0, 0.0), 9)
	negative.advance(0.0, player_n, &"surface", 7.0)
	check(state_at(negative, west) == MutationShardModel.State.ATTRACT and state_at(negative, north) == MutationShardModel.State.ATTRACT,
		"negative coordinates: the outer cells (-5, -1) and (-1, -5) are reached")
	check(state_at(negative, east) == MutationShardModel.State.ATTRACT and state_at(negative, corner) == MutationShardModel.State.ATTRACT,
		"the opposite side (cell (2, -1)) and the diagonal (-4, -4) are reached")
	check(state_at(negative, south_beyond) == MutationShardModel.State.GROUND, "7.05 m stays on the ground")
	check(int(negative.get_record(cistern).state) == MutationShardModel.State.GROUND,
		"a shard of another area is never activated, whatever the radius")
	# Invalid radius = default; a flight survives the return to 1.75 m.
	var fallback := MutationShardModel.new()
	fallback.drop(&"surface", Vector3(1.7, 0.0, 0.0), 1)
	fallback.drop(&"surface", Vector3(-3.0, 0.0, 0.0), 1)
	fallback.advance(0.0, Vector3.ZERO, &"surface", NAN)
	check(fallback.moving_count() == 1 and is_equal_approx(fallback.last_radius, MutationShardModel.PICKUP_RADIUS),
		"a NaN radius behaves exactly like the default")
	var back := MutationShardModel.new()
	back.drop(&"surface", Vector3(6.0, 0.0, 0.0), 4)
	back.advance(STEP, Vector3.ZERO, &"surface", 7.0)
	back.drop(&"surface", Vector3(0.0, 0.0, 5.0), 3)
	var collected := 0
	for step in range(20):
		collected += int(back.advance(STEP, Vector3.ZERO, &"surface").xp)
	check(collected == 4 and back.live_count() == 1 and int((back.records()[0] as Dictionary).state) == MutationShardModel.State.GROUND,
		"after the return to 1.75 m the flight already under way finishes (4 XP); a 5 m shard stays")
	check(back.is_conserved() and back.owed == 4, "exact XP across the radius change")


# ------------------------------------------------------------- gland model --

func _test_gland_model_gates_and_seed() -> void:
	var derived := ResonanceGlandModel.derive_seed(SEED)
	check(ResonanceGlandModel.derive_seed(0) == 0, "a random loot seed (0) gives a random gland stream")
	check(derived != 0 and derived == ResonanceGlandModel.derive_seed(SEED) and derived != SEED
		and derived != ResonanceGlandModel.derive_seed(SEED + 1), "the gland seed is derived deterministically and differs from the loot seed")
	# Repeatability: two models from the same seed decide identically.
	var a := ResonanceGlandModel.new(derived)
	var b := ResonanceGlandModel.new(derived)
	var trace_a: Array[StringName] = []
	var trace_b: Array[StringName] = []
	for index in range(400):
		var point := Vector3(float(index % 20), 0.0, 0.0)
		trace_a.append(a.try_drop(0.35, &"surface", point))
		trace_b.append(b.try_drop(0.35, &"surface", point))
		a.collect_near(&"surface", point)
		b.collect_near(&"surface", point)
		a.advance(1.0)
		b.advance(1.0)
	check(trace_a == trace_b and a.drops == b.drops and a.drops > 3 and a.rng.state == b.rng.state,
		"the same seed reproduces every decision (%d drops)" % a.drops)
	check(a.drops <= ceili(400.0 / ResonanceGlandModel.SPAWN_COOLDOWN) + 1, "the 30 s cooldown bounds the drop rate")
	# Gate order: no chance / bad point never count and never draw.
	var m := ResonanceGlandModel.new(derived)
	var state0 := m.rng.state
	check(m.try_drop(0.0, &"surface", Vector3.ZERO) == ResonanceGlandModel.DROP_NO_CHANCE
		and m.try_drop(-0.5, &"surface", Vector3.ZERO) == ResonanceGlandModel.DROP_NO_CHANCE
		and m.try_drop(NAN, &"surface", Vector3.ZERO) == ResonanceGlandModel.DROP_NO_CHANCE
		and m.opportunities == 0 and m.rolls == 0 and m.rng.state == state0, "zero/invalid chance: no opportunity and no random draw")
	check(m.try_drop(1.0, &"surface", Vector3(INF, 0.0, 0.0)) == ResonanceGlandModel.DROP_REFUSED and m.rng.state == state0
		and m.ground_count() == 0, "a non-finite point is refused without a draw")
	check(m.is_cooldown_ready() and m.try_drop(1.0, &"surface", Vector3.ZERO) == ResonanceGlandModel.DROP_SUCCESS
		and m.ground_count() == 1 and is_equal_approx(m.cooldown_remaining, ResonanceGlandModel.SPAWN_COOLDOWN) and m.last_drop_id > 0,
		"ready at run start; the cooldown starts once a gland really exists")
	var rolls := m.rolls
	var state1 := m.rng.state
	check(m.try_drop(1.0, &"surface", Vector3(5.0, 0.0, 0.0)) == ResonanceGlandModel.DROP_COOLDOWN and m.rolls == rolls
		and m.rng.state == state1 and m.suppressed_cooldown == 1, "the cooldown suppresses before rolling")
	m.advance(19.5)
	check(m.ground_count() == 1 and not m.is_cooldown_ready(), "19.5 s: the gland still lies there")
	m.advance(0.5)
	check(m.ground_count() == 0 and m.ground_expired == 1 and not m.is_cooldown_ready(),
		"20 active seconds: the ground gland expired; the cooldown keeps running on its own")
	check(m.try_drop(1.0, &"surface", Vector3.ZERO) == ResonanceGlandModel.DROP_COOLDOWN, "an empty floor does not skip the cooldown")
	m.advance(9.5)
	check(not m.is_cooldown_ready(), "29.5 s after the drop the cooldown still runs")
	m.advance(0.5)
	check(m.is_cooldown_ready() and m.try_drop(1.0, &"surface", Vector3.ZERO) == ResonanceGlandModel.DROP_SUCCESS,
		"exactly 30 active seconds later the next gland may drop")
	# Cap: two glands in total across all areas.
	var capped := ResonanceGlandModel.new(derived)
	capped.try_drop(1.0, &"surface", Vector3.ZERO)
	capped.cooldown_remaining = 0.0
	capped.try_drop(1.0, &"cistern", Vector3(1.0, 0.0, 0.0))
	capped.cooldown_remaining = 0.0
	var cap_rolls := capped.rolls
	var cap_state := capped.rng.state
	check(capped.try_drop(1.0, &"surface", Vector3(9.0, 0.0, 0.0)) == ResonanceGlandModel.DROP_CAP and capped.rolls == cap_rolls
		and capped.rng.state == cap_state and capped.ground_count() == ResonanceGlandModel.MAX_GROUND
		and capped.area_count(&"surface") == 1 and capped.area_count(&"cistern") == 1, "at most two ground glands across both areas")
	check(capped.collect_near(&"surface", Vector3(1.0, 0.0, 0.0)) == 0 and capped.ground_count() == 2,
		"standing on a Cistern gland's spot in the surface frame takes nothing")
	# The closed ledger.
	capped.close()
	var opportunities := capped.opportunities
	check(capped.try_drop(1.0, &"surface", Vector3.ZERO) == ResonanceGlandModel.DROP_REFUSED and capped.opportunities == opportunities
		and capped.collect_near(&"cistern", Vector3(1.0, 0.0, 0.0)) == 0, "a closed ledger drops and collects nothing")
	var aged := float((capped.records()[0] as Dictionary).age)
	capped.advance(5.0)
	check(is_equal_approx(float((capped.records()[0] as Dictionary).age), aged) and capped.collection_radius() == ResonanceGlandModel.BASE_RADIUS,
		"a closed ledger never ages and reports the base radius")


func _test_gland_model_timers() -> void:
	var m := ResonanceGlandModel.new(ResonanceGlandModel.derive_seed(77))
	m.try_drop(1.0, &"surface", Vector3.ZERO)
	check(m.collect_near(&"surface", Vector3(0.76, 0.0, 0.0)) == 0 and m.ground_count() == 1, "0.76 m: outside the 0.75 m reach")
	check(m.collect_near(&"surface", Vector3(0.0, 0.0, 0.74)) == 1 and m.is_active()
		and m.remaining_seconds() == ResonanceGlandModel.BUFF_SECONDS and m.collection_radius() == ResonanceGlandModel.BUFF_RADIUS
		and m.activations == 1, "0.74 m: taken; 30 s of Resonance at 7 m")
	check(m.collect_near(&"surface", Vector3.ZERO) == 0 and m.pickups == 1, "a taken gland can never be taken again")
	for index in range(59):
		m.advance(0.5)
	check(m.is_active() and is_equal_approx(m.remaining_seconds(), 0.5) and m.collection_radius() == ResonanceGlandModel.BUFF_RADIUS,
		"29.5 active seconds later it is still active")
	var tick := m.advance(0.5)
	check(bool(tick.buff_expired) and not m.is_active() and m.remaining_seconds() == 0.0
		and m.collection_radius() == ResonanceGlandModel.BASE_RADIUS and m.buff_expirations == 1, "it expires exactly at 30 s and returns to 1.75 m")
	m.advance(0.5)
	check(m.buff_expirations == 1, "expiry is reported once")
	# Refresh, never stack.
	m.cooldown_remaining = 0.0
	m.try_drop(1.0, &"surface", Vector3.ZERO)
	m.collect_near(&"surface", Vector3.ZERO)
	m.advance(10.0)
	m.cooldown_remaining = 0.0
	m.try_drop(1.0, &"surface", Vector3.ZERO)
	m.collect_near(&"surface", Vector3.ZERO)
	check(m.remaining_seconds() == ResonanceGlandModel.BUFF_SECONDS and m.refreshes == 1
		and m.collection_radius() == ResonanceGlandModel.BUFF_RADIUS, "a second pickup REFRESHES to 30 s (not 50 s) and keeps 7 m")
	# Two glands at once: one refresh, two pickups.
	var both := ResonanceGlandModel.new(ResonanceGlandModel.derive_seed(78))
	both.try_drop(1.0, &"surface", Vector3.ZERO)
	both.cooldown_remaining = 0.0
	both.try_drop(1.0, &"surface", Vector3(0.3, 0.0, 0.0))
	check(both.collect_near(&"surface", Vector3(0.15, 0.0, 0.0)) == 2 and both.pickups == 2 and both.activations == 1
		and both.refreshes == 0 and both.remaining_seconds() == ResonanceGlandModel.BUFF_SECONDS
		and both.collection_radius() == ResonanceGlandModel.BUFF_RADIUS, "two glands at once: 30 s once, radius 7 m (no stacking)")
	# Invalid deltas.
	var before := both.remaining_seconds()
	both.advance(NAN)
	both.advance(-1.0)
	both.advance(INF)
	check(both.remaining_seconds() == before and both.ignored_deltas == 3, "NaN, negative and infinite deltas are ignored")
	# Off-area ageing.
	var away := ResonanceGlandModel.new(ResonanceGlandModel.derive_seed(79))
	away.try_drop(1.0, &"cistern", Vector3.ZERO)
	for index in range(39):
		away.advance(0.5)
		away.collect_near(&"surface", Vector3.ZERO)
	check(away.ground_count() == 1 and away.pickups == 0, "a Cistern gland is never collected by surface frames")
	away.advance(0.5)
	check(away.ground_count() == 0 and away.ground_expired == 1, "it ages in every PLAYING frame and expires after 20 s")
	check(is_equal_approx(ResonanceGlandModel.BLINK_SECONDS, 4.0) and is_equal_approx(ResonanceGlandModel.PICKUP_REACH, 0.75)
		and is_equal_approx(ResonanceGlandModel.GROUND_LIFETIME, 20.0) and ResonanceGlandModel.MAX_GROUND == 2
		and is_equal_approx(ResonanceGlandModel.BASE_RADIUS, MutationShardModel.PICKUP_RADIUS), "documented tuning values")


# --------------------------------------------------------------------- art --

func _hue_distance(a: float, b: float) -> float:
	var d := absf(a - b)
	return minf(d, 1.0 - d)


func _test_art() -> void:
	var shard_color: Color = MutationShardArt.PALETTE["f"]
	var shard_hue: float = shard_color.h
	# The ampoule.
	check(CureArt.pixel_dimensions() == Vector2i(12, 16), "the ampoule is 12 x 16 art pixels")
	var normal := CureArt.texture_for(CureArt.Variant.NORMAL)
	var rescue := CureArt.texture_for(CureArt.Variant.RESCUE)
	check(normal == CureArt.texture_for(CureArt.Variant.NORMAL) and rescue == CureArt.texture_for(CureArt.Variant.RESCUE)
		and normal != rescue, "one cached texture per variant")
	check(CureArt.quad_mesh(CureArt.Variant.NORMAL) == CureArt.quad_mesh(CureArt.Variant.NORMAL)
		and CureArt.quad_mesh(CureArt.Variant.RESCUE) != CureArt.quad_mesh(CureArt.Variant.NORMAL), "one cached quad per variant")
	var rescue_ratio := CureArt.world_size(CureArt.Variant.RESCUE) / CureArt.world_size(CureArt.Variant.NORMAL)
	check(is_equal_approx(rescue_ratio.x, 1.35) and is_equal_approx(rescue_ratio.y, 1.35), "the rescue ampoule keeps the 1.35x scale")
	var material := CureArt.quad_mesh(CureArt.Variant.NORMAL).material as StandardMaterial3D
	check(material != null and material.texture_filter == BaseMaterial3D.TEXTURE_FILTER_NEAREST
		and material.transparency == BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR
		and material.shading_mode == BaseMaterial3D.SHADING_MODE_UNSHADED
		and material.billboard_mode == BaseMaterial3D.BILLBOARD_ENABLED, "nearest, alpha scissor, unshaded, camera-facing")
	check(CureArt.count_key("c") == 12 and CureArt.count_key("w") > CureArt.count_key("c") and CureArt.count_key("h") >= 6
		and CureArt.count_key("s") > 0 and CureArt.count_key("t") > 0, "label with a cross, glass highlight, stopper and fluid")
	var image := normal.get_image()
	var crisp := true
	var violet := 0
	for y in range(image.get_height()):
		for x in range(image.get_width()):
			var pixel := image.get_pixel(x, y)
			if pixel.a > 0.001 and pixel.a < 0.999:
				crisp = false
			if pixel.a > 0.5 and pixel.s > 0.3 and _hue_distance(pixel.h, shard_hue) < 0.06:
				violet += 1
	var fluid: Color = CureArt.color_for("t", CureArt.Variant.NORMAL)
	check(crisp and image.get_width() == 12 and image.get_height() == 16, "crisp ampoule pixels")
	check(violet == 0 and fluid.h > 0.38 and fluid.h < 0.52, "turquoise-green fluid; no shard-violet pixel")
	# The gland.
	var size := ResonanceGlandArt.pixel_dimensions()
	check(size == Vector2i(14, 12) and size.x > size.y, "the gland is a 14 x 12 organ, wider than tall")
	var gland := ResonanceGlandArt.texture()
	check(gland == ResonanceGlandArt.texture() and ResonanceGlandArt.quad_mesh() == ResonanceGlandArt.quad_mesh()
		and ResonanceGlandArt.halo_mesh() == ResonanceGlandArt.halo_mesh(), "texture, organ quad and glow pool are cached and shared")
	var gimage := gland.get_image()
	var gland_crisp := true
	var gland_violet := 0
	var gland_turquoise := 0
	var bright_core := 0
	for y in range(gimage.get_height()):
		for x in range(gimage.get_width()):
			var pixel := gimage.get_pixel(x, y)
			if pixel.a > 0.001 and pixel.a < 0.999:
				gland_crisp = false
			if pixel.a < 0.5:
				continue
			if pixel.s > 0.3 and _hue_distance(pixel.h, shard_hue) < 0.06:
				gland_violet += 1
			if pixel.s > 0.3 and pixel.h > 0.38 and pixel.h < 0.52:
				gland_turquoise += 1
			if pixel.get_luminance() > 0.9:
				bright_core += 1
	check(gland_crisp, "crisp gland pixels")
	check(gland_violet == 0 and gland_turquoise == 0, "never the shards' violet nor the Cure's turquoise")
	check(ResonanceGlandArt.core_pixels() >= 9 and bright_core >= 2, "a luminous crystal core in the middle")
	var gmat := ResonanceGlandArt.quad_mesh().material as StandardMaterial3D
	var halo := ResonanceGlandArt.halo_mesh()
	var hmat := halo.material as StandardMaterial3D
	check(gmat.billboard_mode == BaseMaterial3D.BILLBOARD_ENABLED and gmat.transparency == BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR
		and gmat.texture_filter == BaseMaterial3D.TEXTURE_FILTER_NEAREST, "the organ is a camera-facing crisp quad")
	check(halo is PlaneMesh and hmat.blend_mode == BaseMaterial3D.BLEND_MODE_ADD and hmat.depth_draw_mode == BaseMaterial3D.DEPTH_DRAW_DISABLED
		and hmat.billboard_mode == BaseMaterial3D.BILLBOARD_DISABLED, "the glow is a flat additive pool that never writes depth")
	var shapes_differ := true
	for tier in range(MutationShardArt.tier_count()):
		if MutationShardArt.pixel_dimensions(tier) == size or MutationShardArt.pixel_dimensions(tier) == CureArt.pixel_dimensions():
			shapes_differ = false
	check(shapes_differ and CureArt.pixel_dimensions().y > CureArt.pixel_dimensions().x, "three distinct silhouettes: tall ampoule, wide organ, shard tiers")


# ------------------------------------------------------------- flow gate --

func _test_flow_gate() -> void:
	# The controller advances ONLY in PLAYING. Every other flow state (pause,
	# every modal, travel, SECURED, result, transition) freezes the buff.
	var flow: Variant = load(RUN_FLOW_SCRIPT).new()
	var controller: Node = load(GLAND_CONTROLLER_SCRIPT).new()
	controller.setup(flow, null, null, SEED)
	var frozen := true
	for state in [FLOW_PAUSED, FLOW_UPGRADE, FLOW_RESULT, FLOW_TRANSITION, FLOW_OASIS, FLOW_AREA_TRAVEL, FLOW_MUTATION,
			FLOW_DISCOVERY, FLOW_ENCOUNTER, FLOW_SECURED]:
		flow.state = state
		controller.model.buff_remaining = 12.0
		controller.advance(1.0)
		if not is_equal_approx(float(controller.model.buff_remaining), 12.0):
			frozen = false
	check(frozen, "pause, upgrade, oasis, travel, mutation, discovery, encounter, SECURED, result and transition freeze the buff")
	flow.state = FLOW_PLAYING
	controller.advance(1.0)
	check(is_equal_approx(float(controller.model.buff_remaining), 11.0), "a PLAYING frame advances it")
	controller.free()


# ------------------------------------------------------------ composition --

func _test_composition() -> void:
	var arena: Node = await new_arena()
	paused = true
	var controllers: Node = arena.get_node("Controllers")
	var res: Node = arena.resonance
	check(res != null and res.get_parent() == controllers and res.get_index() == arena.shards.get_index() + 1,
		"the Resonance controller is composed right after the shards")
	check(controllers.get_child(controllers.get_child_count() - 1) == arena.reward_chests, "the reward chests stay last")
	check(res.flow == arena.flow and res.player == arena.player and res.changed.get_connections().size() == 1,
		"wired once to the single RunFlow and the player")
	var model: ResonanceGlandModel = res.model
	check(model.seed_value == ResonanceGlandModel.derive_seed(SEED) and model.rng != arena.cures.loot_rng,
		"its own RNG stream, derived from the loot seed")
	var visual: Node3D = res.get_visual_root()
	check(visual.get_child_count() == ResonanceGlandModel.MAX_GROUND, "a fixed pool of two gland slots")
	var shared := true
	for slot: Node3D in res.get_slots():
		var organ := slot.get_node("Organ") as MeshInstance3D
		var halo := slot.get_node("Halo") as MeshInstance3D
		if organ.mesh != ResonanceGlandArt.quad_mesh() or halo.mesh != ResonanceGlandArt.halo_mesh() \
				or slot.get_node_or_null("GroundShadow") == null or organ.cast_shadow != GeometryInstance3D.SHADOW_CASTING_SETTING_OFF:
			shared = false
	check(shared, "every slot shares the cached organ quad and glow pool and has a pixel shadow")
	check(visual.find_children("*", "Light3D", true, false).is_empty() and visual.find_children("*", "Area3D", true, false).is_empty()
		and visual.find_children("*", "PhysicsBody3D", true, false).is_empty(), "no light, Area3D or physics body per gland")
	var pickups_before: int = arena.pickups.get_child_count()
	var cure_opportunities: int = arena.cures.economy.normal_opportunities
	var feet: Vector3 = arena.player.global_position
	check(force_gland(arena, feet + Vector3(3.0, 0.0, 0.0)) == ResonanceGlandModel.DROP_SUCCESS and res.ground_count() == 1,
		"a gland drops through the controller's kill entry")
	await frames(1)
	paused = true
	check(arena.pickups.get_child_count() == pickups_before and arena.cures.economy.normal_opportunities == cure_opportunities,
		"nothing is added under Pickups and the Cure economy is untouched")
	check(int(res.visible_count()) == 1 and visual.get_child_count() == ResonanceGlandModel.MAX_GROUND,
		"the gland is drawn by a pooled slot (no node per drop)")
	var record: Dictionary = model.records()[0]
	var point: Vector3 = record.pos
	check(is_equal_approx(point.y, float(arena.areas.current.floor_y)) and flat(point, feet + Vector3(3.0, 0.0, 0.0)) < 0.01,
		"it lies on the floor at the death point")
	await to_title()


func _test_invalid_controller_delta() -> void:
	# The controller's PUBLIC advance() enforces its own contract (no Arena
	# filtering involved): NaN, +INF and a negative delta reject the WHOLE
	# step, so a gland right at the feet is NOT picked up. Then one finite
	# step collects it exactly once, normally.
	check(ResonanceGlandModel.is_valid_delta(0.0) and ResonanceGlandModel.is_valid_delta(STEP)
		and not ResonanceGlandModel.is_valid_delta(NAN) and not ResonanceGlandModel.is_valid_delta(INF)
		and not ResonanceGlandModel.is_valid_delta(-INF) and not ResonanceGlandModel.is_valid_delta(-1.0),
		"finite non-negative deltas (0 included) are valid steps; NaN, INF and negative ones are not")
	var arena: Node = await new_arena()
	paused = true
	var res: Node = arena.resonance
	var model: ResonanceGlandModel = res.model
	var feet: Vector3 = arena.player.global_position
	check(int(arena.flow_state) == FLOW_PLAYING and force_gland(arena, feet + Vector3(0.1, 0.0, 0.0)) == ResonanceGlandModel.DROP_SUCCESS
		and res.ground_count() == 1 and not res.is_active(), "PLAYING, with an uncollected gland 0.1 m from the player")
	var notified := [0]
	var counter := func() -> void:
		notified[0] += 1
	# Connected AFTER the drop (the drop's own notification is not a step).
	res.changed.connect(counter)
	var cooldown0: float = model.cooldown_remaining
	var age0 := float((model.records()[0] as Dictionary).age)
	var sounds: int = res.sound_requests
	var tints: int = res.tint_changes
	var refreshes0: int = res.visual_refreshes
	var ignored0: int = model.ignored_deltas
	var labels := ["NaN", "+INF", "-1"]
	var invalid_deltas: Array[float] = [NAN, INF, -1.0]
	for index in range(invalid_deltas.size()):
		res.advance(invalid_deltas[index])
		var label: String = labels[index]
		check(res.ground_count() == 1 and model.pickups == 0 and model.activations == 0,
			"delta %s: the nearby gland is NOT picked up" % label)
		check(not res.is_active() and res.remaining_seconds() == 0.0 and res.collection_radius() == MutationShardModel.PICKUP_RADIUS,
			"delta %s: no buff and no 7 m radius" % label)
		check(model.cooldown_remaining == cooldown0 and float((model.records()[0] as Dictionary).age) == age0,
			"delta %s: the cooldown and the ground age are unchanged" % label)
		check(int(res.sound_requests) == sounds and int(res.tint_changes) == tints and not bool(arena.player.status_resonance)
			and int(notified[0]) == 0 and int(res.visual_refreshes) == refreshes0,
			"delta %s: no sound, tint, changed notification or visual pass" % label)
		check(model.ignored_deltas == ignored0 + index + 1, "delta %s: counted exactly once as ignored" % label)
	# A finite valid step afterwards collects it exactly once, normally.
	res.advance(STEP)
	check(res.ground_count() == 0 and model.pickups == 1 and model.activations == 1 and res.is_active()
		and res.remaining_seconds() == ResonanceGlandModel.BUFF_SECONDS and res.collection_radius() == ResonanceGlandModel.BUFF_RADIUS,
		"the next finite step collects it once: exactly 30 s at 7 m")
	check(int(res.sound_requests) == sounds + 1 and int(res.tint_changes) == tints + 1 and bool(arena.player.status_resonance)
		and int(notified[0]) == 1 and is_equal_approx(model.cooldown_remaining, cooldown0 - STEP)
		and model.ignored_deltas == ignored0 + 3, "one sound, the tint, one notification; the cooldown ticked by that step only")
	res.advance(STEP)
	check(model.pickups == 1 and int(res.sound_requests) == sounds + 1 and int(notified[0]) == 1,
		"nothing is collected twice")
	res.changed.disconnect(counter)
	await to_title()


# ----------------------------------------------------------- cure ampoules --

func _test_cure_ampoules() -> void:
	var arena: Node = await new_arena()
	paused = true
	var feet: Vector3 = arena.player.global_position
	var normal: Node3D = arena.cures.spawn_cure(feet + Vector3(3.0, 0.0, 0.0), false)
	var normal_b: Node3D = arena.cures.spawn_cure(feet + Vector3(4.0, 0.0, 1.0), false)
	var rescue: Node3D = arena.cures.spawn_cure(feet + Vector3(-3.0, 0.0, 0.0), true)
	check(normal != null and normal_b != null and rescue != null, "normal and rescue cures spawn")
	if normal == null or normal_b == null or rescue == null:
		await to_title()
		return
	check(normal.get_sprite().mesh == CureArt.quad_mesh(CureArt.Variant.NORMAL) and normal_b.get_sprite().mesh == normal.get_sprite().mesh,
		"normal ampoules share one cached quad")
	check(rescue.get_art_variant() == CureArt.Variant.RESCUE and rescue.get_sprite().mesh == CureArt.quad_mesh(CureArt.Variant.RESCUE)
		and bool(rescue.is_rescue), "the rescue cure uses the rescue ampoule")
	var legacy := false
	for pickup: Node3D in [normal, rescue]:
		for part: Node in pickup.find_children("*", "MeshInstance3D", true, false):
			var mesh: Mesh = (part as MeshInstance3D).mesh
			if mesh is BoxMesh or mesh is CylinderMesh:
				legacy = true
	check(not legacy, "the old 3D cross bars and translucent disc are gone")
	var shadow: MeshInstance3D = normal.get_ground_shadow()
	var shadow_material := shadow.material_override as StandardMaterial3D if shadow != null else null
	check(shadow != null and shadow.name == "GroundShadow" and shadow.get_parent() == normal and shadow_material != null
		and shadow_material.render_priority == PixelShadows.DRAW_PRIORITY
		and shadow_material.texture_filter == BaseMaterial3D.TEXTURE_FILTER_NEAREST, "the common pixel shadow, outside the blinking part")
	check(normal.find_children("*", "Light3D", true, false).is_empty(), "no light per cure")
	var shapes: Array = normal.find_children("*", "CollisionShape3D", true, false)
	var sphere: SphereShape3D = (shapes[0] as CollisionShape3D).shape as SphereShape3D if shapes.size() == 1 else null
	check(sphere != null and is_equal_approx(sphere.radius, 0.75) and is_equal_approx((shapes[0] as CollisionShape3D).position.y, 0.6)
		and int(normal.collision_mask) == 2 and int(normal.collision_layer) == 0, "the trigger is unchanged (0.75 m sphere at 0.6 m)")
	check(is_equal_approx(float(normal.lifetime), float(arena.run_state.rules.cure_pickup_lifetime))
		and is_equal_approx(float(rescue.lifetime), float(arena.run_state.rules.rescue_cure_lifetime))
		and StringName(normal.source) == &"normal" and StringName(rescue.source) == &"rescue", "lifetimes and sources are unchanged")
	# Expiry blink: visible until the last BLINK_SECONDS, then blinking.
	normal.advance(float(normal.lifetime) - 5.0)
	check(normal.is_art_visible(), "visible before the blink window")
	normal.advance(1.5)
	var seen_on := false
	var seen_off := false
	for step in range(20):
		normal.advance(0.05)
		if normal.is_art_visible():
			seen_on = true
		else:
			seen_off = true
	check(seen_on and seen_off and not bool(normal.consumed), "it blinks in the last seconds and is still collectable")
	var expired: int = int((arena.cures.economy.expired as Dictionary)[&"normal"])
	normal.advance(4.0)
	arena.cures.advance(0.0)
	check(bool(normal.consumed) and int((arena.cures.economy.expired as Dictionary)[&"normal"]) == expired + 1,
		"it expires through the controller exactly once")
	normal_b.set_area_presence(false)
	check(not normal_b.is_art_visible() and not normal_b.is_touching(arena.player), "a cure of another area is hidden and untouchable")
	await to_title()


func _test_cure_collection_and_overflow() -> void:
	var arena: Node = await new_arena()
	paused = true
	var feet: Vector3 = arena.player.global_position
	var cure: Node3D = arena.cures.spawn_cure(feet, false)
	check(cure != null and arena.run_state.cures == 0, "a cure lies under the player")
	paused = false
	await physics_frames(6)
	paused = true
	check(cure == null or not is_instance_valid(cure) or bool(cure.consumed), "the real physics step collected it")
	check(arena.run_state.cures == 1, "it was stored exactly once")
	# A reward chest's Cure with a full pouch stays as an ordinary ground ampoule.
	var glands: int = arena.resonance.ground_count()
	var before: int = arena.cures.live_pickups().size()
	var result: StringName = arena.cures.grant_reward_cure(feet + Vector3(2.0, 0.0, 2.0), CureEconomyModel.SOURCE_BOSS)
	var live: Array = arena.cures.live_pickups()
	var overflow: Node3D = live[live.size() - 1] if live.size() > before else null
	check(result == RunState.PICKUP_FULL and overflow != null and StringName(overflow.source) == CureEconomyModel.SOURCE_BOSS
		and overflow.get_art_variant() == CureArt.Variant.NORMAL and overflow.get_sprite().mesh == CureArt.quad_mesh(CureArt.Variant.NORMAL),
		"a full pouch leaves the chest's Cure as a boss-source ground ampoule")
	check(arena.resonance.ground_count() == glands, "reward Cures never create a gland")
	await to_title()


# ------------------------------------------------------------------- kills --

func _test_kills_and_independent_rng() -> void:
	var arena: Node = await new_arena()
	paused = true
	var res: Node = arena.resonance
	var model: ResonanceGlandModel = res.model
	var cures: Node = arena.cures
	# A reference copy of the Cure stream, advanced once per counted Cure roll.
	var loot_ref := RandomNumberGenerator.new()
	loot_ref.seed = SEED
	loot_ref.state = cures.loot_rng.state
	var start: Vector3 = arena.player.global_position
	# 24 genuine shipped-walker kills: each is one gland opportunity on the
	# gland stream; the Cure stream advances exactly once per Cure roll.
	var cure_rolls_seen := 0
	for index in range(24):
		var walker := spawn(arena, start + Vector3(-21.0 + float(index % 8) * 3.0, 0.0, 14.0 + floorf(float(index) / 8.0) * 3.0))
		var rolls_before: int = cures.economy.normal_rolls
		kill(walker)
		var rolled: int = cures.economy.normal_rolls - rolls_before
		for roll in range(rolled):
			loot_ref.randf()
		cure_rolls_seen += rolled
	check(cures.loot_rng.state == loot_ref.state, "the Cure RNG advanced exactly once per Cure roll: no gland draw on it (%d rolls)" % cure_rolls_seen)
	check(model.opportunities == 24 and model.rolls >= 1, "every genuine ordinary kill was one gland opportunity (%d rolls)" % model.rolls)
	# A TEST-ONLY walker copy with a certain chance: one kill rolls both.
	var rich := walker_def(1.0)
	if model.ground_count() > 0:
		# A rare earlier gland from the shipped chance: let it rot first.
		model.advance(ResonanceGlandModel.GROUND_LIFETIME)
	cures.economy.cooldown_remaining = 0.0
	model.cooldown_remaining = 0.0
	for pickup: Node in cures.live_pickups():
		pickup.call(&"consume")
	var successes: int = cures.economy.normal_successes
	var drops := model.drops
	var cure_state: int = cures.loot_rng.state
	kill(spawn(arena, start + Vector3(10.0, 0.0, -10.0), rich))
	loot_ref.seed = SEED
	loot_ref.state = cure_state
	loot_ref.randf()
	check(cures.economy.normal_successes == successes + 1 and model.drops == drops + 1,
		"one genuine kill rolled both drops independently (a Cure and a gland)")
	check(cures.loot_rng.state == loot_ref.state, "the Cure stream advanced by exactly its own roll")
	# Full pouch: the Cure is suppressed, the gland still drops.
	arena.run_state.cures = arena.run_state.get_capacity()
	cures.economy.cooldown_remaining = 0.0
	model.cooldown_remaining = 0.0
	var pouch_full: int = cures.economy.suppressed_pouch_full
	cure_state = cures.loot_rng.state
	drops = model.drops
	kill(spawn(arena, start + Vector3(-10.0, 0.0, -10.0), rich))
	check(cures.economy.suppressed_pouch_full == pouch_full + 1 and cures.loot_rng.state == cure_state
		and model.drops == drops + 1 and model.ground_count() == 2, "a full pouch blocks the Cure but never the gland")
	# Gland cap: the gland is suppressed, the Cure still drops.
	arena.run_state.cures = 0
	cures.economy.cooldown_remaining = 0.0
	model.cooldown_remaining = 0.0
	for pickup: Node in cures.live_pickups():
		pickup.call(&"consume")
	successes = cures.economy.normal_successes
	var capped := model.suppressed_cap
	var gland_state := model.rng.state
	kill(spawn(arena, start + Vector3(12.0, 0.0, 10.0), rich))
	check(cures.economy.normal_successes == successes + 1 and model.suppressed_cap == capped + 1 and model.rng.state == gland_state,
		"the gland cap never suppresses a Cure (and draws nothing itself)")
	# Rescue carrier: its guaranteed Cure appears even at the gland cap; no gland roll.
	var opportunities := model.opportunities
	var ineligible: int = res.ineligible_kills
	var make_carrier := func(enemy: Node) -> void:
		enemy.call(&"configure_cure_carrier", 1.0)
	var carrier := spawn(arena, start + Vector3(-12.0, 0.0, 10.0), rich, {"setup": make_carrier})
	check(carrier != null and bool(carrier.get("is_cure_carrier")), "a marked rescue carrier (test copy) lives")
	kill(carrier)
	check(bool(cures.has_rescue_pickup()) and model.opportunities == opportunities and res.ineligible_kills == ineligible + 1,
		"a rescue carrier drops its guaranteed Cure and never rolls a gland")
	# Zero chance (test-only copy), replayed callbacks, removal paths.
	var zero := spawn(arena, start + Vector3(16.0, 0.0, -4.0), walker_def(0.0))
	kill(zero)
	check(model.opportunities == opportunities, "a zero-chance kill is no gland opportunity")
	arena.on_enemy_defeated(zero)
	arena.on_enemy_defeated.call_deferred(zero)
	await frames(1)
	paused = true
	check(model.opportunities == opportunities, "replayed and deferred defeat callbacks roll nothing")
	var distant := spawn(arena, start + Vector3(5.0, 0.0, 0.0))
	arena.player.global_position = start + Vector3(150.0, 0.0, 0.0)
	distant.call("_physics_process", 0.016)
	arena.player.global_position = start
	var removed := spawn(arena, start + Vector3(6.0, 0.0, 2.0))
	removed.get_parent().remove_child(removed)
	removed.queue_free()
	for index in range(3):
		spawn(arena, start + Vector3(-6.0 - float(index) * 2.0, 0.0, 4.0))
	arena.combat.clear_transient_actors(null)
	await frames(1)
	paused = true
	check(model.opportunities == opportunities and not is_instance_valid(distant),
		"distance cleanup, plain removal and travel clean-up roll nothing")
	check(res.on_enemy_killed(start, 1.0, false, true) == ResonanceGlandModel.DROP_REFUSED and model.opportunities == opportunities,
		"a boss kill never rolls a gland")
	check(res.on_enemy_killed(start, 0.0, false, false) == ResonanceGlandModel.DROP_NO_CHANCE and model.opportunities == opportunities,
		"the controller's zero-chance path counts nothing")
	await to_title()


# -------------------------------------------------------------------- buff --

func _test_pickup_radius_and_hud() -> void:
	var arena: Node = await new_arena()
	paused = true
	var res: Node = arena.resonance
	var model: ResonanceGlandModel = res.model
	var shards: MutationShardModel = arena.shards.model
	var feet: Vector3 = arena.player.global_position
	var ring := [Vector3(6.5, 0.0, 0.0), Vector3(-6.5, 0.0, 0.0), Vector3(0.0, 0.0, 6.5), Vector3(0.0, 0.0, -6.5),
		Vector3(4.6, 0.0, 4.6)]
	for offset: Vector3 in ring:
		arena.shards.drop(feet + offset, 3)
	var far := [Vector3(0.0, 0.0, 7.8), Vector3(-5.6, 0.0, -5.6)]
	for offset: Vector3 in far:
		arena.shards.drop(feet + offset, 5)
	steps(arena, 0.5)
	check(shards.live_count() == 7 and attract_count(shards) == 0 and arena.run_state.total_xp == 0,
		"at 1.75 m nothing 6.5 m away is pulled in")
	var xp0: int = arena.run_state.total_xp
	check(force_gland(arena, feet + Vector3(0.5, 0.0, 0.0)) == ResonanceGlandModel.DROP_SUCCESS and not res.is_active(),
		"a gland lies next to the player")
	var sounds: int = res.sound_requests
	arena.advance_frame(STEP)
	check(res.is_active() and res.collection_radius() == ResonanceGlandModel.BUFF_RADIUS and res.ground_count() == 0
		and model.pickups == 1 and int(res.sound_requests) == sounds + 1, "walking over it starts Resonance: 7 m, one sound")
	check(attract_count(shards) == 5 and arena.shards.model.last_query_reach == 4,
		"the SAME frame's shard step used 7 m: all five ring shards fly (outer buckets reached)")
	var far_ground := true
	for offset: Vector3 in far:
		if state_at(shards, feet + offset) != MutationShardModel.State.GROUND:
			far_ground = false
	check(far_ground, "shards beyond 7 m stay on the ground")
	check(bool(arena.player.status_resonance), "the player shows the subtle resonance tint")
	check(arena.hud.get_resonance_text() == "Resonance Gland: 30s" and bool(arena.hud.resonance_progress.visible),
		"the HUD line shows the whole seconds left, with its bar")
	await collect_playing(arena)
	paused = true
	check(arena.run_state.total_xp == xp0 + 15 and shards.live_count() == 2 and shards.is_conserved(),
		"exactly the five ring shards were paid (15 XP); the gland itself grants nothing")
	# No per-frame text rebuild while the displayed second is unchanged.
	steps(arena, 1.5)
	var writes: int = arena.hud.resonance_text_writes
	var label_text: String = arena.hud.get_resonance_text()
	for index in range(8):
		arena.advance_frame(STEP)
	check(int(arena.hud.resonance_text_writes) - writes <= 1,
		"eight frames rewrite the text at most once (%s -> %s)" % [label_text, arena.hud.get_resonance_text()])
	# The frame's HUD pass runs before the gland step; one explicit refresh
	# shows the current value (rounded up to whole seconds).
	arena.refresh_hud()
	var expected_seconds := ceili(res.remaining_seconds())
	check(arena.hud.get_resonance_text() == "Resonance Gland: %ds" % expected_seconds,
		"the line shows the remaining whole seconds (%s)" % arena.hud.get_resonance_text())
	check(not String(arena.hud.get_resonance_text()).contains("["), "no bracketed prompt text")
	# Localized line, also re-rendered while paused.
	arena.toggle_pause()
	paused = true
	gl.set_locale_now("de")
	check(String(arena.hud.get_resonance_text()).begins_with("Resonanzdrüse: ") and String(arena.hud.get_resonance_text()).ends_with("s"),
		"German: %s" % arena.hud.get_resonance_text())
	gl.set_locale_now("pl")
	check(String(arena.hud.get_resonance_text()).begins_with("Gruczoł rezonansu: "), "Polish: %s" % arena.hud.get_resonance_text())
	gl.set_locale_now("en")
	check(String(arena.hud.get_resonance_text()).begins_with("Resonance Gland: "), "back to English")
	arena.toggle_pause()
	paused = true
	# Refresh to 30 s, never more.
	steps(arena, 8.0)
	check(res.remaining_seconds() < 21.0, "time passed (%.2f s left)" % res.remaining_seconds())
	force_gland(arena, arena.player.global_position + Vector3(0.0, 0.0, 0.4))
	arena.advance_frame(STEP)
	check(res.remaining_seconds() == ResonanceGlandModel.BUFF_SECONDS and model.refreshes == 1
		and res.collection_radius() == ResonanceGlandModel.BUFF_RADIUS, "a second gland refreshes to exactly 30 s at 7 m")
	# Whole-step reentrancy: a listener calling advance() inside is refused.
	var reentry := func() -> void:
		arena.resonance.advance(1.0)
	var refused: int = res.reentry_refused
	force_gland(arena, arena.player.global_position + Vector3(0.3, 0.0, 0.0))
	# Connected AFTER the drop (the drop's own notification is not a step).
	res.changed.connect(reentry)
	arena.advance_frame(STEP)
	res.changed.disconnect(reentry)
	check(int(res.reentry_refused) > refused and res.remaining_seconds() == ResonanceGlandModel.BUFF_SECONDS,
		"a reentrant advance() from a changed listener is refused (no extra tick)")
	# Expiry keeps a flight that already started.
	for index in range(800):
		if res.remaining_seconds() <= 1.0:
			break
		arena.advance_frame(STEP)
	var here: Vector3 = arena.player.global_position
	# The shard MOVES during this frame, so it is looked up by its stable
	# record id (the id drop() returned), never by its old ground position.
	var expiry_shard_id: int = arena.shards.drop(here + Vector3(6.0, 0.0, 0.0), 5)
	arena.advance_frame(STEP)
	check(expiry_shard_id > 0 and int(shards.get_record(expiry_shard_id).get("state", -1)) == MutationShardModel.State.ATTRACT,
		"a 6 m shard starts flying in the last second")
	var xp_before: int = arena.run_state.total_xp
	arena.advance_frame(1.0)
	check(not res.is_active() and res.collection_radius() == MutationShardModel.PICKUP_RADIUS and model.buff_expirations == 1,
		"the buff expired and the radius is 1.75 m again")
	await collect_playing(arena)
	paused = true
	check(arena.run_state.total_xp == xp_before + 5 and shards.is_conserved(), "the flight finished and paid its exact XP")
	check(not bool(arena.player.status_resonance) and arena.hud.get_resonance_text() == "" and not bool(arena.hud.resonance_progress.visible),
		"tint and HUD line are gone")
	var left := here + Vector3(-6.0, 0.0, 0.0)
	arena.shards.drop(left, 2)
	steps(arena, 0.5)
	check(state_at(shards, left) == MutationShardModel.State.GROUND, "after expiry a 6 m shard stays on the ground")
	await to_title()


func _test_level_up_and_freeze() -> void:
	var arena: Node = await new_arena()
	paused = true
	var res: Node = arena.resonance
	var model: ResonanceGlandModel = res.model
	var feet: Vector3 = arena.player.global_position
	var needed: int = arena.run_state.xp_to_next_level() - arena.run_state.xp
	arena.shards.drop(feet + Vector3(6.4, 0.0, 0.0), needed + 1)
	force_gland(arena, feet + Vector3(0.2, 0.0, 0.0))
	arena.advance_frame(STEP)
	check(res.is_active() and arena.shards.model.moving_count() == 1, "the gland frame starts the 6.4 m flight")
	var level0: int = arena.run_state.level
	var remaining_at_level := -1.0
	for index in range(20):
		# `res` is a Node (the controller class is never named here): explicit type.
		var before: float = res.remaining_seconds()
		arena.advance_frame(STEP)
		if int(arena.flow_state) == FLOW_UPGRADE:
			remaining_at_level = res.remaining_seconds()
			check(is_equal_approx(remaining_at_level, before - STEP), "the buff ticked once in the collecting frame")
			break
	check(int(arena.flow_state) == FLOW_UPGRADE and arena.run_state.level == level0 + 1,
		"the collected shard levelled up and opened the real choice in the same frame")
	force_gland(arena, feet + Vector3(9.0, 0.0, 0.0))
	await frames(1)
	paused = true
	var ages := float((model.records()[0] as Dictionary).age) if model.ground_count() > 0 else -1.0
	arena.advance_frame(1.0)
	res.advance(1.0)
	check(is_equal_approx(res.remaining_seconds(), remaining_at_level) and ages >= 0.0
		and is_equal_approx(float((model.records()[0] as Dictionary).age), ages), "the upgrade choice freezes the buff and ground ages")
	await resolve_modals(arena)
	paused = true
	check(int(arena.flow_state) == FLOW_PLAYING and is_equal_approx(res.remaining_seconds(), remaining_at_level),
		"after the choice the buff continues from the same value")
	arena.toggle_pause()
	paused = true
	arena.advance_frame(2.0)
	res.advance(2.0)
	check(int(arena.flow_state) == FLOW_PAUSED and is_equal_approx(res.remaining_seconds(), remaining_at_level),
		"pause freezes it")
	arena.toggle_pause()
	paused = true
	arena.advance_frame(0.5)
	check(is_equal_approx(res.remaining_seconds(), remaining_at_level - 0.5), "play resumes the countdown")
	await to_title()


func _test_result_and_restart() -> void:
	var arena: Node = await new_arena()
	paused = true
	var res: Node = arena.resonance
	var feet: Vector3 = arena.player.global_position
	force_gland(arena, feet + Vector3(0.2, 0.0, 0.0))
	arena.advance_frame(STEP)
	force_gland(arena, feet + Vector3(0.1, 0.0, 0.3))
	check(res.is_active() and res.ground_count() == 1, "active, with one more gland at the feet")
	var notified := [0]
	var counter := func() -> void:
		notified[0] += 1
	res.changed.connect(counter)
	arena.finish_run(false, &"hit")
	await frames(2)
	paused = true
	check(int(arena.flow_state) == FLOW_RESULT and res.remaining_seconds() == 0.0 and res.collection_radius() == MutationShardModel.PICKUP_RADIUS
		and not bool(arena.player.status_resonance), "the result closes Resonance and removes the tint")
	check(arena.hud.get_resonance_text() == "" and not bool(arena.hud.resonance_progress.visible), "the HUD line is hidden under the result")
	res.advance(1.0)
	check(res.ground_count() == 1 and int(notified[0]) == 0
		and res.on_enemy_killed(feet, 1.0, false, false) == ResonanceGlandModel.DROP_REFUSED,
		"after the result nothing is collected, notified or dropped")
	res.changed.disconnect(counter)
	var old_res: Node = res
	# Restart: a fresh arena starts with nothing.
	var fresh: Node = await new_arena()
	paused = true
	check(not is_instance_valid(old_res), "the old controller was freed with its scene")
	var model: ResonanceGlandModel = fresh.resonance.model
	check(model.drops == 0 and model.ground_count() == 0 and not model.is_active() and model.is_cooldown_ready()
		and fresh.resonance.collection_radius() == MutationShardModel.PICKUP_RADIUS and not bool(fresh.player.status_resonance),
		"Restart starts without a buff, glands or cooldown")
	await to_title()


func _test_area_presence() -> void:
	var arena: Node = await new_arena()
	arena.travel.debug_enabled = true
	paused = true
	var res: Node = arena.resonance
	var model: ResonanceGlandModel = res.model
	var feet: Vector3 = arena.player.global_position
	force_gland(arena, feet + Vector3(0.2, 0.0, 0.0))
	arena.advance_frame(STEP)
	var surface_gland := feet + Vector3(4.0, 0.0, 4.0)
	force_gland(arena, surface_gland)
	await frames(1)
	paused = true
	check(res.is_active() and res.ground_count() == 1 and int(res.visible_count()) == 1, "active, with one surface gland drawn")
	var remaining0: float = res.remaining_seconds()
	var elapsed0: float = arena.elapsed_time
	paused = false
	check(arena.travel.debug_travel_now(true), "travel to the Cistern")
	await frames(8)
	paused = true
	check(arena.get_area_id() == &"cistern", "arrived underground")
	check(is_equal_approx(remaining0 - res.remaining_seconds(), arena.elapsed_time - elapsed0),
		"the buff only counted the PLAYING time (the travel and its fades froze it)")
	check(model.area_count(&"surface") == 1 and int(res.visible_count()) == 0, "the surface gland is not drawn underground")
	var arrival: Vector3 = arena.player.global_position
	var age0 := float((model.records()[0] as Dictionary).age)
	arena.player.global_position = Vector3(surface_gland.x, arrival.y, surface_gland.z)
	for index in range(4):
		arena.advance_frame(STEP)
	check(model.area_count(&"surface") == 1 and model.pickups == 1, "standing on its spot underground takes nothing")
	check(float((model.records()[0] as Dictionary).age) > age0, "it keeps ageing on PLAYING frames elsewhere")
	arena.player.global_position = arrival
	# Resonance item pickups patch: Resonance is still active here, and an
	# active buff now PULLS a gland within 7 m (a 2.5 m gland would be pulled
	# in and collected instead of rotting). This case is about off-area
	# ageing, the cross-area cap and expiry, so the Cistern gland lies 9 m
	# away, outside the pull radius (the pulled case is covered by
	# tests/regression/resonance_item_pickups.gd).
	check(force_gland(arena, arrival + Vector3(9.0, 0.0, 0.0)) == ResonanceGlandModel.DROP_SUCCESS and model.area_count(&"cistern") == 1,
		"a Cistern gland drops underground (outside the 7 m pull)")
	await frames(1)
	paused = true
	check(int(res.visible_count()) == 1, "only the Cistern's own gland is drawn")
	check(force_gland(arena, arrival + Vector3(-2.5, 0.0, 0.0)) == ResonanceGlandModel.DROP_CAP, "the cap of two spans both areas")
	steps(arena, 20.5)
	check(model.ground_count() == 0 and model.ground_expired == 2, "both glands expired after their 20 active seconds")
	await to_title()


func _test_secured_finale() -> void:
	var arena: Node = await new_arena(0, MODE_SURVIVAL)
	paused = true
	var res: Node = arena.resonance
	var model: ResonanceGlandModel = res.model
	var shards: MutationShardModel = arena.shards.model
	var start: Vector3 = arena.player.global_position
	var xp0: int = arena.run_state.total_xp
	force_gland(arena, start + Vector3(0.2, 0.0, 0.0))
	arena.advance_frame(STEP)
	check(res.is_active(), "Resonance is active before the finale")
	for index in range(4):
		kill(spawn(arena, start + Vector3(-24.0 + float(index) * 4.0, 0.0, 20.0)))
	var survivor := spawn(arena, start + Vector3(18.0, 0.0, -18.0))
	var boss := finale_boss(arena)
	check(boss != null, "the real finale boss emerges")
	if boss == null:
		await to_title()
		return
	var opportunities := model.opportunities
	var ineligible: int = res.ineligible_kills
	var ground := model.ground_count()
	kill(boss)
	check(int(arena.flow_state) == FLOW_SECURED and res.ineligible_kills == ineligible + 1 and model.opportunities == opportunities
		and model.ground_count() == ground, "the finale boss never drops a gland (its Cure goes to the chest)")
	var refused: int = res.secured_refused
	kill(spawn(arena, start + Vector3(-20.0, 0.0, -6.0)))
	check(res.secured_refused == refused + 1 and model.opportunities == opportunities,
		"a same-frame genuine kill after the secure drops no gland")
	var kills_after: int = arena.kill_count
	var frozen: float = res.remaining_seconds()
	check(frozen > 0.0, "the buff is still running when the victory is secured")
	await frames(1)
	paused = true
	var used := await settle_secured(arena)
	check(arena.shards.is_settled() and arena.run_state.total_xp == xp0 + shards.dropped_total and shards.is_conserved(),
		"the SECURED sweep pays every shard exactly (%d frames)" % used)
	for index in range(40):
		if int(arena.flow_state) != FLOW_SECURED:
			break
		arena.advance_secured(STEP)
	await frames(1)
	paused = true
	check(is_equal_approx(res.remaining_seconds(), frozen) and model.opportunities == opportunities,
		"SECURED is no combat time: the buff stays frozen and retirement rolls nothing")
	check(not is_instance_valid(survivor) and arena.kill_count == kills_after, "the survivor was retired without a kill")
	await to_title()


func _test_all_characters() -> void:
	# Every character (and both modes) gets the same buff, radius and tint.
	for character in [0, 1, 2]:
		for mode in [MODE_ENDLESS, MODE_SURVIVAL]:
			var arena: Node = await new_arena(character, mode)
			paused = true
			var feet: Vector3 = arena.player.global_position
			arena.shards.drop(feet + Vector3(0.0, 0.0, -6.6), 2)
			force_gland(arena, feet + Vector3(0.3, 0.0, 0.0))
			arena.advance_frame(STEP)
			check(arena.resonance.is_active() and arena.resonance.collection_radius() == ResonanceGlandModel.BUFF_RADIUS
				and bool(arena.player.status_resonance) and arena.shards.model.moving_count() == 1,
				"character %d, mode %d: Resonance works" % [character, mode])
	await to_title()
