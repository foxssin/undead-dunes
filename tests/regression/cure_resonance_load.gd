extends SceneTree

# ---------------------------------------------------------------------------
# CURE & RESONANCE LOAD: bounded load / record / node diagnostics of the
# expanded 7 m Mutation Shard collection radius. Correctness assertions are
# separate from the timing lines, which are INFORMATIONAL only (no frame-rate
# or wall-clock promise; headless timing says nothing about a rendered frame).
#
#   model query     a saturated area (160 records, the per-area cap) queried
#                   at 7 m from many player positions: the bucket query
#                   activates exactly the records a brute-force distance test
#                   finds (outer cells included) and never visits more than
#                   (2 * MAX_QUERY_REACH + 1)^2 cells
#   arena field     the real Endless arena at the shipped 240 live enemies
#                   with 160 shard records on the floor and Resonance active:
#                   the first wide frame activates exactly the records within
#                   7 m; then 100 frames with 20 genuine kills each, refilled
#                   to 240, the player walking: live enemies <= 240, records
#                   <= the cap, at most two glands, no visual node growth
#                   (shard and gland pools), the radius stays 7 m with the
#                   4-cell reach, every genuine kill is exactly one gland
#                   opportunity, the shard ledger is conserved and paid
#                   exactly through RunState
# Run (from the project root, after a fresh import):
#   <godot_console.exe> --headless --path . --audio-driver Dummy \
#       --script res://tests/regression/cure_resonance_load.gd
# Prints "CURE RESONANCE LOAD checks=N failures=M" (plus "info:" lines).
# ---------------------------------------------------------------------------

const ARENA_SCENE := "res://scenes/run/arena.tscn"
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const WALKER := "res://data/enemies/walker.tres"
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
const LIVE_CAP := 240
const STEP := 0.05
const HIGH_LEVEL := 9000
const RADIUS := 7.0

var checks := 0
var failures := 0


func check(value: bool, label: String) -> void:
	checks += 1
	if not value:
		failures += 1
		print("FAIL: ", label)


func frames(count: int = 3) -> void:
	for index in range(count):
		await process_frame


func _initialize() -> void:
	run.call_deferred()


func run() -> void:
	var gi: Node = root.get_node("GameInput")
	var gl: Node = root.get_node("GameLocale")
	var ga: Node = root.get_node("GameAudio")
	var gp: Node = root.get_node("GameProgress")
	var session: Node = root.get_node("RunSession")
	var stamps := _file_stamps()
	var saved_character: int = session.selected_character
	var saved_mode: int = session.selected_mode
	gi.begin_debug_lease()
	gl.begin_debug_lease()
	ga.debug_persistence_leases += 1
	gp.begin_debug_lease()
	_test_model_query()
	session.selected_character = 0
	session.selected_mode = 0
	await _test_arena_field()
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(6)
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
	await create_timer(0.3, true, false, true).timeout
	print("CURE RESONANCE LOAD checks=%d failures=%d" % [checks, failures])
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


func _grid_points(center: Vector3, count: int, spacing: float) -> Array[Vector3]:
	# `count` points on a square grid around `center` (spacing > MERGE_RADIUS,
	# so nothing merges), nearest rings first.
	var points: Array[Vector3] = []
	var side := 15
	var half := 7
	var candidates: Array[Vector3] = []
	for x in range(side):
		for z in range(side):
			var offset := Vector3(float(x - half) * spacing, 0.0, float(z - half) * spacing)
			if offset.length_squared() > 0.01:
				candidates.append(center + offset)
	candidates.sort_custom(func(a: Vector3, b: Vector3) -> bool:
		return a.distance_squared_to(center) < b.distance_squared_to(center))
	for index in range(mini(count, candidates.size())):
		points.append(candidates[index])
	return points


func _within(model: MutationShardModel, area: StringName, feet: Vector3, radius: float) -> int:
	var count := 0
	for id: int in model.area_ids(area):
		var record := model.get_record(id)
		if record.is_empty() or int(record.state) != MutationShardModel.State.GROUND:
			continue
		var point: Vector3 = record.pos
		if Vector2(point.x - feet.x, point.z - feet.z).length_squared() <= radius * radius:
			count += 1
	return count


# -------------------------------------------------------------- model query --

func _test_model_query() -> void:
	var cap := MutationShardModel.MAX_RECORDS_PER_AREA
	var exact := true
	var worst_usec := 0
	var total_usec := 0
	var trials := 0
	for sample in range(24):
		var model := MutationShardModel.new()
		var center := Vector3(-31.0 + float(sample) * 2.7, 0.0, 17.0 - float(sample) * 1.9)
		for point: Vector3 in _grid_points(center, cap, 1.3):
			model.drop(&"surface", point, 1)
		# A player somewhere in the field, including negative coordinates and
		# cell boundaries.
		var feet := center + Vector3(sin(float(sample)) * 3.3, 0.0, cos(float(sample) * 1.7) * 3.1)
		if sample % 4 == 0:
			feet = Vector3(floorf(feet.x / MutationShardModel.CELL_SIZE) * MutationShardModel.CELL_SIZE, 0.0,
				floorf(feet.z / MutationShardModel.CELL_SIZE) * MutationShardModel.CELL_SIZE)
		var expected := _within(model, &"surface", feet, RADIUS)
		var started := Time.get_ticks_usec()
		model.advance(0.0, feet, &"surface", RADIUS)
		var spent := Time.get_ticks_usec() - started
		total_usec += spent
		worst_usec = maxi(worst_usec, spent)
		trials += 1
		if model.moving_count() != expected or _within(model, &"surface", feet, RADIUS) != 0 or model.live_count() != cap:
			exact = false
	check(exact, "at the record cap the 7 m bucket query activates exactly the brute-force set (24 positions)")
	check(MutationShardModel.query_reach(RADIUS) == MutationShardModel.MAX_QUERY_REACH
		and (2 * MutationShardModel.MAX_QUERY_REACH + 1) * (2 * MutationShardModel.MAX_QUERY_REACH + 1) == 81,
		"one wide query visits at most 81 cells")
	print("info: 7 m query over %d records: avg %.1f us, worst %d us (informational)"
		% [cap, float(total_usec) / float(maxi(1, trials)), worst_usec])


# -------------------------------------------------------------- arena field --

func _test_arena_field() -> void:
	paused = false
	var arena: Node = (load(ARENA_SCENE) as PackedScene).instantiate()
	for property in ["upgrade_seed", "loot_seed", "spawn_seed", "boss_seed", "oasis_seed", "area_seed"]:
		arena.set(property, 5151)
	change_scene_to_node(arena)
	await frames(4)
	arena.director.spawning_enabled = false
	arena.player.set_physics_process(false)
	arena.run_state.immunity_remaining = 1.0e9
	arena.run_state.level = HIGH_LEVEL
	paused = true
	var walker: EnemyDefinition = load(WALKER)
	var rng := RandomNumberGenerator.new()
	rng.seed = 6161
	var shards: MutationShardModel = arena.shards.model
	var glands: ResonanceGlandModel = arena.resonance.model
	var cap := MutationShardModel.MAX_RECORDS_PER_AREA
	var feet: Vector3 = arena.player.global_position
	for point: Vector3 in _grid_points(feet, cap, 1.4):
		arena.shards.drop(point, 1)
	check(shards.area_count(&"surface") == cap, "160 shard records lie on the floor (the per-area cap)")
	_fill(arena, walker, rng)
	check(int(arena.director.live_enemy_count()) == LIVE_CAP, "the field holds the shipped 240 live enemies")
	var shard_nodes: int = arena.shards.get_visual_root().get_child_count()
	var gland_nodes: int = arena.resonance.get_visual_root().get_child_count()
	var shard_children: int = arena.shards.get_child_count()
	var gland_children: int = arena.resonance.get_child_count()
	# Resonance through the real pickup, then the first wide frame.
	glands.cooldown_remaining = 0.0
	arena.resonance.on_enemy_killed(feet + Vector3(0.3, 0.0, 0.0), 1.0, false, false)
	var expected := _within(shards, &"surface", feet, RADIUS)
	arena.advance_frame(STEP)
	check(arena.resonance.is_active() and shards.moving_count() == expected and expected > 40,
		"the pickup frame activated exactly the %d records within 7 m among 240 enemies" % expected)
	var live_ok := true
	var records_ok := true
	var glands_ok := true
	var nodes_ok := true
	var radius_ok := true
	var kills := 0
	var opportunities0 := glands.opportunities
	var total_usec := 0
	var worst_usec := 0
	var frame_count := 100
	for frame in range(frame_count):
		var center: Vector3 = arena.player.global_position
		var live: Array[Node] = []
		for enemy in arena.enemies.get_children():
			if not bool(enemy.is_dead):
				live.append(enemy)
		for index in range(20):
			if live.is_empty():
				break
			var victim: Node = live.pop_at(rng.randi_range(0, live.size() - 1))
			victim.take_hit(float(victim.health) + 1.0)
			kills += 1
		for corpse in arena.enemies.get_children():
			if bool(corpse.is_dead):
				arena.enemies.remove_child(corpse)
				corpse.queue_free()
		_fill(arena, walker, rng)
		if int(arena.director.live_enemy_count()) > LIVE_CAP:
			live_ok = false
		arena.player.global_position = center + Vector3(cos(float(frame) * 0.09), 0.0, sin(float(frame) * 0.09)) * 0.5
		var started := Time.get_ticks_usec()
		arena.advance_frame(STEP)
		var spent := Time.get_ticks_usec() - started
		total_usec += spent
		worst_usec = maxi(worst_usec, spent)
		if int(arena.flow_state) != 0:
			break
		if shards.area_count(&"surface") > cap or shards.live_count() > cap * 2:
			records_ok = false
		if glands.ground_count() > ResonanceGlandModel.MAX_GROUND:
			glands_ok = false
		if arena.shards.get_visual_root().get_child_count() != shard_nodes or arena.resonance.get_visual_root().get_child_count() != gland_nodes \
				or arena.shards.get_child_count() != shard_children or arena.resonance.get_child_count() != gland_children:
			nodes_ok = false
		if not is_equal_approx(arena.resonance.collection_radius(), RADIUS) or shards.last_query_reach != MutationShardModel.MAX_QUERY_REACH:
			radius_ok = false
	await frames(1)
	paused = true
	check(int(arena.flow_state) == 0 and kills >= frame_count * 20 - 20, "the field ran its genuine kills (%d)" % kills)
	check(live_ok, "live enemies never exceed the shipped cap of 240")
	check(records_ok and shards.max_records_seen <= cap * 2, "shard records stay bounded (max %d)" % shards.max_records_seen)
	check(glands_ok, "never more than two ground glands")
	check(nodes_ok, "no node was created per shard or per gland (pooled visuals)")
	check(radius_ok, "every frame used the 7 m radius with the bounded 4-cell reach")
	check(glands.opportunities - opportunities0 == kills, "every genuine kill was exactly one gland opportunity")
	check(shards.is_conserved() and arena.run_state.total_xp == shards.granted_total and shards.collected_total > 0,
		"the shard ledger is conserved and paid exactly through RunState")
	print("info: field %d frames at %d live, 160 records, radius 7 m: avg %.2f ms, worst %.2f ms per advance_frame (informational, headless)"
		% [frame_count, LIVE_CAP, float(total_usec) / float(frame_count) / 1000.0, float(worst_usec) / 1000.0])
	print("info: shards collected %d of %d XP, max records %d; glands opportunities %d, rolls %d, drops %d"
		% [shards.collected_total, shards.dropped_total, shards.max_records_seen, glands.opportunities, glands.rolls, glands.drops])


func _fill(arena: Node, walker: EnemyDefinition, rng: RandomNumberGenerator) -> void:
	var center: Vector3 = arena.player.global_position
	var attempts := 0
	while int(arena.director.live_enemy_count()) < LIVE_CAP and attempts < 600:
		attempts += 1
		var angle := rng.randf() * TAU
		var distance := rng.randf_range(1.0, 26.0)
		var point := center + Vector3(cos(angle) * distance, 0.0, sin(angle) * distance)
		var enemy: Node3D = arena.director.spawn_definition(walker, {}, point)
		if enemy != null:
			enemy.set_physics_process(false)
