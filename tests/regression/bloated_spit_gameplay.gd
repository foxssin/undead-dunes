extends SceneTree

# ---------------------------------------------------------------------------
# BLOATED SPIT GAMEPLAY (package 3c + the user's ballistic extension): the
# real Bloated producer in REAL composed arenas (shipped arena scene, real
# director spawns, real CombatController / HostileProjectiles, real physics,
# the real player capsule and the existing infection judge). Headless.
# Worker-written; the coordinator imports and executes it.
#
# Test priming: a test Bloated stands still (movement_speed 0, the usual
# fixture), screen_check_override = 1 and, where the section is not about
# the start gates, its spawn age / on-screen time are pre-filled ("prime")
# so the attack starts in the next step. The player's own weapon is
# disarmed (combat_enabled = false) so no knockback interferes unless a
# section applies one on purpose; the player is immune unless a section
# tests the infection judge.
#
#   gates      >= 2 s age and 0.75 s on screen before the first warning; off
#              screen / too near / too far / a wall in the line: no warning,
#              the retry is bounded (no warning attempt every frame)
#   lob        3.3 / 5 / 6.8 m: the start ground point is the player's feet,
#              the landing marker lies on it, 0.9 s warning, ONE real lob
#              with positive start vy, a visible apex and falling arrival,
#              flight time = flat distance / 6 m/s, positions on the frozen
#              arc, it meets the player's capsule on the way down; one
#              warning cue + one fire cue per attack; 7 s cooldown
#   target     the marker and target stay fixed while the player moves
#              (warning and flight): the ball lands where the player WAS; a
#              real knockback during the warning moves the body, the lob
#              starts from the REAL new spawn point to the SAME target; a
#              body pushed out of reach cancels cleanly with the cooldown
#   data       speed / angle data change the real flight; changing the
#              Bloated's data after the launch changes nothing in flight
#   walls      a high wall in flight stops the ball (no judge); a low wall
#              is flown over; a grazing wall edge stops it; a wall right in
#              front of the belly refuses the launch
#   player     the real capsule's rounded top (pool player_toi against the
#              real player); an immune player still consumes the ball ONCE;
#              an accepted hit infects through the existing judge; a carried
#              cure is used first
#   budgets    six Bloateds: never more than two warnings; refused starts
#              retry at most every 0.5 s; at most 12 live spits
#   lifecycle  death during the warning (no shot, marker gone at once); a
#              thrown ball outlives its Bloated; pause freezes warning and
#              flight (no catch-up); travel cancels warning + ball AT ONCE;
#              RESULT closes everything AT ONCE; nothing survives at the Title
#
# Summary: "BLOATED SPIT GAMEPLAY checks=N failures=M sections=K/8"; exit 1 on
# any failure. All four persistence leases; in-memory profile stores; real
# files compared by SHA-256.
# Run: <godot_console.exe> --headless --path . --audio-driver Dummy \
#          --script res://tests/regression/bloated_spit_gameplay.gd
# ---------------------------------------------------------------------------

const HostileScript := preload("res://scripts/combat/hostile_projectiles.gd")
const SpitScript := preload("res://scripts/combat/spit_projectile.gd")
const Holder := preload("res://tests/fixtures/spit_holder.gd")
const ARENA_SCENE := "res://scenes/run/arena.tscn"
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const BLOATED := "res://data/enemies/bloated.tres"
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
const REAPER := 1
const FLOW_RESULT := 3
const STATE_READY := 0
const STATE_WARNING := 1
const SPIT_RADIUS := 0.22
const CAPSULE_REACH := 0.45 + 0.22
const SECTION_MINIMUMS := {"gates": 10, "lob": 30, "target": 12, "data": 8, "walls": 12, "player": 12, "budgets": 10,
	"lifecycle": 18}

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
	begin_section("gates")
	await _test_gates()
	end_section()
	begin_section("lob")
	await _test_lob()
	end_section()
	begin_section("target")
	await _test_target()
	end_section()
	begin_section("data")
	await _test_data()
	end_section()
	begin_section("walls")
	await _test_walls()
	end_section()
	begin_section("player")
	await _test_player()
	end_section()
	begin_section("budgets")
	await _test_budgets()
	end_section()
	begin_section("lifecycle")
	await _test_lifecycle()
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
	print("BLOATED SPIT GAMEPLAY checks=%d failures=%d sections=%d/%d" % [checks, failures, sections_complete,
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


func step_seconds() -> float:
	return 1.0 / float(Engine.physics_ticks_per_second)


func fresh_profile() -> void:
	paused = false
	gp.end_debug_lease()
	gp.begin_debug_lease({"store": MemoryProfileStore.new(ProfileOwner.local_owner())})


func new_arena(character_index: int = REAPER) -> Node:
	paused = false
	session.selected_character = character_index
	session.selected_mode = 0
	session.set_ultimate(character_index, &"")
	var arena: Node = (load(ARENA_SCENE) as PackedScene).instantiate()
	arena.set("travel_fade_seconds", 0.0)
	arena.set("spawn_seed", 8181)
	arena.set("upgrade_seed", 8282)
	arena.set("area_seed", 83)
	for property in ["loot_seed", "boss_seed", "oasis_seed", "mutation_seed"]:
		arena.set(property, 8383)
	change_scene_to_node(arena)
	await frames(5)
	if arena.get("run_state") == null or arena.get("combat") == null:
		return null
	arena.director.spawning_enabled = false
	arena.run_state.immunity_remaining = 1.0e6
	arena.combat.clear_transient_actors(null)
	disarm(arena)
	await physics(2)
	return arena


func disarm(arena: Node) -> void:
	# The player's own weapon stays quiet (no knockback on the test Bloated).
	arena.player.set("combat_enabled", false)


func hostile_of(arena: Node) -> Node:
	return arena.combat.hostile


func flat(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()


func clear_direction(arena: Node, distance: float, skip: Array[Vector3] = []) -> Vector3:
	# A flat direction whose corridor (centre and +-0.8 m, at the shot height
	# and at 2.4 m for the arc) is free of scenery up to `distance` + 2 m.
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
		var side := Vector3(-direction.z, 0.0, direction.x) * 0.8
		var clear := true
		for height: float in [0.9, 2.4]:
			for offset: Vector3 in [Vector3.ZERO, side, -side]:
				var start := hero.global_position + Vector3.UP * height + offset
				var query := PhysicsRayQueryParameters3D.create(start, start + direction * (distance + 2.0), 1)
				clear = clear and space.intersect_ray(query).is_empty()
		if clear:
			return direction
	return Vector3.RIGHT


func spawn_bloated(arena: Node, offset: Vector3) -> Node3D:
	var hero: Node3D = arena.player
	var enemy: Node3D = arena.director.spawn_definition(load(BLOATED), {"health_multiplier": 1000.0, "xp_reward": 0,
		"elite": false}, hero.global_position + offset)
	if enemy != null:
		enemy.set("movement_speed", 0.0)
		enemy.set("screen_check_override", 1)
	return enemy


func prime(bloated: Node3D) -> void:
	# Pre-fills the start gates (see the header); cooldown / retry cleared.
	bloated.set("spit_age", 10.0)
	bloated.set("spit_visible_time", 5.0)
	bloated.set("spit_cooldown", 0.0)
	bloated.set("spit_retry", 0.0)


func wait_state(bloated: Node3D, state: int, max_seconds: float) -> bool:
	for index in range(steps(max_seconds)):
		if not is_instance_valid(bloated):
			return false
		if int(bloated.get("spit_state")) == state:
			return true
		await physics_frame
	return is_instance_valid(bloated) and int(bloated.get("spit_state")) == state


func wait_shots(bloated: Node3D, count: int, max_seconds: float) -> bool:
	for index in range(steps(max_seconds)):
		if int(bloated.get("spit_shots")) >= count:
			return true
		await physics_frame
	return int(bloated.get("spit_shots")) >= count


func live_spit(hostile: Node) -> SpitScript:
	for node: Node3D in hostile.get("slots"):
		if bool(node.get("active")):
			return node as SpitScript
	return null


func last_outcome(hostile: Node) -> Dictionary:
	var entries: Array = hostile.get("outcome_log")
	return entries[entries.size() - 1] if not entries.is_empty() else {}


func follow(spit: SpitScript, max_seconds: float, each: Callable = Callable()) -> Dictionary:
	# Watches one live ball until it ends: the first / last vertical speed,
	# the highest point, and whether every seen position was on its arc.
	var summary := {"frames": 0, "first_vy": 0.0, "last_vy": 0.0, "max_y": -INF, "on_curve": true, "start_y": INF,
		"generation": spit.generation if spit != null else -1}
	if spit == null:
		return summary
	var generation := spit.generation
	for index in range(steps(max_seconds)):
		if not spit.active or spit.generation != generation:
			break
		if int(summary.frames) == 0:
			summary.first_vy = spit.velocity().y
			summary.start_y = spit.global_position.y
		summary.last_vy = spit.velocity().y
		summary.max_y = maxf(float(summary.max_y), spit.global_position.y)
		summary.on_curve = bool(summary.on_curve) and spit.global_position.distance_to(spit.point_at(spit.age)) < 0.001
		summary.frames = int(summary.frames) + 1
		if each.is_valid():
			each.call(index)
		await physics_frame
	return summary


func add_wall(arena: Node, center: Vector3, size: Vector3, facing: Vector3 = Vector3.ZERO) -> StaticBody3D:
	var body := StaticBody3D.new()
	body.name = "SpitTestWall"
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


func reset_area(arena: Node) -> void:
	arena.combat.clear_transient_actors(null)
	disarm(arena)


# ------------------------------------------------------------------ gates --

func _test_gates() -> void:
	var arena: Node = await new_arena()
	if not require(arena != null, "the gates arena composed"):
		return
	var hostile := hostile_of(arena)
	check(hostile != null and (hostile.get("slots") as Array).size() == HostileScript.MAX_PROJECTILES, "the run owns the 12-spit pool")
	var direction := clear_direction(arena, 5.0)
	var fresh := spawn_bloated(arena, direction * 4.5)
	if not require(fresh != null, "a Bloated spawned"):
		return
	check(fresh.get("spit") != null and fresh.get("hostile") == hostile, "the Bloated has its spit module and the run's pool")
	await physics(steps(1.8))
	check(int(fresh.get("spit_warnings")) == 0, "no warning before 2 s of active age")
	check(await wait_state(fresh, STATE_WARNING, 0.6), "the first warning starts at about 2 s")
	check(float(fresh.get("spit_age")) >= 2.0 and float(fresh.get("spit_visible_time")) >= 0.75, "age >= 2 s and >= 0.75 s on screen")
	reset_area(arena)
	await physics(2)
	var hidden := spawn_bloated(arena, direction * 4.5)
	hidden.set("screen_check_override", 0)
	hidden.set("spit_age", 10.0)
	await physics(steps(2.0))
	check(int(hidden.get("spit_warnings")) == 0 and float(hidden.get("spit_visible_time")) == 0.0, "off screen: never a warning")
	reset_area(arena)
	await physics(2)
	var near := spawn_bloated(arena, direction * 2.5)
	var far := spawn_bloated(arena, clear_direction(arena, 8.0, [direction]) * 7.7)
	prime(near)
	prime(far)
	await physics(steps(1.0))
	check(int(near.get("spit_warnings")) == 0 and int(far.get("spit_warnings")) == 0, "below 3 m and beyond 7 m: no warning")
	reset_area(arena)
	await physics(2)
	var hero: Node3D = arena.player
	add_wall(arena, hero.global_position + direction * 2.5 + Vector3.UP * 1.5, Vector3(3.0, 3.0, 0.3), direction)
	var blocked := spawn_bloated(arena, direction * 4.5)
	await physics(2)
	prime(blocked)
	await physics(steps(1.05))
	check(int(blocked.get("spit_warnings")) == 0 and int(blocked.get("spit_los_blocked")) >= 1, "a wall in the line: no warning")
	check(int(blocked.get("spit_los_blocked")) <= 3, "the blocked line is retried at most every 0.5 s (%d in 1 s)"
		% int(blocked.get("spit_los_blocked")))
	check(int(hostile.get("launched")) == 0, "no gate produced a shot")


# -------------------------------------------------------------------- lob --

func _test_lob() -> void:
	var arena: Node = await new_arena()
	if not require(arena != null, "the lob arena composed"):
		return
	var hostile := hostile_of(arena)
	var hero: Node3D = arena.player
	var direction := clear_direction(arena, 7.0)
	var charge_cues := int((ga.sfx_counts as Dictionary).get(&"bloated_spit_charge", 0))
	var fire_cues := int((ga.sfx_counts as Dictionary).get(&"bloated_spit", 0))
	var attacks := 0
	for distance: float in [3.3, 5.0, 6.8]:
		var label := "%.1f m" % distance
		reset_area(arena)
		await physics(2)
		var immune_before := int(arena.combat.get("immune_contacts"))
		var bloated := spawn_bloated(arena, direction * distance)
		if not require(bloated != null, "%s: a Bloated spawned" % label):
			return
		prime(bloated)
		if not require(await wait_state(bloated, STATE_WARNING, 0.5), "%s: the warning starts" % label):
			return
		attacks += 1
		var target: Vector3 = bloated.get("spit_target")
		check(flat(target, hero.global_position) < 0.01 and absf(target.y - hero.global_position.y) < 0.01,
			"%s: the target is the player's GROUND point at the start" % label)
		check(bool(bloated.call("is_spit_warning_visible")), "%s: charge, hint and landing marker show" % label)
		var marker: Vector3 = bloated.call("spit_marker_position")
		check(flat(marker, target) < 0.01 and absf(marker.y - target.y) < 0.15, "%s: the marker lies on the target" % label)
		var warning_frames := 0
		while int(bloated.get("spit_state")) == STATE_WARNING and warning_frames < steps(2.0):
			warning_frames += 1
			await physics_frame
		check(absf(float(warning_frames) * step_seconds() - 0.9) <= 2.0 * step_seconds() + 0.001,
			"%s: a 0.9 s warning (%d steps)" % [label, warning_frames])
		check(int(bloated.get("spit_shots")) == 1 and not bool(bloated.call("is_spit_warning_visible")),
			"%s: ONE shot; the warning visuals are gone" % label)
		var spit := live_spit(hostile)
		if not require(spit != null, "%s: a live ball" % label):
			return
		var spawn_flat := flat(spit.lob_origin, target)
		check(absf(spit.lob_time - spawn_flat / 6.0) < 0.001 and spit.lob_rise > 0.0,
			"%s: flight time = %.2f m / 6 m/s, positive start vy" % [label, spawn_flat])
		check(absf(flat(spit.lob_origin, bloated.global_position) - (float(bloated.call("get_body_radius")) + SPIT_RADIUS + 0.05)) < 0.01
			and absf(spit.lob_origin.y - (bloated.global_position.y + 0.9)) < 0.01, "%s: it leaves the belly front at 0.9 m" % label)
		var summary: Dictionary = await follow(spit, 2.0)
		check(float(summary.first_vy) > 0.0 and float(summary.max_y) > float(summary.start_y) + 0.05,
			"%s: rising first, apex %.2f m" % [label, float(summary.max_y)])
		check(float(summary.last_vy) < 0.0, "%s: arriving from above (vy %.2f)" % [label, float(summary.last_vy)])
		check(bool(summary.on_curve), "%s: every seen position on the frozen arc" % label)
		var outcome := last_outcome(hostile)
		var point: Vector3 = outcome.get("point", Vector3.INF)
		check(StringName(outcome.get("outcome", &"")) == &"player", "%s: it met the player's capsule" % label)
		var axis_distance := flat(point, hero.global_position)
		var feet := hero.global_position.y
		var nearest_y := clampf(point.y, feet + 0.45, feet + 1.35)
		var to_axis := Vector2(axis_distance, point.y - nearest_y).length()
		check(absf(to_axis - CAPSULE_REACH) < 0.03, "%s: the contact lies on the capsule surface + ball radius (%.3f m)" % [label, to_axis])
		check(int(arena.combat.get("immune_contacts")) == immune_before + 1 and not bool(arena.run_state.infected),
			"%s: the immune player consumed it ONCE through the judge" % label)
		check(float(bloated.get("spit_cooldown")) > 6.0, "%s: the 7 s cooldown runs" % label)
	check(int(hostile.get("player_contacts")) == 3 and int(arena.combat.get("hostile_judged")) == 3, "three contacts, three judge calls")
	check(int((ga.sfx_counts as Dictionary).get(&"bloated_spit_charge", 0)) - charge_cues <= attacks
		and int((ga.sfx_counts as Dictionary).get(&"bloated_spit", 0)) - fire_cues <= attacks,
		"at most one warning cue and one fire cue per attack")
	check(int(hostile.get("blocked")) == 0 and int(hostile.get("max_active")) == 1, "one ball at a time, no shield in this run")


# ----------------------------------------------------------------- target --

func _test_target() -> void:
	var arena: Node = await new_arena()
	if not require(arena != null, "the target arena composed"):
		return
	var hostile := hostile_of(arena)
	var hero: Node3D = arena.player
	var direction := clear_direction(arena, 6.0)
	var side := Vector3(-direction.z, 0.0, direction.x)
	var bloated := spawn_bloated(arena, direction * 5.0)
	prime(bloated)
	if not require(await wait_state(bloated, STATE_WARNING, 0.5), "the warning starts"):
		return
	var target: Vector3 = bloated.get("spit_target")
	var marker: Vector3 = bloated.call("spit_marker_position")
	hero.global_position += side * 2.0
	await physics(10)
	check((bloated.get("spit_target") as Vector3) == target and (bloated.call("spit_marker_position") as Vector3).is_equal_approx(marker),
		"the player moved 2 m: target and marker stay")
	check(await wait_shots(bloated, 1, 1.2), "the shot follows the warning")
	var spit := live_spit(hostile)
	if not require(spit != null, "a live ball"):
		return
	check(spit.lob_target.is_equal_approx(target + Vector3.UP * SPIT_RADIUS), "the ball flies to the FIXED target")
	var hero_ref := hero
	var away := side
	await follow(spit, 2.0, func(index: int) -> void:
		if index == 5:
			hero_ref.global_position += away * 1.5)
	var outcome := last_outcome(hostile)
	check(StringName(outcome.get("outcome", &"")) == &"ground"
		and (outcome.get("point", Vector3.INF) as Vector3).distance_to(target + Vector3.UP * SPIT_RADIUS) < 0.05,
		"no homing: it lands where the player WAS")
	check(int(hostile.get("player_contacts")) == 0 and int(hostile.get("ground_stops")) == 1, "no contact with the moved player")
	check(int(hostile.call("visible_puffs")) == 1, "the landing shows one pixel puff")
	# A real knockback during the warning: same target, real spawn point.
	reset_area(arena)
	hero.global_position -= side * 3.5
	await physics(2)
	var pushed := spawn_bloated(arena, direction * 4.5)
	prime(pushed)
	if not require(await wait_state(pushed, STATE_WARNING, 0.5), "the second warning starts"):
		return
	var pushed_target: Vector3 = pushed.get("spit_target")
	var start_position := pushed.global_position
	pushed.call("apply_knockback", direction, 8.0)
	check(await wait_shots(pushed, 1, 1.2), "the knocked Bloated still fires after its warning")
	var moved := flat(pushed.global_position, start_position)
	check(moved > 0.02, "the knockback really moved the warning body (%.2f m)" % moved)
	var pushed_spit := live_spit(hostile)
	check(pushed_spit != null and pushed_spit.lob_target.is_equal_approx(pushed_target + Vector3.UP * SPIT_RADIUS),
		"the lob still flies to the target captured at the start")
	check(pushed_spit != null and absf(flat(pushed_spit.lob_origin, pushed.global_position) - (float(pushed.call("get_body_radius"))
		+ SPIT_RADIUS + 0.05)) < 0.05, "from the REAL spawn point of the moved body")
	# Pushed out of reach: a clean cancel with the cooldown.
	reset_area(arena)
	await physics(2)
	var lost := spawn_bloated(arena, direction * 6.5)
	prime(lost)
	if not require(await wait_state(lost, STATE_WARNING, 0.5), "the third warning starts"):
		return
	var refused_before := int(hostile.get("lob_refused"))
	lost.global_position += direction * 4.0
	check(await wait_state(lost, STATE_READY, 1.2), "the warning ends")
	check(int(hostile.get("lob_refused")) == refused_before + 1 and int(lost.get("spit_shots")) == 0
		and int(lost.get("spit_cancels")) == 1, "a target beyond 9 m / 1.5 s is refused, counted as a cancel")
	check(float(lost.get("spit_cooldown")) > 6.5 and int(hostile.call("warning_count")) == 0 and live_spit(hostile) == null,
		"the cooldown starts; no slot or ball remains")


# ------------------------------------------------------------------- data --

func _test_data() -> void:
	var arena: Node = await new_arena()
	if not require(arena != null, "the data arena composed"):
		return
	var hostile := hostile_of(arena)
	var direction := clear_direction(arena, 6.0)
	var bloated := spawn_bloated(arena, direction * 5.0)
	var data: Resource = bloated.get("spit")
	check(data != null and data != (load(BLOATED) as EnemyDefinition).spit_attack, "each Bloated owns a sanitized COPY of the data")
	data.set("speed", 9.0)
	data.set("launch_angle_degrees", 20.0)
	prime(bloated)
	if not require(await wait_shots(bloated, 1, 1.6), "the data variant fires"):
		return
	var spit := live_spit(hostile)
	if not require(spit != null, "a live ball"):
		return
	var flat_distance := flat(spit.lob_origin, spit.lob_target)
	check(absf(spit.lob_time - flat_distance / 9.0) < 0.001, "9 m/s: flight time %.3f s" % spit.lob_time)
	check(absf(spit.lob_rise - 9.0 * tan(deg_to_rad(20.0))) < 0.001, "20 deg: start vy %.2f m/s" % spit.lob_rise)
	var frozen := [spit.lob_time, spit.lob_rise, spit.lob_gravity, spit.radius]
	data.set("speed", 2.0)
	data.set("launch_angle_degrees", 60.0)
	data.set("radius", 0.45)
	var summary: Dictionary = await follow(spit, 2.0)
	check([spit.lob_time, spit.lob_rise, spit.lob_gravity, spit.radius] == frozen and bool(summary.on_curve)
		and absf(spit.glob_extent() - 2.0 * SPIT_RADIUS) < 0.0001,
		"changing the data after the launch changes nothing in flight (nor the drawn %.2f m glob)" % spit.glob_extent())
	check(int(summary.frames) <= steps(flat_distance / 9.0) + 2, "the faster ball arrives in %d steps" % int(summary.frames))
	# The pool REUSES its spit nodes: snapshot the variant's frozen values now,
	# before reset_area / the next launch may hand the same node to the plain
	# ball (comparing against `spit` afterwards would compare a node to itself).
	var variant_time: float = frozen[0]
	var variant_rise: float = frozen[1]
	# The default data from the same distance flies longer and higher.
	reset_area(arena)
	await physics(2)
	var plain := spawn_bloated(arena, direction * 5.0)
	prime(plain)
	await wait_shots(plain, 1, 1.6)
	var plain_spit := live_spit(hostile)
	check(plain_spit != null and plain_spit.lob_time > variant_time + 0.2 and plain_spit.lob_rise > variant_rise
		and absf(plain_spit.lob_speed - 6.0) < 0.001 and absf(plain_spit.lob_rise - 6.0 * tan(deg_to_rad(35.0))) < 0.001,
		"the shipped 6 m/s / 35 deg lob is slower and steeper (%.3f s vs %.3f s)"
		% [plain_spit.lob_time if plain_spit != null else -1.0, variant_time])
	var plain_summary: Dictionary = await follow(plain_spit, 2.0)
	check(float(plain_summary.max_y) > float(summary.max_y) + 0.1, "and really flies higher (%.2f m vs %.2f m)"
		% [float(plain_summary.max_y), float(summary.max_y)])
	check(int(hostile.get("launched")) == 2, "two launches")


# ------------------------------------------------------------------ walls --

func _test_walls() -> void:
	var arena: Node = await new_arena()
	if not require(arena != null, "the walls arena composed"):
		return
	var hostile := hostile_of(arena)
	var hero: Node3D = arena.player
	var direction := clear_direction(arena, 6.0)
	var side := Vector3(-direction.z, 0.0, direction.x)
	# High wall dropped into the path after the warning started.
	var high := spawn_bloated(arena, direction * 5.0)
	prime(high)
	if not require(await wait_state(high, STATE_WARNING, 0.5), "the warning starts"):
		return
	var wall := add_wall(arena, hero.global_position + direction * 2.6 + Vector3.UP * 2.0, Vector3(3.0, 4.0, 0.3), direction)
	await wait_shots(high, 1, 1.2)
	var high_spit := live_spit(hostile)
	await follow(high_spit, 2.0)
	check(StringName(last_outcome(hostile).get("outcome", &"")) == &"wall" and int(hostile.get("player_contacts")) == 0,
		"a HIGH wall stops the ball; the player is never judged")
	check(int(hostile.call("visible_puffs")) == 1, "the wall impact shows one puff")
	wall.queue_free()
	# Low wall: flown over.
	reset_area(arena)
	add_wall(arena, hero.global_position + direction * 2.6 + Vector3.UP * 0.2, Vector3(3.0, 0.4, 0.3), direction)
	await physics(3)
	var low := spawn_bloated(arena, direction * 5.0)
	prime(low)
	check(await wait_shots(low, 1, 1.6), "a 0.4 m wall does not block the start line")
	var low_spit := live_spit(hostile)
	var bottom_over := INF
	if low_spit != null:
		var at := flat(low_spit.lob_origin, hero.global_position + direction * 2.6)
		bottom_over = low_spit.point_at(at / low_spit.lob_speed).y - SPIT_RADIUS - hero.global_position.y
	await follow(low_spit, 2.0)
	check(bottom_over > 0.4 and StringName(last_outcome(hostile).get("outcome", &"")) == &"player",
		"the arc clears the LOW wall (ball bottom %.2f m above it) and reaches the player" % bottom_over)
	# A grazing edge 0.1 m beside the ball's line.
	reset_area(arena)
	await physics(2)
	var graze := spawn_bloated(arena, direction * 5.0)
	prime(graze)
	if not require(await wait_state(graze, STATE_WARNING, 0.5), "the graze warning starts"):
		return
	var line_mid := hero.global_position + direction * 2.6
	add_wall(arena, line_mid + side * (0.1 + 1.0) + Vector3.UP * 2.0, Vector3(2.0, 4.0, 0.2), direction)
	await wait_shots(graze, 1, 1.2)
	await physics(2)
	var space := hero.get_world_3d().direct_space_state
	var ray := PhysicsRayQueryParameters3D.create(graze.global_position + Vector3.UP * 0.9, hero.global_position + Vector3.UP * 0.9, 1)
	check(space.intersect_ray(ray).is_empty(), "a centre ray along the line misses the edge")
	await follow(live_spit(hostile), 2.0)
	check(StringName(last_outcome(hostile).get("outcome", &"")) == &"wall", "the real 0.22 m ball grazes the edge and stops")
	# A wall right in front of the belly: the launch is refused.
	reset_area(arena)
	await physics(2)
	var boxed := spawn_bloated(arena, direction * 5.0)
	prime(boxed)
	if not require(await wait_state(boxed, STATE_WARNING, 0.5), "the boxed warning starts"):
		return
	var blocked_before := int(hostile.get("spawn_blocked"))
	add_wall(arena, boxed.global_position - direction * 0.86 + Vector3.UP * 1.0, Vector3(1.6, 2.0, 0.08), direction)
	check(await wait_state(boxed, STATE_READY, 1.2), "the warning ends")
	check(int(hostile.get("spawn_blocked")) == blocked_before + 1 and int(boxed.get("spit_shots")) == 0
		and int(boxed.get("spit_cancels")) == 1 and float(boxed.get("spit_cooldown")) > 6.5,
		"a wall between belly and spawn point refuses the launch (cancel + cooldown)")
	check(live_spit(hostile) == null and int(hostile.get("judged_accepted")) == 0, "no ball, no infection")
	check(int(hostile.get("blocked")) == 0, "no wall ever spent a shield")


# ----------------------------------------------------------------- player --

func _test_player() -> void:
	var arena: Node = await new_arena()
	if not require(arena != null, "the player arena composed"):
		return
	var hostile := hostile_of(arena)
	var hero: Node3D = arena.player
	await physics(2)
	# The rounded capsule top against the REAL player (pool geometry).
	check(is_equal_approx(float(hostile.get("player_radius")), 0.45) and is_equal_approx(float(hostile.get("player_height")), 1.8)
		and is_equal_approx(float(hostile.get("player_center_offset")), 0.9), "the pool reads the real player capsule")
	var feet := hero.global_position
	var top := float(hostile.call("player_toi", feet + Vector3(0.6, 4.0, 0), feet + Vector3(0.6, 0.0, 0), SPIT_RADIUS))
	var expected := 1.35 + sqrt(CAPSULE_REACH * CAPSULE_REACH - 0.36)
	check(top >= 0.0 and absf((4.0 - 4.0 * top) - expected) < 0.002,
		"a ball dropping 0.6 m beside the axis meets the ROUND top at %.3f m (no cylinder corner at 2.02 m)" % (4.0 - 4.0 * top))
	check(float(hostile.call("player_toi", feet + Vector3(0.7, 4.0, 0), feet + Vector3(0.7, 0.0, 0), SPIT_RADIUS)) < 0.0,
		"0.7 m beside the axis it falls past")
	var direction := clear_direction(arena, 6.0)
	# Immune: the ball is consumed once, the judge refuses the effect.
	var immune := spawn_bloated(arena, direction * 4.5)
	prime(immune)
	await wait_shots(immune, 1, 1.6)
	await follow(live_spit(hostile), 2.0)
	check(int(hostile.get("player_contacts")) == 1 and int(hostile.get("judged_accepted")) == 0
		and int(arena.combat.get("hostile_judged")) == 1, "immune: one contact, one judge call, refused")
	check(live_spit(hostile) == null and not bool(arena.run_state.infected), "the ball is gone; no infection")
	# Accepted: the existing infection judge infects.
	reset_area(arena)
	await physics(2)
	arena.run_state.immunity_remaining = 0.0
	arena.run_state.cures = 0
	var hits_before := int(arena.run_state.hits_taken)
	var biter := spawn_bloated(arena, direction * 4.5)
	prime(biter)
	await wait_shots(biter, 1, 1.6)
	await follow(live_spit(hostile), 2.0)
	check(int(hostile.get("judged_accepted")) == 1 and bool(arena.run_state.infected), "an accepted hit infects through the judge")
	check(int(arena.run_state.hits_taken) == hits_before + 1 and int(hostile.get("player_contacts")) == 2, "exactly one hit registered")
	check(float(arena.run_state.immunity_remaining) > 0.0, "the existing judge granted its post-hit immunity")
	# Cures first (a new arena: a clean, uninfected run with one cure).
	var cured: Node = await new_arena()
	var cured_hostile := hostile_of(cured)
	cured.run_state.immunity_remaining = 0.0
	cured.run_state.cures = 1
	var used_before := int(cured.run_state.cures_used)
	var curer := spawn_bloated(cured, clear_direction(cured, 6.0) * 4.5)
	prime(curer)
	await wait_shots(curer, 1, 1.6)
	await follow(live_spit(cured_hostile), 2.0)
	check(int(cured_hostile.get("player_contacts")) == 1 and int(cured.run_state.cures_used) == used_before + 1
		and not bool(cured.run_state.infected), "a carried cure is used first; no infection")
	check(int(cured_hostile.get("blocked")) == 0 and int(cured_hostile.get("expired")) == 0, "no block, no expiry")
	check(int(cured.combat.get("hostile_judged")) == int(cured_hostile.get("player_contacts")), "every contact reached the judge exactly once")


# ---------------------------------------------------------------- budgets --

func _test_budgets() -> void:
	var arena: Node = await new_arena()
	if not require(arena != null, "the budgets arena composed"):
		return
	var hostile := hostile_of(arena)
	var used: Array[Vector3] = []
	var crowd: Array[Node3D] = []
	for index in range(6):
		var direction := clear_direction(arena, 6.0, used)
		used.append(direction)
		var bloated := spawn_bloated(arena, direction * (4.0 + 0.3 * float(index)))
		if bloated != null:
			prime(bloated)
			crowd.append(bloated)
	check(crowd.size() == 6, "six Bloateds wait to spit")
	var max_seen := 0
	for index in range(steps(2.5)):
		max_seen = maxi(max_seen, int(hostile.call("warning_count")))
		await physics_frame
	check(max_seen <= 2 and int(hostile.get("max_warnings")) <= 2, "never more than TWO warnings at once (%d)" % max_seen)
	check(int(hostile.get("warnings_refused")) >= 1, "the others were refused (%d)" % int(hostile.get("warnings_refused")))
	var retry_ok := true
	for bloated in crowd:
		retry_ok = retry_ok and int(bloated.get("spit_refusals")) <= int(ceilf(2.5 / 0.5)) + 1
	check(retry_ok, "a refused Bloated retries at most every 0.5 s")
	check(int(hostile.get("max_active")) <= HostileScript.MAX_PROJECTILES and int(hostile.get("launched")) >= 2,
		"shots happened within the 12-ball pool (%d launched)" % int(hostile.get("launched")))
	var shots_total := 0
	var warnings_total := 0
	for bloated in crowd:
		shots_total += int(bloated.get("spit_shots"))
		warnings_total += int(bloated.get("spit_warnings"))
	check(shots_total == int(hostile.get("launched")) and warnings_total == int(hostile.get("warnings_granted")),
		"every shot had its own granted warning")
	# The 7 s cooldown of one Bloated.
	var first: Node3D = null
	for bloated in crowd:
		if int(bloated.get("spit_shots")) >= 1 and first == null:
			first = bloated
	check(first != null, "a Bloated has fired")
	if first != null:
		for bloated in crowd:
			if bloated != first:
				bloated.queue_free()
		var warnings_now := int(first.get("spit_warnings"))
		var cooldown_now := float(first.get("spit_cooldown"))
		await physics(steps(maxf(cooldown_now - 0.3, 0.0)))
		check(int(first.get("spit_warnings")) == warnings_now, "no new warning during the 7 s cooldown")
		check(await wait_state(first, STATE_WARNING, 1.0), "the next warning follows when the cooldown is over")
		check(int(first.get("spit_sound_requests")) == int(first.get("spit_warnings")) + int(first.get("spit_shots")),
			"one warning cue per warning, one fire cue per shot (%d cues)" % int(first.get("spit_sound_requests")))
	# Twelve live balls at most, even with many holders (pool-level).
	reset_area(arena)
	await physics(2)
	var hero: Node3D = arena.player
	var lane := clear_direction(arena, 9.0)
	var holders: Array[Node3D] = []
	for index in range(13):
		var holder: Node3D = Holder.new()
		arena.add_child(holder)
		holder.global_position = hero.global_position + lane * 1.0 + Vector3(0, 0, 0.01 * float(index))
		holders.append(holder)
	await physics(1)
	var spec: Resource = (load(BLOATED) as EnemyDefinition).spit_attack.call("sanitized")
	var launched := 0
	for holder in holders:
		var body := holder.global_position + Vector3.UP * 0.9
		if bool(hostile.call("try_begin_warning", holder)) and bool(hostile.call("launch", holder, body, body + lane * 1.02,
				hero.global_position + lane * 9.5, spec)):
			launched += 1
	check(launched == 12 and int(hostile.call("active_count")) == 12, "twelve balls at once, the thirteenth refused (%d)" % launched)
	await physics(steps(2.0))
	check(int(hostile.call("active_count")) == 0 and int(hostile.get("max_shape_casts_in_step")) <= 12 * SpitScript.MOTION_PIECES + 3,
		"all landed; bounded world casts per step (%d)" % int(hostile.get("max_shape_casts_in_step")))
	for holder in holders:
		holder.queue_free()


# -------------------------------------------------------------- lifecycle --

func _test_lifecycle() -> void:
	var arena: Node = await new_arena()
	if not require(arena != null, "the lifecycle arena composed"):
		return
	var hostile := hostile_of(arena)
	var direction := clear_direction(arena, 6.0)
	# Death during the warning.
	var doomed := spawn_bloated(arena, direction * 5.0)
	prime(doomed)
	if not require(await wait_state(doomed, STATE_WARNING, 0.5), "the warning starts"):
		return
	var launched_before := int(hostile.get("launched"))
	doomed.call("take_hit", 1.0e9)
	check(bool(doomed.get("is_dead")) and not bool(doomed.call("is_spit_warning_visible")) and int(doomed.get("spit_state")) == STATE_READY
		and not bool(hostile.call("holds_warning", doomed)), "a real death ends the warning AT ONCE (slot released, marker gone)")
	await physics(steps(1.2))
	check(int(hostile.get("launched")) == launched_before, "a dead Bloated never fires later")
	# A thrown ball outlives its Bloated.
	reset_area(arena)
	await physics(2)
	var thrower := spawn_bloated(arena, direction * 6.0)
	prime(thrower)
	await wait_shots(thrower, 1, 1.6)
	var orphan := live_spit(hostile)
	await physics(3)
	thrower.call("take_hit", 1.0e9)
	await physics(2)
	check(orphan != null and orphan.active, "the ball keeps flying after its Bloated died")
	await follow(orphan, 2.0)
	check(orphan != null and not orphan.active and StringName(last_outcome(hostile).get("outcome", &"")) == &"player",
		"and ends normally")
	# Pause freezes warning and flight; no catch-up.
	reset_area(arena)
	await physics(2)
	var pauser := spawn_bloated(arena, direction * 6.0)
	prime(pauser)
	await wait_shots(pauser, 1, 1.6)
	var paused_spit := live_spit(hostile)
	var other := spawn_bloated(arena, clear_direction(arena, 6.0, [direction]) * 5.0)
	prime(other)
	await wait_state(other, STATE_WARNING, 0.5)
	arena.toggle_pause()
	var frozen_records := str(hostile.call("projectile_records"))
	var frozen_warning := float(other.get("spit_warning_left"))
	var frozen_steps := int(hostile.get("steps"))
	await physics(30)
	check(str(hostile.call("projectile_records")) == frozen_records and int(hostile.get("steps")) == frozen_steps,
		"pause freezes the ball in flight")
	check(float(other.get("spit_warning_left")) == frozen_warning and bool(other.call("is_spit_warning_visible")),
		"pause freezes the warning (still shown, no time passes)")
	var age_before := paused_spit.age if paused_spit != null else 0.0
	arena.toggle_pause()
	disarm(arena)
	await physics(1)
	check(paused_spit != null and paused_spit.age - age_before <= HostileScript.MAX_STEP + 0.0001, "no catch-up after the pause")
	# Travel (the AREA_TRAVEL entry call): warning and ball go AT ONCE.
	var cancelled_before := int(hostile.get("warnings_cancelled"))
	check(int(other.get("spit_state")) == STATE_WARNING or int(other.get("spit_shots")) >= 1, "a warning or a fresh shot is live")
	if int(other.get("spit_state")) != STATE_WARNING:
		prime(other)
		await wait_state(other, STATE_WARNING, 0.5)
	arena.combat.cancel_hostile_for_travel()
	check(int(other.get("spit_state")) == STATE_READY and not bool(other.call("is_spit_warning_visible"))
		and int(hostile.get("warnings_cancelled")) == cancelled_before + 1, "travel cancels the warning in the SAME call")
	check(int(hostile.call("active_count")) == 0 and (hostile.call("visible_nodes") as Array).is_empty()
		and int(hostile.call("visible_puffs")) == 0, "and removes every ball and puff")
	check(float(other.get("spit_cooldown")) > 6.5, "the cancelled Bloated starts its cooldown")
	# The real travel path: nothing flies or shows during AREA_TRAVEL.
	reset_area(arena)
	await physics(2)
	var traveller := spawn_bloated(arena, direction * 6.0)
	prime(traveller)
	await wait_shots(traveller, 1, 1.6)
	arena.travel.debug_enabled = true
	check(bool(arena.travel.debug_travel_now(true)), "travel starts")
	var travel_frames := 0
	var live_during := 0
	for index in range(240):
		if int(arena.flow.state) == RunFlow.State.AREA_TRAVEL:
			travel_frames += 1
			live_during += int(hostile.call("active_count")) + (hostile.call("visible_nodes") as Array).size()
		elif travel_frames > 0 and arena.flow.is_playing():
			break
		await process_frame
	check(travel_frames > 0 and live_during == 0, "nothing flies or shows during AREA_TRAVEL")
	check(not bool(hostile.get("closed")) and int(hostile.get("travel_clears")) >= 2, "the pool stays usable after travel")
	# RESULT: warning + ball end AT ONCE; nothing hits afterwards.
	disarm(arena)
	arena.director.spawning_enabled = false
	arena.combat.clear_transient_actors(null)
	await physics(2)
	var late := spawn_bloated(arena, clear_direction(arena, 6.0) * 6.0)
	prime(late)
	await wait_shots(late, 1, 1.6)
	var late_two := spawn_bloated(arena, clear_direction(arena, 6.0, [clear_direction(arena, 6.0)]) * 5.0)
	prime(late_two)
	await wait_state(late_two, STATE_WARNING, 0.5)
	var contacts_before := int(hostile.get("player_contacts"))
	arena.finish_run(false, &"hit")
	check(bool(hostile.get("closed")) and int(hostile.call("active_count")) == 0, "RESULT closes the pool and removes the ball AT ONCE")
	check(int(late_two.get("spit_state")) == STATE_READY and not bool(late_two.call("is_spit_warning_visible")),
		"RESULT ends the running warning AT ONCE")
	await frames(6)
	await physics(30)
	check(int(arena.flow_state) == FLOW_RESULT and int(hostile.get("player_contacts")) == contacts_before
		and int(late_two.get("spit_shots")) == 0, "no hidden shot or hit after RESULT")
	check((hostile.call("visible_nodes") as Array).is_empty() and int(hostile.call("visible_puffs")) == 0, "nothing shows under the result")
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(8)
	check(_count_named(root, "HostileProjectiles") == 0, "no hostile pool survives at the Title")


func _count_named(node: Node, wanted: String) -> int:
	var count := 1 if node.name == wanted else 0
	for child in node.get_children():
		count += _count_named(child, wanted)
	return count
