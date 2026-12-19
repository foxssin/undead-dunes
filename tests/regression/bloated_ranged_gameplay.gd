extends SceneTree

# ---------------------------------------------------------------------------
# BLOATED RANGED GAMEPLAY (enemy AI core): the distance-holding Bloated in REAL
# composed arenas (shipped arena scene, real director spawns, real
# CombatController / HostileProjectiles, real physics, terrain steering, crowd
# rest and the real player capsule). Headless; import the project in the
# editor first.
#
# Unlike the Bloated spit / projectile foundation suites, the Bloateds here MOVE at their shipped speed
# (1 m/s) unless a section pins them. screen_check_override = 1 except where
# a section tests the off-screen rule. The player's weapon is disarmed and
# the player is immune (no knockback / infection interferes unless a section
# applies one on purpose). Every distance is FLAT (x / z).
#
#   approach   9 m -> APPROACH (the inherited chase, never faster than
#              pursuit_speed) -> stops at the band's outer edge (~5.8 m) and
#              HOLDS; an off-screen body closes in to ~4.2 m and never spits
#   hold       a primed body in the band warns and fires from where it stands;
#              the warning stops voluntary motion and steering only (a real
#              knockback still moves it); the target stays fixed; afterwards
#              the belly turns back to the player
#   retreat    2.2 m -> RETREAT away at <= pursuit_speed -> HOLD at ~4.2 m;
#              no zigzag afterwards; a real knockback and an Ultimate pull
#              still move a holding body
#   walls      retreat into a finite wall, a cactus-like cylinder, a sealed
#              U-pocket and a finite rear wall only 1.35 m from the
#              player: never through the wall (no tunnel), never faster,
#              escapes around finite obstacles even next to the player, only
#              a sealed pocket falls back to a bounded HOLD; probe counts stay
#              bounded
#   sight      a wall in the spit line: the blocked line is reported by the
#              spit's own retry-bounded check, the body repositions (CHASE)
#              instead of freezing in HOLD, and spits once the line is clear
#   crowd      a retreat blocked by a ring of bodies: no overlap, bounded
#              fallback, the crowd rest stays available
#   pocket     240 real enemies (8 Bloateds) in a walled pocket: finite
#              positions, nobody tunnels out, bounded probes; prints the step
#              cost as information (no frame-rate promise)
#   lifecycle  pause freezes motion and every clock (no catch-up); travel and
#              RESULT end a warning at once; a closed service starts nothing
#              and a MOVING Bloated stops every voluntary action (knockback
#              still moves it); death is asserted synchronously, after which
#              only stable evidence (instance id, pool counters) is read, so
#              a corpse freed by its death squash is never dereferenced
#   reentry    (partial warning resurrection) a REAL arena Bloated, its physics disabled and
#              stepped by hand: a cancel_spit_warning fired synchronously from
#              the warning art's FIRST child_entered_tree, then (reused art)
#              from the charge's visibility_changed, leaves charge, hint and
#              marker EACH hidden (checked one by one, not only through the
#              legacy all-three helper), READY, no slot and no shot; after the
#              cooldown the next warning shows all three parts and fires ONCE
#
# Summary: "BLOATED RANGED GAMEPLAY checks=N failures=M sections=K/9"; exit 1
# on any failure. All four persistence leases; in-memory profile stores; real
# files compared by SHA-256.
# Run: <godot_console.exe> --headless --path . --audio-driver Dummy --max-fps 60 \
#          --script res://tests/regression/bloated_ranged_gameplay.gd
# ---------------------------------------------------------------------------

const RangeIntent := preload("res://scripts/enemies/ai/range_intent.gd")
const ARENA_SCENE := "res://scenes/run/arena.tscn"
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const BLOATED := "res://data/enemies/bloated.tres"
const WALKER := "res://data/enemies/walker.tres"
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
const REAPER := 1
const FLOW_RESULT := 3
const STATE_READY := 0
const STATE_WARNING := 1
const KIND_NONE := 0
const KIND_AUTHORED := 2
const BLOATED_RADIUS := 0.75
const SPEED_EPS := 0.002
# walls / lifecycle minimums include the near-player rear wall, synchronous
# death evidence and a moving body after RESULT; reentry guards against a
# partial warning resurrection.
const SECTION_MINIMUMS := {"approach": 10, "hold": 10, "retreat": 10, "walls": 22, "sight": 8, "crowd": 6, "pocket": 6,
	"lifecycle": 22, "reentry": 24}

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
	var saved_ultimates: Dictionary = (session.selected_ultimates as Dictionary).duplicate()
	gi.begin_debug_lease()
	gl.begin_debug_lease()
	ga.debug_persistence_leases += 1
	gp.begin_debug_lease()
	gl.set_locale_now("en")
	fresh_profile()
	begin_section("approach")
	await _test_approach()
	end_section()
	begin_section("hold")
	await _test_hold()
	end_section()
	begin_section("retreat")
	await _test_retreat()
	end_section()
	begin_section("walls")
	await _test_walls()
	end_section()
	begin_section("sight")
	await _test_sight()
	end_section()
	begin_section("crowd")
	await _test_crowd()
	end_section()
	begin_section("pocket")
	await _test_pocket()
	end_section()
	begin_section("lifecycle")
	await _test_lifecycle()
	end_section()
	begin_section("reentry")
	await _test_reentry()
	end_section()
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(6)
	session.selected_character = saved_character
	session.selected_mode = saved_mode
	session.selected_ultimates = saved_ultimates
	gp.end_debug_lease()
	gl.end_debug_lease()
	gi.end_debug_lease()
	ga.debug_persistence_leases = maxi(0, int(ga.debug_persistence_leases) - 1)
	ga.stop_all_sfx()
	ga.stop_music(0.0)
	section = "teardown"
	check(_file_stamps() == stamps, "the real input/locale/audio/progress files are byte-identical (SHA-256)")
	await create_timer(0.3, true, false, true).timeout
	print("BLOATED RANGED GAMEPLAY checks=%d failures=%d sections=%d/%d" % [checks, failures, sections_complete,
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


func physics(count: int) -> void:
	for index in range(maxi(count, 0)):
		await physics_frame


func steps(seconds: float) -> int:
	return int(ceilf(seconds * float(Engine.physics_ticks_per_second)))


func fresh_profile() -> void:
	paused = false
	gp.end_debug_lease()
	gp.begin_debug_lease({"store": MemoryProfileStore.new(ProfileOwner.local_owner())})


func new_arena(seed_value: int = 9191) -> Node:
	paused = false
	session.selected_character = REAPER
	session.selected_mode = 0
	session.set_ultimate(REAPER, &"")
	var arena: Node = (load(ARENA_SCENE) as PackedScene).instantiate()
	arena.set("travel_fade_seconds", 0.0)
	arena.set("spawn_seed", seed_value)
	arena.set("upgrade_seed", seed_value + 1)
	arena.set("area_seed", 83)
	for property in ["loot_seed", "boss_seed", "oasis_seed", "mutation_seed"]:
		arena.set(property, seed_value + 2)
	change_scene_to_node(arena)
	await frames(5)
	if arena.get("run_state") == null or arena.get("combat") == null:
		return null
	arena.director.spawning_enabled = false
	arena.run_state.immunity_remaining = 1.0e6
	arena.combat.clear_transient_actors(null)
	arena.player.set("combat_enabled", false)
	await physics(2)
	return arena


func reset_area(arena: Node) -> void:
	arena.combat.clear_transient_actors(null)
	arena.player.set("combat_enabled", false)


func flat(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()


func flat_speed(body: Node3D) -> float:
	var value: Vector3 = body.get("velocity")
	return Vector2(value.x, value.z).length()


func knocked(body: Node3D) -> bool:
	return (body.get("knockback_velocity") as Vector3).length() > 0.01


func clear_direction(arena: Node, distance: float, skip: Array[Vector3] = []) -> Vector3:
	# A flat direction whose corridor (centre and +-1.5 m, at 0.9 m and 2.4 m)
	# is free of scenery up to `distance` + 3 m from the player.
	var hero: Node3D = arena.player
	var space := hero.get_world_3d().direct_space_state
	for index in range(24):
		var angle := TAU * float(index) / 24.0
		var direction := Vector3(cos(angle), 0.0, sin(angle))
		var taken := false
		for other in skip:
			taken = taken or direction.dot(other) > 0.75
		if taken:
			continue
		var side := Vector3(-direction.z, 0.0, direction.x) * 1.5
		var clear := true
		for height: float in [0.9, 2.4]:
			for offset: Vector3 in [Vector3.ZERO, side, -side]:
				var start := hero.global_position + Vector3.UP * height + offset
				var query := PhysicsRayQueryParameters3D.create(start, start + direction * (distance + 3.0), 1)
				clear = clear and space.intersect_ray(query).is_empty()
		if clear:
			return direction
	return Vector3.RIGHT


func spawn_bloated(arena: Node, offset: Vector3, pinned: bool = false) -> Node3D:
	var hero: Node3D = arena.player
	var enemy: Node3D = arena.director.spawn_definition(load(BLOATED), {"health_multiplier": 1000.0, "xp_reward": 0,
		"elite": false}, hero.global_position + offset)
	if enemy != null:
		enemy.set("screen_check_override", 1)
		if pinned:
			enemy.set("movement_speed", 0.0)
	return enemy


func spawn_walker(arena: Node, at: Vector3) -> Node3D:
	var enemy: Node3D = arena.director.spawn_definition(load(WALKER), {"health_multiplier": 1000.0, "xp_reward": 0,
		"elite": false}, at)
	if enemy != null:
		enemy.set("movement_speed", 0.0)
	return enemy


func prime(bloated: Node3D) -> void:
	bloated.set("spit_age", 10.0)
	bloated.set("spit_visible_time", 5.0)
	bloated.set("spit_cooldown", 0.0)
	bloated.set("spit_retry", 0.0)


func intent_of(body: Node) -> int:
	return int((body.call("ai_snapshot") as Dictionary).get("intent", -1))


func range_of(body: Node) -> Dictionary:
	return (body.call("ai_snapshot") as Dictionary).get("range", {})


func add_box(arena: Node, center: Vector3, size: Vector3, facing: Vector3 = Vector3.ZERO) -> StaticBody3D:
	var body := StaticBody3D.new()
	body.name = "RangedTestWall"
	body.collision_layer = 1
	body.collision_mask = 0
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = size
	shape.shape = box
	body.add_child(shape)
	arena.add_child(body)
	body.global_position = center
	if facing.length_squared() > 0.0001:
		body.global_basis = Basis.looking_at(Vector3(facing.x, 0.0, facing.z).normalized(), Vector3.UP)
	return body


func add_cylinder(arena: Node, center: Vector3, radius: float) -> StaticBody3D:
	var body := StaticBody3D.new()
	body.name = "RangedTestCactus"
	body.collision_layer = 1
	body.collision_mask = 0
	var shape := CollisionShape3D.new()
	var cylinder := CylinderShape3D.new()
	cylinder.radius = radius
	cylinder.height = 2.2
	shape.shape = cylinder
	body.add_child(shape)
	arena.add_child(body)
	body.global_position = center + Vector3.UP * 1.1
	return body


func steering_casts(body: Node) -> int:
	var steering: Object = body.call("get_terrain_steering")
	return int((steering.call("snapshot") as Dictionary).get("casts", 0)) if steering != null else 0


# --------------------------------------------------------------- approach --

func _test_approach() -> void:
	var arena: Node = await new_arena()
	if not require(arena != null, "the approach arena composed"):
		return
	var hero: Node3D = arena.player
	var direction := clear_direction(arena, 9.0)
	var bloated := spawn_bloated(arena, direction * 9.0)
	if not require(bloated != null, "a Bloated spawned 9 m away"):
		return
	check(bool(bloated.call("uses_range_intent")), "the arena Bloated is in ranged mode (spit + bound pool)")
	await physics(3)
	check(intent_of(bloated) == RangeIntent.APPROACH, "9 m: APPROACH")
	var pursuit := float(bloated.call("pursuit_speed"))
	var fastest := 0.0
	var previous := flat(bloated.global_position, hero.global_position)
	var monotonic := true
	var held_frames := -1
	for index in range(steps(6.0)):
		await physics_frame
		if not knocked(bloated):
			fastest = maxf(fastest, flat_speed(bloated))
		var now := flat(bloated.global_position, hero.global_position)
		monotonic = monotonic and now <= previous + 0.005
		previous = now
		if intent_of(bloated) == RangeIntent.HOLD:
			held_frames = index
			break
	check(held_frames > 0, "the approach ends in HOLD (after %d steps)" % held_frames)
	check(fastest <= pursuit + SPEED_EPS and fastest > pursuit * 0.5, "never faster than pursuit_speed (%.3f <= %.3f)" % [fastest, pursuit])
	check(monotonic, "the approach only closes in")
	var stop := flat(bloated.global_position, hero.global_position)
	check(stop >= 5.6 and stop <= 5.85, "it stops at the band's outer edge (%.2f m)" % stop)
	var held_at := bloated.global_position
	var transitions := int(range_of(bloated).get("transitions", 0))
	await physics(steps(1.0))
	check(flat(bloated.global_position, held_at) < 0.03, "and holds its ground")
	check(int(range_of(bloated).get("transitions", 0)) == transitions, "no zigzag at the edge")
	# Off screen: close in to the inner edge, never spit.
	reset_area(arena)
	await physics(2)
	var hidden := spawn_bloated(arena, direction * 5.5)
	hidden.set("screen_check_override", 0)
	hidden.set("spit_age", 10.0)
	var reached := false
	for index in range(steps(4.0)):
		await physics_frame
		if intent_of(hidden) == RangeIntent.HOLD and flat(hidden.global_position, hero.global_position) < 4.3:
			reached = true
			break
	var hidden_stop := flat(hidden.global_position, hero.global_position)
	check(reached and hidden_stop >= 4.1, "off screen it closes in to the inner edge (%.2f m)" % hidden_stop)
	check(int(hidden.get("spit_warnings")) == 0 and float(hidden.get("spit_visible_time")) == 0.0, "off screen it never spits")


# ------------------------------------------------------------------- hold --

func _test_hold() -> void:
	var arena: Node = await new_arena()
	if not require(arena != null, "the hold arena composed"):
		return
	var hero: Node3D = arena.player
	var direction := clear_direction(arena, 6.0)
	var bloated := spawn_bloated(arena, direction * 5.0)
	if not require(bloated != null, "a Bloated in the band"):
		return
	await physics(3)
	var start := bloated.global_position
	check(intent_of(bloated) == RangeIntent.HOLD, "5 m: HOLD")
	prime(bloated)
	var warned := false
	for index in range(steps(0.6)):
		await physics_frame
		if int(bloated.get("spit_state")) == STATE_WARNING:
			warned = true
			break
	check(warned, "a primed holding Bloated warns")
	check(flat(bloated.global_position, start) < 0.03, "it warned from where it held")
	check(flat_speed(bloated) < 0.001 and int(bloated.call("_terrain_kind_now")) == KIND_NONE,
		"the warning: no voluntary motion, no steering")
	var target: Vector3 = bloated.get("spit_target")
	check(flat(target, hero.global_position) < 0.01, "the target is the player's ground point at the start")
	var before_knock := bloated.global_position
	bloated.call("apply_knockback", direction, 8.0)
	await physics(4)
	check(flat(bloated.global_position, before_knock) > 0.02, "a real knockback still moves the warning body")
	check((bloated.get("spit_target") as Vector3) == target, "the target stays fixed")
	var fired := false
	for index in range(steps(1.2)):
		await physics_frame
		if int(bloated.get("spit_shots")) >= 1:
			fired = true
			break
	check(fired and int(bloated.get("spit_state")) == STATE_READY, "the warning ends in ONE shot")
	check(float(bloated.get("spit_cooldown")) > 6.5, "the 7 s cooldown runs")
	# Facing returns to the REAL player after the warning: move the player.
	var side := Vector3(-direction.z, 0.0, direction.x)
	hero.global_position += side * 2.0
	await physics(steps(1.0))
	var toward := hero.global_position - bloated.global_position
	toward.y = 0.0
	toward = toward.normalized()
	var yaw := float((bloated.get("visual_root") as Node3D).rotation.y)
	check(absf(wrapf(yaw - atan2(-toward.x, -toward.z), -PI, PI)) < 0.15, "after the warning the belly turns to the player again")
	var facing := int(bloated.get("_heavy_motion").facing)
	check(absf(wrapf(facing * PI / 4.0 - atan2(toward.x, toward.z), -PI, PI)) < PI / 8.0 + 0.15,
		"the motion sheet follows the new direction after recovery")
	check(int(bloated.get("spit_warnings")) == 1, "no second warning during the cooldown")


# ---------------------------------------------------------------- retreat --

func _test_retreat() -> void:
	var arena: Node = await new_arena()
	if not require(arena != null, "the retreat arena composed"):
		return
	var hero: Node3D = arena.player
	var direction := clear_direction(arena, 6.0)
	var bloated := spawn_bloated(arena, direction * 2.2)
	if not require(bloated != null, "a Bloated 2.2 m away"):
		return
	await physics(3)
	check(intent_of(bloated) == RangeIntent.RETREAT, "2.2 m: RETREAT")
	check(int(bloated.call("_terrain_kind_now")) == KIND_AUTHORED, "the retreat is steered by its own direction")
	var pursuit := float(bloated.call("pursuit_speed"))
	var fastest := 0.0
	var outward := true
	var previous := flat(bloated.global_position, hero.global_position)
	var settled := false
	for index in range(steps(5.0)):
		await physics_frame
		if not knocked(bloated):
			fastest = maxf(fastest, flat_speed(bloated))
		var now := flat(bloated.global_position, hero.global_position)
		outward = outward and now >= previous - 0.005
		previous = now
		if intent_of(bloated) == RangeIntent.HOLD:
			settled = true
			break
	check(settled, "the retreat ends in HOLD")
	check(fastest <= pursuit + SPEED_EPS and fastest > pursuit * 0.5, "never faster than pursuit_speed (%.3f)" % fastest)
	check(outward, "it only moves away")
	var stop := flat(bloated.global_position, hero.global_position)
	check(stop >= 4.15 and stop <= 4.4, "it stops at the inner band edge (%.2f m)" % stop)
	var changes := int(bloated.get("intent_changes"))
	await physics(steps(2.0))
	check(int(bloated.get("intent_changes")) == changes, "no zigzag while holding")
	# A real knockback and an Ultimate pull still move a holding body.
	var before := bloated.global_position
	bloated.call("apply_knockback", -direction, 8.0)
	await physics(3)
	check(flat(bloated.global_position, before) > 0.02, "a knockback moves the holding Bloated")
	var after_knock := bloated.global_position
	var accepted := float(bloated.call("receive_ultimate_pull", -direction * 2.0))
	await physics(2)
	check(accepted > 0.0 and flat(bloated.global_position, after_knock) > 0.01, "an Ultimate pull moves it as before")
	# Pushed into the retreat zone: it walks back out (no stuck rest / detour).
	var pushed_frames := 0
	await physics(steps(0.3))
	while intent_of(bloated) == RangeIntent.RETREAT and pushed_frames < steps(5.0):
		pushed_frames += 1
		await physics_frame
	check(intent_of(bloated) == RangeIntent.HOLD and flat(bloated.global_position, hero.global_position) >= 4.1,
		"after the pushes it holds the band again (%.2f m)" % flat(bloated.global_position, hero.global_position))


# ------------------------------------------------------------------ walls --

func _overlaps_wall(point: Vector3, wall_center: Vector3, normal: Vector3, half_width: float, half_depth: float) -> bool:
	# Does a body of BLOATED_RADIUS at `point` overlap the wall box (more than
	# a small solver tolerance)? `normal` = the wall's thin axis.
	var offset := point - wall_center
	offset.y = 0.0
	var tangent := Vector3(-normal.z, 0.0, normal.x)
	var lateral := absf(offset.dot(tangent))
	var depth := absf(offset.dot(normal))
	var reach := BLOATED_RADIUS - 0.1
	return (lateral < half_width and depth < half_depth + reach) or (depth < half_depth and lateral < half_width + reach)


func _watch_wall(bloated: Node3D, wall_center: Vector3, normal: Vector3, half_width: float, seconds: float,
		half_depth: float = 0.15) -> Dictionary:
	# Follows a retreating body near a wall: overlap (tunnelling), speed and
	# finite positions over `seconds` of real physics.
	var result := {"overlap": false, "fastest": 0.0, "finite": true}
	for index in range(steps(seconds)):
		await physics_frame
		result["overlap"] = bool(result["overlap"]) or _overlaps_wall(bloated.global_position, wall_center, normal, half_width,
			half_depth)
		if not knocked(bloated):
			result["fastest"] = maxf(float(result["fastest"]), flat_speed(bloated))
		result["finite"] = bool(result["finite"]) and bloated.global_position.is_finite()
	return result


func _test_walls() -> void:
	var arena: Node = await new_arena(9292)
	if not require(arena != null, "the walls arena composed"):
		return
	var hero: Node3D = arena.player
	var direction := clear_direction(arena, 7.0)
	var side := Vector3(-direction.z, 0.0, direction.x)
	# 1. A finite wall 1 m behind the Bloated (its face towards the player).
	var wall_center := hero.global_position + direction * (2.5 + BLOATED_RADIUS + 0.4)
	var wall := add_box(arena, wall_center + Vector3.UP * 1.5, Vector3(3.0, 3.0, 0.3), direction)
	var bloated := spawn_bloated(arena, direction * 2.5)
	if not require(bloated != null, "a Bloated in front of a finite wall"):
		return
	await physics(2)
	var pursuit := float(bloated.call("pursuit_speed"))
	var watched: Dictionary = await _watch_wall(bloated, wall_center, direction, 1.5, 10.0)
	check(not bool(watched["overlap"]), "never into or through the finite wall")
	check(float(watched["fastest"]) <= pursuit + SPEED_EPS, "never faster along the wall (%.3f)" % float(watched["fastest"]))
	check(bool(watched["finite"]), "finite positions throughout")
	var finite_end := flat(bloated.global_position, hero.global_position)
	check(finite_end >= 4.0 or int(range_of(bloated).get("cornered_episodes", 0)) >= 1,
		"it gets around the finite wall (%.2f m) or falls back to a bounded HOLD" % finite_end)
	check(steering_casts(bloated) <= 40, "bounded steering probes (%d)" % steering_casts(bloated))
	wall.queue_free()
	reset_area(arena)
	await physics(2)
	# 2. A cactus-like cylinder right behind it.
	# 1.6 m behind the body centre: 0.35 m of free room before the contact.
	var cactus_center := hero.global_position + direction * 4.0
	var cactus := add_cylinder(arena, cactus_center, 0.5)
	var around := spawn_bloated(arena, direction * 2.4)
	await physics(2)
	var min_gap := INF
	var cactus_fastest := 0.0
	for index in range(steps(8.0)):
		await physics_frame
		min_gap = minf(min_gap, flat(around.global_position, cactus_center))
		if not knocked(around):
			cactus_fastest = maxf(cactus_fastest, flat_speed(around))
	check(min_gap >= 0.5 + BLOATED_RADIUS - 0.08, "never inside the cactus (closest %.2f m)" % min_gap)
	check(cactus_fastest <= pursuit + SPEED_EPS, "never faster around the cactus")
	var cactus_end := flat(around.global_position, hero.global_position)
	check(cactus_end >= 4.0, "it retreats around the cactus to the band (%.2f m)" % cactus_end)
	check(steering_casts(around) <= 40, "bounded probes around the cactus (%d)" % steering_casts(around))
	cactus.queue_free()
	reset_area(arena)
	await physics(2)
	# 3. A sealed U-pocket (back + both sides), open towards the player.
	var pocket_center := hero.global_position + direction * 2.6
	var walls: Array[Node3D] = []
	walls.append(add_box(arena, pocket_center + direction * 1.2 + Vector3.UP * 1.5, Vector3(3.2, 3.0, 0.3), direction))
	walls.append(add_box(arena, pocket_center + side * 1.25 + Vector3.UP * 1.5, Vector3(2.6, 3.0, 0.3), side))
	walls.append(add_box(arena, pocket_center - side * 1.25 + Vector3.UP * 1.5, Vector3(2.6, 3.0, 0.3), side))
	var trapped := spawn_bloated(arena, direction * 2.6)
	await physics(2)
	var escaped_pocket := false
	var trapped_fastest := 0.0
	var trapped_finite := true
	for index in range(steps(8.0)):
		await physics_frame
		var offset := trapped.global_position - pocket_center
		offset.y = 0.0
		escaped_pocket = escaped_pocket or offset.dot(direction) > 1.2 or absf(offset.dot(side)) > 1.25
		if not knocked(trapped):
			trapped_fastest = maxf(trapped_fastest, flat_speed(trapped))
		trapped_finite = trapped_finite and trapped.global_position.is_finite()
	check(not escaped_pocket, "nothing tunnels out of the U-pocket")
	check(trapped_fastest <= pursuit + SPEED_EPS and trapped_finite, "never faster, finite positions")
	var episodes := int(range_of(trapped).get("cornered_episodes", 0))
	# Expected ~4: 0.6 s blocked -> 1.5 s HOLD -> retry, repeated.
	check(episodes >= 1 and episodes <= 5, "a sealed retreat falls back to a bounded HOLD (%d episodes in 8 s)" % episodes)
	check(steering_casts(trapped) <= 40, "bounded probes in the pocket (%d), no query spam" % steering_casts(trapped))
	var steering: Object = trapped.call("get_terrain_steering")
	check(steering == null or int((steering.call("snapshot") as Dictionary).get("side_switches", 0)) <= 12,
		"no endless side flipping")
	for node in walls:
		node.queue_free()
	reset_area(arena)
	await physics(2)
	# 4. NEAR-PLAYER rear wall: the Bloated 1.35 m from the REAL
	# player (capsules apart), a finite wall right behind it (centre 2.30 m,
	# 0.4 m thick, 3 m wide, both ends open). The retreat lies inside
	# enemy.gd's near-player terrain zone and must still navigate around this
	# PASSABLE wall with the shared steering; a permanent HOLD is a failure
	# here (only a sealed pocket, case 3, may hold).
	var near_center := hero.global_position + direction * 2.30
	var near_wall := add_box(arena, near_center + Vector3.UP * 1.5, Vector3(3.0, 3.0, 0.4), direction)
	var near_body := spawn_bloated(arena, direction * 1.35)
	if not require(near_body != null, "a Bloated 1.35 m from the player in front of a rear wall"):
		return
	await physics(2)
	check(flat(near_body.global_position, hero.global_position) > BLOATED_RADIUS + 0.45,
		"the capsules do not overlap (%.2f m)" % flat(near_body.global_position, hero.global_position))
	check(intent_of(near_body) == RangeIntent.RETREAT and int(near_body.call("_terrain_kind_now")) == KIND_AUTHORED,
		"1.35 m: RETREAT, steered by its own direction")
	var near_watch: Dictionary = await _watch_wall(near_body, near_center, direction, 1.5, 12.0, 0.2)
	var near_end := flat(near_body.global_position, hero.global_position)
	check(near_end >= 4.0, "it navigates around the finite rear wall next to the player (%.2f m after 12 s)" % near_end)
	check(not bool(near_watch["overlap"]) and bool(near_watch["finite"]), "never into or through the rear wall, finite positions")
	check(float(near_watch["fastest"]) <= pursuit + SPEED_EPS, "never faster around the rear wall (%.3f)" % float(near_watch["fastest"]))
	var near_steering: Object = near_body.call("get_terrain_steering")
	check(near_steering != null and int((near_steering.call("snapshot") as Dictionary).get("detours", 0)) >= 1,
		"the shared terrain steering made the detour (no teleport, no mask change)")
	check(steering_casts(near_body) <= 40, "bounded probes at the rear wall (%d)" % steering_casts(near_body))
	near_wall.queue_free()


# ------------------------------------------------------------------ sight --

func _test_sight() -> void:
	var arena: Node = await new_arena(9393)
	if not require(arena != null, "the sight arena composed"):
		return
	var hero: Node3D = arena.player
	var direction := clear_direction(arena, 6.0)
	add_box(arena, hero.global_position + direction * 2.5 + Vector3.UP * 1.5, Vector3(3.0, 3.0, 0.3), direction)
	var bloated := spawn_bloated(arena, direction * 5.0)
	if not require(bloated != null, "a Bloated behind a wall"):
		return
	await physics(2)
	prime(bloated)
	var start := bloated.global_position
	var blocked_seen := false
	var chased := false
	for index in range(steps(2.0)):
		await physics_frame
		blocked_seen = blocked_seen or int(bloated.get("spit_los_blocked")) >= 1
		chased = chased or (blocked_seen and intent_of(bloated) == RangeIntent.APPROACH)
	check(blocked_seen, "the spit's own line check reports the wall")
	check(chased, "a blocked line turns HOLD into a reposition (APPROACH)")
	check(flat(bloated.global_position, start) > 0.3, "the body really moves instead of freezing (%.2f m)"
		% flat(bloated.global_position, start))
	check(int(bloated.get("spit_los_blocked")) <= int(ceilf(2.0 / 0.5)) + 1,
		"no extra line queries: at most one per 0.5 s retry (%d)" % int(bloated.get("spit_los_blocked")))
	var warned := false
	for index in range(steps(14.0)):
		await physics_frame
		if int(bloated.get("spit_warnings")) >= 1:
			warned = true
			break
	check(warned, "around the wall the line clears and it spits")
	var context: Dictionary = (bloated.call("ai_snapshot") as Dictionary).get("context", {})
	check(int(context.get("line_reports_clear", 0)) >= 1, "the clear line was reported to the context")
	check(int(bloated.get("spit_los_blocked")) <= int(ceilf(16.0 / 0.5)) + 1, "line checks stayed retry-bounded overall")


# ------------------------------------------------------------------ crowd --

func _test_crowd() -> void:
	var arena: Node = await new_arena(9494)
	if not require(arena != null, "the crowd arena composed"):
		return
	var hero: Node3D = arena.player
	var direction := clear_direction(arena, 6.0)
	var side := Vector3(-direction.z, 0.0, direction.x)
	var bloated := spawn_bloated(arena, direction * 2.6)
	var blockers: Array[Node3D] = []
	for row in range(2):
		for column in range(-3, 4):
			var at := hero.global_position + direction * (4.2 + float(row) * 0.95) + side * (float(column) * 0.95)
			var walker := spawn_walker(arena, at)
			if walker != null:
				blockers.append(walker)
	if not require(bloated != null and blockers.size() >= 10, "a Bloated with a crowd behind it"):
		return
	check(bool(bloated.call("_allows_crowd_rest")), "the crowd rest stays enabled for the Bloated")
	var pursuit := float(bloated.call("pursuit_speed"))
	var fastest := 0.0
	var min_gap := INF
	for index in range(steps(6.0)):
		await physics_frame
		if not knocked(bloated):
			fastest = maxf(fastest, flat_speed(bloated))
		for walker in blockers:
			if is_instance_valid(walker):
				min_gap = minf(min_gap, flat(bloated.global_position, walker.global_position))
	check(fastest <= pursuit + SPEED_EPS, "never faster in the crowd (%.3f)" % fastest)
	check(min_gap >= BLOATED_RADIUS + 0.45 - 0.12, "no overlap with the crowd (closest %.2f m)" % min_gap)
	var episodes := int(range_of(bloated).get("cornered_episodes", 0))
	var end_distance := flat(bloated.global_position, hero.global_position)
	check(episodes <= 6, "the blocked retreat stays bounded (%d fallbacks in 6 s)" % episodes)
	check(end_distance >= 3.9 or episodes >= 1, "it either found room (%.2f m) or fell back to HOLD" % end_distance)
	check(int(bloated.get("intent_changes")) <= 2 * episodes + 4, "intent changes stay bounded (%d)" % int(bloated.get("intent_changes")))


# ----------------------------------------------------------------- pocket --

func _test_pocket() -> void:
	var arena: Node = await new_arena(9595)
	if not require(arena != null, "the pocket arena composed"):
		return
	var hero: Node3D = arena.player
	var center := hero.global_position
	var half := 9.0
	for facing: Vector3 in [Vector3.RIGHT, Vector3.LEFT, Vector3.FORWARD, Vector3.BACK]:
		add_box(arena, center + facing * half + Vector3.UP * 1.5, Vector3(2.0 * half + 1.0, 3.0, 0.4), facing)
	var bloateds: Array[Node3D] = []
	var everyone: Array[Node3D] = []
	var rng := RandomNumberGenerator.new()
	rng.seed = 4242
	for index in range(240):
		var angle := rng.randf() * TAU
		var radius := 2.0 + rng.randf() * (half - 2.8)
		var at := center + Vector3(cos(angle), 0.0, sin(angle)) * radius
		var body: Node3D = null
		if index % 30 == 0:
			body = spawn_bloated(arena, at - center)
			if body != null:
				bloateds.append(body)
		else:
			body = arena.director.spawn_definition(load(WALKER), {"health_multiplier": 1000.0, "xp_reward": 0, "elite": false}, at)
		if body != null:
			everyone.append(body)
	check(everyone.size() >= 200 and bloateds.size() == 8, "a 240 crowd with 8 Bloateds (%d / %d)" % [everyone.size(), bloateds.size()])
	var total_usec := 0
	var worst_usec := 0
	var measured := 0
	for index in range(steps(4.0)):
		var before := Time.get_ticks_usec()
		await physics_frame
		var spent := Time.get_ticks_usec() - before
		total_usec += spent
		worst_usec = maxi(worst_usec, spent)
		measured += 1
	print("info: DENSITY bloated_pocket240 enemies=%d bloateds=%d avg_frame_usec=%.1f peak_frame_usec=%d (whole frame, information only)"
		% [everyone.size(), bloateds.size(), float(total_usec) / maxf(float(measured), 1.0), worst_usec])
	var inside := true
	var finite := true
	var casts := 0
	for body in bloateds:
		if not is_instance_valid(body):
			continue
		var offset := body.global_position - center
		inside = inside and absf(offset.x) < half and absf(offset.z) < half
		finite = finite and body.global_position.is_finite()
		casts += steering_casts(body)
	check(inside, "no Bloated tunnelled out of the walled pocket")
	check(finite, "finite Bloated positions")
	check(casts <= 8 * 40, "bounded Bloated probes in the pocket (%d)" % casts)
	var budget: Object = arena.director.get("terrain_budget")
	check(budget == null or int(budget.get("max_casts_per_tick")) == 24, "the run-wide probe bound is unchanged")
	var los_ok := true
	for body in bloateds:
		if is_instance_valid(body):
			los_ok = los_ok and int(body.get("spit_los_blocked")) <= int(ceilf(4.0 / 0.5)) + 1
	check(los_ok, "line queries stay retry-bounded per Bloated in the crowd")


# -------------------------------------------------------------- lifecycle --

func _test_lifecycle() -> void:
	var arena: Node = await new_arena(9696)
	if not require(arena != null, "the lifecycle arena composed"):
		return
	var hostile: Node = arena.combat.hostile
	var direction := clear_direction(arena, 9.0)
	# Pause freezes motion, intent and every clock; no catch-up.
	var mover := spawn_bloated(arena, direction * 8.5)
	await physics(10)
	var frozen_at := mover.global_position
	var frozen_age := float(mover.get("spit_age"))
	arena.toggle_pause()
	await physics(30)
	check(mover.global_position == frozen_at and float(mover.get("spit_age")) == frozen_age, "pause freezes motion and clocks")
	arena.toggle_pause()
	arena.player.set("combat_enabled", false)
	await physics(1)
	check(flat(mover.global_position, frozen_at) <= float(mover.call("pursuit_speed")) / 60.0 + 0.01,
		"one step of motion after the pause (no catch-up)")
	check(float(mover.get("spit_age")) - frozen_age <= 1.0 / 60.0 + 0.0001, "one step of active age after the pause")
	reset_area(arena)
	await physics(2)
	# Travel ends a warning AT ONCE; the body keeps its distance logic.
	var traveller := spawn_bloated(arena, direction * 5.0, true)
	prime(traveller)
	var warned := false
	for index in range(steps(0.6)):
		await physics_frame
		if int(traveller.get("spit_state")) == STATE_WARNING:
			warned = true
			break
	check(warned, "a warning before travel")
	arena.combat.cancel_hostile_for_travel()
	check(int(traveller.get("spit_state")) == STATE_READY and not bool(traveller.call("is_spit_warning_visible"))
		and float(traveller.get("spit_cooldown")) > 6.5, "travel ends the warning in the SAME call (cooldown)")
	arena.combat.cancel_hostile_for_travel()
	check(int(traveller.get("spit_cancels")) == 1, "a second travel cancel is idempotent")
	reset_area(arena)
	await physics(2)
	# Death during a retreat: no late action, no slot. The death squash may
	# legitimately FREE the corpse within the next steps, so every fact about
	# the body itself is asserted SYNCHRONOUSLY, right after the lethal hit;
	# after awaiting only stable evidence is read (its instance id and the
	# pool's run counters), never the possibly freed node.
	var doomed := spawn_bloated(arena, direction * 2.4)
	await physics(4)
	check(intent_of(doomed) == RangeIntent.RETREAT, "a retreating Bloated")
	var doomed_id := doomed.get_instance_id()
	var doomed_at := doomed.global_position
	var granted_before := int(hostile.get("warnings_granted"))
	var launched_before := int(hostile.get("launched"))
	doomed.call("take_hit", 1.0e9)
	check(bool(doomed.get("is_dead")) and int(doomed.get("spit_state")) == STATE_READY
		and not bool(hostile.call("holds_warning", doomed)) and not bool(doomed.call("is_spit_warning_visible")),
		"dead AT ONCE: no warning, no slot, no warning visuals")
	check(int(doomed.get("spit_warnings")) == 0 and int(doomed.get("spit_shots")) == 0, "the retreating body never warned or fired")
	await physics(10)
	var corpse := instance_from_id(doomed_id) as Node3D
	check(corpse == null or (bool(corpse.get("is_dead")) and flat(corpse.global_position, doomed_at) < 0.05),
		"after 10 steps the corpse is freed or still dead where it died (no late motion)")
	check(int(hostile.get("warnings_granted")) == granted_before and int(hostile.get("launched")) == launched_before
		and int(hostile.call("warning_count")) == 0, "no late warning, launch or slot after the death")
	reset_area(arena)
	await physics(2)
	# RESULT closes the service: warning ends at once, nothing new starts.
	var late_direction := clear_direction(arena, 6.0)
	var late := spawn_bloated(arena, late_direction * 5.0, true)
	# Moving body after close: a second, MOVING Bloated (shipped speed) approaching from
	# 8.5 m when the service closes must stop every voluntary action.
	var taken: Array[Vector3] = [late_direction]
	var drifter := spawn_bloated(arena, clear_direction(arena, 9.0, taken) * 8.5)
	if not require(late != null and drifter != null, "the RESULT Bloateds spawned"):
		return
	prime(late)
	for index in range(steps(0.6)):
		await physics_frame
		if int(late.get("spit_state")) == STATE_WARNING:
			break
	check(int(late.get("spit_state")) == STATE_WARNING, "a warning before RESULT")
	check(intent_of(drifter) == RangeIntent.APPROACH and flat_speed(drifter) > 0.5, "the drifter approaches while the run is live")
	var warnings_before := int(late.get("spit_warnings"))
	var late_id := late.get_instance_id()
	var granted_at_close := int(hostile.get("warnings_granted"))
	arena.finish_run(false, &"hit")
	check(bool(hostile.get("closed")) and int(late.get("spit_state")) == STATE_READY
		and not bool(late.call("is_spit_warning_visible")), "RESULT ends the warning AT ONCE")
	var launched_at_close := int(hostile.get("launched"))
	late.set("spit_cooldown", 0.0)
	late.set("spit_retry", 0.0)
	var drift_at := drifter.global_position
	var drift_age := float(drifter.get("spit_age"))
	var drift_updates := int(range_of(drifter).get("updates", -1))
	var was_paused := paused
	# The result screen opens deferred and may pause the tree; keep physics
	# running on EVERY step so "no motion" cannot pass vacuously.
	for index in range(steps(2.0)):
		paused = false
		await physics_frame
	# Stable run-level evidence first (valid whatever happened to the bodies).
	check(int(hostile.get("warnings_granted")) == granted_at_close and int(hostile.get("launched")) == launched_at_close,
		"a CLOSED service grants no warning and launches nothing afterwards")
	# RESULT does not remove enemies (arena._enter_result closes services, it
	# frees no body; both are within despawn range and alive), so a vanished
	# body is itself a failure. Validity is checked BEFORE any body access.
	var late_alive := instance_from_id(late_id) != null and is_instance_valid(late)
	var drifter_alive := is_instance_valid(drifter)
	check(late_alive and drifter_alive, "both Bloateds still exist after RESULT (nothing removed them)")
	if late_alive:
		check(int(late.get("spit_warnings")) == warnings_before and int(late.get("spit_shots")) == 0,
			"a CLOSED service never starts a new warning")
		var context: Dictionary = (late.call("ai_snapshot") as Dictionary).get("context", {})
		check(int(context.get("service", -1)) == 3, "the context knows the service is CLOSED")
	if drifter_alive:
		var drift := flat(drifter.global_position, drift_at)
		check(drift < 0.01 and flat_speed(drifter) < 0.001,
			"CLOSED: the moving Bloated makes no voluntary motion for 2 s (%.3f m)" % drift)
		check(float(drifter.get("spit_age")) == drift_age and int(range_of(drifter).get("updates", -2)) == drift_updates,
			"CLOSED: no active clock ages and no intent decision is made")
		# Positive control: physics runs and physical knockback is preserved.
		var knock_from := drifter.global_position
		drifter.call("apply_knockback", late_direction, 8.0)
		for index in range(4):
			paused = false
			await physics_frame
		check(is_instance_valid(drifter) and flat(drifter.global_position, knock_from) > 0.02,
			"CLOSED: a physical knockback still moves the stopped Bloated (physics ran)")
	check(int(arena.flow_state) == FLOW_RESULT, "the run shows its result")
	paused = was_paused


# ---------------------------------------------------------------- reentry --

func spit_art_children(body: Node) -> int:
	var count := 0
	for child in body.get_children():
		if String(child.name).begins_with("Spit") and child is Sprite3D:
			count += 1
	return count


func check_parts(body: Node, expected: bool, label: String) -> void:
	# Each warning part on its own: a partly shown warning must not
	# hide behind the legacy all-three helper is_spit_warning_visible().
	var parts: Array = body.call("spit_warning_parts_visible")
	check(parts.size() == 3 and bool(parts[0]) == expected, "%s: charge %s" % [label, "shown" if expected else "hidden"])
	check(parts.size() == 3 and bool(parts[1]) == expected, "%s: hint %s" % [label, "shown" if expected else "hidden"])
	check(parts.size() == 3 and bool(parts[2]) == expected, "%s: marker %s" % [label, "shown" if expected else "hidden"])


func _test_reentry() -> void:
	# Partial warning resurrection: a SYNCHRONOUS cancel from inside the warning art's own
	# callbacks (child creation, a part being shown) must not let the running
	# _show_spit_warning resurrect any part, and nothing may fire later.
	var arena: Node = await new_arena(9797)
	if not require(arena != null, "the reentry arena composed"):
		return
	var hostile: Node = arena.combat.hostile
	var hero: Node3D = arena.player
	var direction := clear_direction(arena, 6.0)
	var bloated := spawn_bloated(arena, direction * 5.0, true)
	if not require(bloated != null, "a real Bloated 5 m away"):
		return
	await physics(3)
	# Physics off: every AI step below is one explicit hook call.
	bloated.set_physics_process(false)
	bloated.set("spit_age", 3.0)
	bloated.set("spit_visible_time", 1.0)
	bloated.set("spit_cooldown", 0.0)
	bloated.set("spit_retry", 0.0)
	var dt := 1.0 / float(Engine.physics_ticks_per_second)
	var launched_before := int(hostile.get("launched"))
	var hits := {"enter": 0, "visible": 0}
	# 1. Cancel from the FIRST child_entered_tree of the lazily built art.
	var on_enter := func(_node: Node) -> void:
		hits["enter"] = int(hits["enter"]) + 1
		if int(hits["enter"]) == 1:
			bloated.call("cancel_spit_warning")
	bloated.child_entered_tree.connect(on_enter)
	bloated.call("_behavior_velocity", dt, hero.global_position - bloated.global_position)
	bloated.child_entered_tree.disconnect(on_enter)
	check(int(hits["enter"]) >= 1 and int(bloated.get("spit_warnings")) == 1,
		"the warning started and its art was attached (the callback ran)")
	check_parts(bloated, false, "cancel during child creation")
	check(not bool(bloated.call("is_spit_warning_visible")), "the legacy helper agrees")
	check(int(bloated.get("spit_state")) == STATE_READY and int(bloated.get("spit_cancels")) == 1
		and float(bloated.get("spit_cooldown")) > 6.5, "READY, ONE cancel, the cooldown runs")
	check(not bool(hostile.call("holds_warning", bloated)) and int(hostile.call("warning_count")) == 0,
		"no warning slot is held")
	check(spit_art_children(bloated) == 3, "exactly one complete art set exists (%d parts)" % spit_art_children(bloated))
	for index in range(steps(1.2)):
		bloated.call("_behavior_velocity", dt, hero.global_position - bloated.global_position)
	check(int(bloated.get("spit_shots")) == 0 and int(hostile.get("launched")) == launched_before,
		"nothing fires after the cancelled windup would have ended")
	check_parts(bloated, false, "1.2 s later")
	# 2. Reused art: cancel from the charge's visibility_changed while it is shown.
	bloated.set("spit_cooldown", 0.0)
	bloated.set("spit_retry", 0.0)
	var charge: Sprite3D = bloated.get("spit_charge")
	var on_visible := func() -> void:
		if charge.visible:
			hits["visible"] = int(hits["visible"]) + 1
			bloated.call("cancel_spit_warning")
	charge.visibility_changed.connect(on_visible)
	bloated.call("_behavior_velocity", dt, hero.global_position - bloated.global_position)
	charge.visibility_changed.disconnect(on_visible)
	check(int(hits["visible"]) == 1 and int(bloated.get("spit_warnings")) == 2, "the second warning started and was cancelled while shown")
	check_parts(bloated, false, "cancel during a part reveal")
	check(int(bloated.get("spit_state")) == STATE_READY and int(bloated.get("spit_cancels")) == 2
		and not bool(hostile.call("holds_warning", bloated)), "READY, ONE more cancel, no slot")
	check(spit_art_children(bloated) == 3 and bloated.get("spit_charge") == charge, "the cached art set is reused")
	# 3. After the cooldown the next warning is complete and fires ONCE.
	bloated.set("spit_cooldown", 0.0)
	bloated.set("spit_retry", 0.0)
	bloated.call("_behavior_velocity", dt, hero.global_position - bloated.global_position)
	check(int(bloated.get("spit_state")) == STATE_WARNING and bool(hostile.call("holds_warning", bloated)),
		"a valid warning after the cooldown holds its slot")
	check_parts(bloated, true, "a valid warning")
	var fired_after := -1
	for index in range(steps(1.5)):
		bloated.call("_behavior_velocity", dt, hero.global_position - bloated.global_position)
		if int(bloated.get("spit_shots")) >= 1:
			fired_after = index
			break
	check(fired_after > 0 and int(bloated.get("spit_shots")) == 1 and int(hostile.get("launched")) == launched_before + 1,
		"the valid warning fires exactly ONCE (after %d steps)" % fired_after)
	check_parts(bloated, false, "after the shot")
	check(int(bloated.get("spit_state")) == STATE_READY and int(hostile.call("warning_count")) == 0,
		"READY again, no slot left")
	bloated.set_physics_process(true)
