extends SceneTree

# ---------------------------------------------------------------------------
# PROJECTILE FOUNDATION (package 3c + the user's ballistic spit extension,
# docs/ARCHITECTURE.md "Projectile foundation"). Headless, NO arena: pure
# kernel maths, the real HostileProjectiles pool and SpitProjectile nodes
# stepped by hand in an isolated corner of the root world (real Jolt bodies,
# no floor unless a section adds one), real bullets and the Scrap Guardians
# interceptor on a bare actor. Worker-written; the coordinator imports and
# executes it.
#
#   context   AttackContext: frozen at creation, unique flight ids, only
#             ENEMY + interceptable may be intercepted, writes of DIFFERENT
#             values refused (captured identity unchanged)
#   kernel    segment / cap / earlier, sphere TOI, the CAPSULE TOI (side,
#             rounded top at several lateral offsets, bottom cap, moving
#             capsule, start inside, misses, bad input)
#   lob       solve_lob at 3 / 5 / 7 m: time = d / 6, rise = 6 tan 35,
#             landing exactly on the target, apex, positive start vy and
#             negative landing vy, a LIGHT arc; speed / angle variants change
#             the flight itself; every invalid start; SpitAttack sanitizing
#             and the shipped bloated.tres numbers
#   flight    a real pooled spit: 4 motion pieces per step, every committed
#             position equals the frozen lob (glob / shadow on it), rising
#             then falling, lands on the target as GROUND with one puff,
#             no homing, the snapshot survives a resource change, data
#             variants fly differently; budgets 2 warnings / 12 spits;
#             travel / close cancel holders AT ONCE; refusals
#   world     the WORLD sphere sweep: a grazing edge a centre ray misses,
#             start overlap, a blocked body -> spawn line, a high wall stops
#             a flight, a low wall is flown over, a real floor is the ground
#   straight  bullets keep ONE straight piece (bit-exact segment), their
#             PLAYER context, a real target hit with the PROJECTILE kind, a
#             wall stop, the lifetime end; spit / bullet share the parent;
#             the Sentinel effect composes the same kernel; the REAL
#             Sentinel producer gives every shot its own frozen context
#             (owner id, tick id, distinct flight ids for simultaneous rank
#             III shots and a reused slot, PASSIVE hits, kept across a rank
#             change, retired on hit / close)
#   (flight also proves the drawn glob = 2 x the FROZEN radius, incl. a
#    0.35 m radius variant on the shared texture)
#   slices    the interceptor judges a piece on ITS time slice of the shield
#             motion (never the whole step per piece); atomic claims
#
# Summary: "PROJECTILE FOUNDATION checks=N failures=M sections=K/7"; exit 1
# on any failure or an incomplete section.
# Run: <godot_console.exe> --headless --path . --audio-driver Dummy \
#          --script res://tests/regression/projectile_foundation.gd
# ---------------------------------------------------------------------------

const Kernel := preload("res://scripts/combat/projectile_kernel.gd")
const AttackContext := preload("res://scripts/combat/attack_context.gd")
const SpitAttackScript := preload("res://scripts/definitions/spit_attack.gd")
const HostileScript := preload("res://scripts/combat/hostile_projectiles.gd")
const SpitScript := preload("res://scripts/combat/spit_projectile.gd")
const ParentScript := preload("res://scripts/combat/projectile_attack_3d.gd")
const Holder := preload("res://tests/fixtures/spit_holder.gd")
const Target := preload("res://tests/fixtures/projectile_target.gd")
const ScrapEffect := preload("res://scripts/passives/scrap_guardians_effect.gd")
const ScrapRules := preload("res://scripts/passives/scrap_guardians_rules.gd")
const DamageSource := preload("res://scripts/combat/damage_source.gd")
const BULLET_SCENE := "res://scenes/combat/bullet.tscn"
const BLOATED := "res://data/enemies/bloated.tres"
const SENTINEL_EFFECT := "res://scripts/passives/sentinel_revolvers_effect.gd"
const SECTION_MINIMUMS := {"context": 10, "kernel": 22, "lob": 34, "flight": 34, "world": 12, "straight": 20, "slices": 12}
const STEP := 1.0 / 60.0
const SPIT_RADIUS := 0.22
const TAN35 := 0.7002075382097097

var checks := 0
var failures := 0
var section := ""
var section_counts := {}
var sections_complete := 0
var judge_calls: int = 0
var _cleanup: Array[Node] = []


func check(value: bool, label: String) -> void:
	checks += 1
	section_counts[section] = int(section_counts.get(section, 0)) + 1
	if not value:
		failures += 1
		print("FAIL: [", section, "] ", label)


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
	var gl := root.get_node("GameLocale")
	var ga := root.get_node("GameAudio")
	gl.call("begin_debug_lease")
	ga.set("debug_persistence_leases", int(ga.get("debug_persistence_leases")) + 1)
	begin_section("context")
	_test_context()
	end_section()
	begin_section("kernel")
	_test_kernel()
	end_section()
	begin_section("lob")
	_test_lob()
	end_section()
	begin_section("flight")
	await _test_flight()
	end_section()
	begin_section("world")
	await _test_world()
	end_section()
	begin_section("straight")
	await _test_straight()
	end_section()
	begin_section("slices")
	_test_slices()
	end_section()
	for node in _cleanup:
		if is_instance_valid(node):
			node.queue_free()
	await process_frame
	await process_frame
	ga.call("stop_all_sfx")
	ga.set("debug_persistence_leases", maxi(0, int(ga.get("debug_persistence_leases")) - 1))
	gl.call("end_debug_lease")
	print("PROJECTILE FOUNDATION checks=%d failures=%d sections=%d/%d" % [checks, failures, sections_complete,
		SECTION_MINIMUMS.size()])
	quit(0 if failures == 0 and sections_complete == SECTION_MINIMUMS.size() else 1)


# ---------------------------------------------------------------- helpers --

func keep(node: Node) -> Node:
	root.add_child(node)
	_cleanup.append(node)
	return node


func make_spec(speed: float = 6.0, angle: float = 35.0) -> Resource:
	var raw: Resource = SpitAttackScript.new()
	raw.set(&"speed", speed)
	raw.set(&"launch_angle_degrees", angle)
	return raw.call(&"sanitized")


# STEP 7 CHANGED CONTRACT (Changed-Contracts-DE.md, "Fix08"): a bare
# SpitAttack.new() is NEUTRAL (0 HP, no infection; spit_attack.gd header
# "PLAYER HIT PROFILE"). The old flight test got an implicit infectious launch
# from it. The positive ENEMY / infects / interceptable flight now uses an
# EXPLICIT authored profile, the same values as the shipped bloated.tres
# Spit_attack (10 HP, infects, interceptable, attack_key bloated_spit).
# make_spec() and the script defaults stay neutral; kinematics are unchanged.
func make_profiled_spec(speed: float = 6.0, angle: float = 35.0) -> Resource:
	var authored: Resource = SpitAttackScript.new()
	authored.set(&"speed", speed)
	authored.set(&"launch_angle_degrees", angle)
	authored.set(&"hp_damage", 10.0)
	authored.set(&"infects", true)
	authored.set(&"interceptable", true)
	authored.set(&"attack_key", &"bloated_spit")
	return authored.call(&"sanitized")


func _judge(_source: Node3D) -> bool:
	judge_calls += 1
	return false


func add_box(center: Vector3, size: Vector3) -> StaticBody3D:
	var body := StaticBody3D.new()
	body.name = "FoundationBox"
	body.collision_layer = 1
	body.collision_mask = 0
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = size
	shape.shape = box
	body.add_child(shape)
	keep(body)
	body.global_position = center
	return body


func new_pool(actor_at: Vector3) -> Array:
	# [pool, actor, flow]: a real pool on a bare actor (default capsule).
	var flow := RunFlow.new()
	var actor := keep(Node3D.new()) as Node3D
	actor.global_position = actor_at
	var pool := keep(HostileScript.new())
	pool.call(&"setup", flow, actor, _judge)
	return [pool, actor, flow]


func last_outcome(pool: Node) -> Dictionary:
	var entries: Array = pool.get(&"outcome_log")
	return entries[entries.size() - 1] if not entries.is_empty() else {}


func fly_until_done(pool: Node, spit: Node3D, max_steps: int) -> int:
	var count := 0
	while bool(spit.get(&"active")) and count < max_steps:
		pool.call(&"advance", STEP)
		count += 1
	return count


# ---------------------------------------------------------------- context --

func _test_context() -> void:
	var enemy := AttackContext.new(AttackContext.TEAM_ENEMY, 77, 3, DamageSource.NONE, true, true)
	var friendly := AttackContext.new(AttackContext.TEAM_PLAYER, 5, 9, DamageSource.PROJECTILE, false, false)
	check(enemy.frozen and friendly.frozen, "contexts are frozen at creation")
	check(friendly.flight_id > enemy.flight_id and enemy.flight_id > 0, "flight ids grow, never 0")
	check(enemy.may_be_intercepted() and not friendly.may_be_intercepted(), "only the ENEMY interceptable flight may be intercepted")
	check(not AttackContext.new(AttackContext.TEAM_ENEMY, 1, 0, DamageSource.NONE, true, false).may_be_intercepted(),
		"an enemy flight that is not interceptable is never a shield target")
	check(not AttackContext.new(AttackContext.TEAM_PLAYER, 1, 0, DamageSource.PROJECTILE, false, true).may_be_intercepted(),
		"a friendly flight is never a shield target, whatever its flag")
	# Capture the legitimate frozen identity, then try to overwrite it with
	# DIFFERENT values: every field must keep its captured value.
	var old_team := enemy.team
	var old_infects := enemy.infects
	var old_flight := enemy.flight_id
	var old_source := enemy.source_id
	enemy.team = AttackContext.TEAM_PLAYER
	enemy.infects = false
	enemy.flight_id = old_flight + 1000
	enemy.frozen = false
	check(old_team == AttackContext.TEAM_ENEMY and old_infects and enemy.team == old_team and enemy.infects == old_infects
		and enemy.flight_id == old_flight and enemy.source_id == old_source and enemy.frozen,
		"every later write is refused (flight id stays %d); frozen never thaws" % old_flight)
	check(enemy.writes_refused == 4, "four refused writes counted (%d)" % enemy.writes_refused)
	check(enemy.is_enemy() and friendly.is_friendly() and not enemy.is_friendly(), "team helpers")
	var described := enemy.describe()
	check(int(described.source_id) == 77 and int(described.attack_id) == 3 and bool(described.interceptable)
		and int(described.damage_kind) == DamageSource.NONE, "describe() states the frozen fields")
	var ids := {}
	for index in range(64):
		ids[AttackContext.new().flight_id] = true
	check(ids.size() == 64, "64 contexts: 64 distinct flight ids (never reused)")


# ----------------------------------------------------------------- kernel --

func _test_kernel() -> void:
	check(is_equal_approx(Kernel.segment_length(6.0, STEP, 1.0, 9.0), 0.1), "segment = speed x step")
	check(is_equal_approx(Kernel.segment_length(6.0, STEP, 0.005, 9.0), 0.03), "segment = speed x the life left")
	check(is_equal_approx(Kernel.segment_length(6.0, STEP, 1.0, 0.04), 0.04) and Kernel.segment_length(6.0, STEP, -1.0, 9.0) == 0.0,
		"segment capped by distance, never negative")
	var from := Vector3(1.25, 0.9, -3.5)
	var to := from + Vector3(0.3, 0.0, 0.1)
	check(Kernel.cap_segment(from, to, 5.0) == to and Kernel.cap_segment(from, to, INF) == to, "an uncapped segment is bit-exact")
	check(is_equal_approx(from.distance_to(Kernel.cap_segment(from, to, 0.1)), 0.1), "a capped segment has the distance left")
	check(Kernel.earlier(0.2, -1.0) and not Kernel.earlier(-1.0, 0.2) and Kernel.earlier(0.2, 0.3) and not Kernel.earlier(0.3, 0.3),
		"earlier(): NO_HIT is never earlier; ties are not earlier")
	# Sphere TOI (shields).
	check(is_equal_approx(Kernel.sweep_sphere_toi(Vector3(-2, 0, 0), Vector3(2, 0, 0), Vector3.ZERO, Vector3.ZERO, 0.5), 0.375),
		"sphere: head-on contact at t = 0.375")
	check(Kernel.sweep_sphere_toi(Vector3(0.1, 0, 0), Vector3(2, 0, 0), Vector3.ZERO, Vector3.ZERO, 0.5) == 0.0,
		"sphere: starting inside is t = 0")
	check(Kernel.sweep_sphere_toi(Vector3(-2, 1, 0), Vector3(2, 1, 0), Vector3.ZERO, Vector3.ZERO, 0.5) == Kernel.NO_HIT,
		"sphere: a pass 1 m away misses")
	check(is_equal_approx(Kernel.sweep_sphere_toi(Vector3(1.5, 0, 0), Vector3(1.5, 0, 0), Vector3.ZERO, Vector3(2, 0, 0), 0.5), 0.5),
		"sphere: a MOVING sphere reaches a resting point (relative sweep)")
	# Capsule TOI: the player's real capsule (0.45 m radius, 1.8 m, centre 0.9)
	# plus the 0.22 m ball: axis 0.45 .. 1.35, combined radius 0.67.
	var low := 0.45
	var high := 1.35
	var reach := 0.45 + SPIT_RADIUS
	var still := Vector3.ZERO
	var side := Kernel.sweep_capsule_toi(Vector3(-3, 0.9, 0), Vector3(3, 0.9, 0), still, still, low, high, reach)
	check(absf(side - (3.0 - reach) / 6.0) < 0.0001, "capsule side contact at x = -0.67 (t %.4f)" % side)
	var centre := Kernel.sweep_capsule_toi(Vector3(0, 4, 0), Vector3(0, 0, 0), still, still, low, high, reach)
	check(absf(centre - (4.0 - (high + reach)) / 4.0) < 0.0001, "a ball falling on the head touches at 2.02 m")
	for lateral: float in [0.3, 0.6, 0.66]:
		var t := Kernel.sweep_capsule_toi(Vector3(lateral, 4, 0), Vector3(lateral, 0, 0), still, still, low, high, reach)
		var contact_y := 4.0 - 4.0 * t
		var expected_y := high + sqrt(reach * reach - lateral * lateral)
		check(t >= 0.0 and absf(contact_y - expected_y) < 0.001,
			"ROUNDED top at %.2f m beside the axis: contact %.3f m (sphere cap %.3f m, a flat cylinder would say 2.02 m)"
			% [lateral, contact_y, expected_y])
	check(Kernel.sweep_capsule_toi(Vector3(0.7, 4, 0), Vector3(0.7, 0, 0), still, still, low, high, reach) == Kernel.NO_HIT,
		"0.7 m beside the axis a falling ball misses")
	var bottom := Kernel.sweep_capsule_toi(Vector3(0.6, -4, 0), Vector3(0.6, 1, 0), still, still, low, high, reach)
	check(absf((-4.0 + 5.0 * bottom) - (low - sqrt(reach * reach - 0.36))) < 0.001, "the rounded BOTTOM cap counts too")
	check(Kernel.sweep_capsule_toi(Vector3(0.2, 1.0, 0.1), Vector3(3, 1, 0), still, still, low, high, reach) == 0.0,
		"starting inside the capsule is t = 0")
	var moving := Kernel.sweep_capsule_toi(Vector3(1.5, 0.9, 0), Vector3(1.5, 0.9, 0), Vector3.ZERO, Vector3(2, 0, 0), low, high, reach)
	check(absf(moving - (1.5 - reach) / 2.0) < 0.0001, "a MOVING capsule reaches a resting ball (t %.4f)" % moving)
	check(Kernel.sweep_capsule_toi(Vector3(-3, 2.5, 0), Vector3(3, 2.5, 0), still, still, low, high, reach) == Kernel.NO_HIT,
		"a pass above the head misses")
	check(Kernel.sweep_capsule_toi(Vector3(-3, 0.9, 0), Vector3(3, 0.9, 0), still, still, low, high, 0.0) == Kernel.NO_HIT
		and Kernel.sweep_capsule_toi(Vector3(NAN, 0, 0), Vector3(3, 0.9, 0), still, still, low, high, reach) == Kernel.NO_HIT,
		"zero radius / non-finite input never hits")
	check(is_equal_approx(Kernel.fraction_along(Vector3.ZERO, Vector3(4, 0, 0), Vector3(1, 0, 0)), 0.25)
		and Kernel.lerp_point(Vector3.ZERO, Vector3(4, 0, 0), 2.0) == Vector3(4, 0, 0), "fraction / lerp helpers clamp")


# -------------------------------------------------------------------- lob --

func _test_lob() -> void:
	var start := Vector3(0.0, 0.9, 0.0)
	for distance: float in [3.0, 5.0, 7.0]:
		var target := Vector3(distance, SPIT_RADIUS, 0.0)
		var lob := Kernel.solve_lob(start, target, 6.0, 35.0, 1.5, 9.0)
		var label := "%.0f m" % distance
		check(not lob.is_empty(), "%s: a valid lob" % label)
		if lob.is_empty():
			continue
		var time := float(lob.time)
		var rise := float(lob.rise)
		var gravity := float(lob.gravity)
		check(absf(time - distance / 6.0) < 0.00001, "%s: flight time = flat distance / 6 m/s (%.3f s)" % [label, time])
		check(absf(rise - 6.0 * TAN35) < 0.0001, "%s: start vy = 6 x tan 35 = %.3f m/s (POSITIVE)" % [label, rise])
		check(absf(gravity - 2.0 * (0.9 - SPIT_RADIUS + rise * time) / (time * time)) < 0.0001 and gravity > 0.0,
			"%s: derived gravity %.2f m/s2" % [label, gravity])
		var landing := Kernel.lob_point(start, lob.heading, 6.0, rise, gravity, time)
		check(landing.distance_to(target) < 0.0005, "%s: the arc lands exactly on the target (%s)" % [label, landing])
		check(float(lob.apex_time) > 0.0 and float(lob.apex_time) < time and float(lob.apex_height) > start.y + 0.15,
			"%s: a visible apex %.2f m at %.2f s" % [label, float(lob.apex_height), float(lob.apex_time)])
		check(float(lob.apex_height) - start.y < 1.5, "%s: a LIGHT arc, not artillery (+%.2f m)" % [label, float(lob.apex_height) - start.y])
		check(Kernel.lob_velocity(lob.heading, 6.0, rise, gravity, 0.0).y > 0.0 and float(lob.landing_vy) < 0.0
			and Kernel.lob_velocity(lob.heading, 6.0, rise, gravity, time).y < 0.0,
			"%s: rises first (vy %.2f), lands falling (vy %.2f)" % [label, rise, float(lob.landing_vy)])
		check((lob.heading as Vector3).is_equal_approx(Vector3.RIGHT), "%s: the flat heading points at the target" % label)
	# Data variants change the FLIGHT (not only a picture).
	var base := Kernel.solve_lob(start, Vector3(5, SPIT_RADIUS, 0), 6.0, 35.0, 1.5, 9.0)
	var fast := Kernel.solve_lob(start, Vector3(5, SPIT_RADIUS, 0), 9.0, 35.0, 1.5, 9.0)
	var flat := Kernel.solve_lob(start, Vector3(5, SPIT_RADIUS, 0), 6.0, 20.0, 1.5, 9.0)
	check(not fast.is_empty() and float(fast.time) < float(base.time) - 0.2, "9 m/s: a shorter flight (%.3f s)" % float(fast.time))
	check(not flat.is_empty() and float(flat.apex_height) < float(base.apex_height) - 0.1, "20 deg: a lower apex (%.2f m)"
		% float(flat.apex_height))
	var at_base := Kernel.lob_point(start, base.heading, 6.0, base.rise, base.gravity, 0.3)
	var at_flat := Kernel.lob_point(start, flat.heading, 6.0, flat.rise, flat.gravity, 0.3)
	check(at_base.distance_to(at_flat) > 0.1, "the same moment of two angles is a different world position")
	# Invalid starts.
	check(Kernel.solve_lob(start, Vector3(5, 0.22, 0), 6.0, 4.9, 1.5, 9.0).is_empty()
		and Kernel.solve_lob(start, Vector3(5, 0.22, 0), 6.0, 61.0, 1.5, 9.0).is_empty(), "angles outside 5 .. 60 deg are refused")
	check(Kernel.solve_lob(start, Vector3(5, 0.22, 0), 0.0, 35.0, 1.5, 9.0).is_empty()
		and Kernel.solve_lob(start, Vector3(5, 0.22, 0), NAN, 35.0, 1.5, 9.0).is_empty(), "no / NaN speed refused")
	check(Kernel.solve_lob(Vector3(NAN, 0, 0), Vector3(5, 0.22, 0), 6.0, 35.0, 1.5, 9.0).is_empty()
		and Kernel.solve_lob(start, Vector3(INF, 0.22, 0), 6.0, 35.0, 1.5, 9.0).is_empty(), "non-finite points refused")
	check(Kernel.solve_lob(start, Vector3(9.5, 0.22, 0), 6.0, 35.0, 1.5, 9.0).is_empty(), "beyond 9 m flat refused")
	check(not Kernel.solve_lob(start, Vector3(8.99, 0.22, 0), 6.0, 35.0, 1.5, 9.0).is_empty(), "8.99 m (1.498 s) is still valid")
	check(Kernel.solve_lob(start, Vector3(5, 0.22, 0), 2.0, 35.0, 1.5, 9.0).is_empty(), "a 2.5 s flight is refused (max 1.5 s)")
	check(Kernel.solve_lob(start, Vector3(0.2, 0.22, 0), 6.0, 35.0, 1.5, 9.0).is_empty(), "a target under the mouth is refused")
	check(Kernel.solve_lob(start, Vector3(0.5, 0.22, 0), 20.0, 60.0, 1.5, 9.0).is_empty(), "an absurd gravity is refused")
	var uphill := Kernel.solve_lob(start, Vector3(5, 1.22, 0), 6.0, 35.0, 1.5, 9.0)
	check(not uphill.is_empty() and float(uphill.landing_vy) < 0.0, "a target 1 m higher still lands from above")
	# SpitAttack data (sanitized copy) and the shipped Bloated numbers.
	var wild: Resource = SpitAttackScript.new()
	wild.set(&"launch_angle_degrees", 90.0)
	wild.set(&"speed", NAN)
	var clean: Resource = wild.call(&"sanitized")
	check(float(clean.get(&"launch_angle_degrees")) == 60.0 and float(clean.get(&"speed")) == 6.0, "sanitized: 90 deg -> 60, NaN speed -> 6")
	wild.set(&"launch_angle_degrees", NAN)
	check(float((wild.call(&"sanitized") as Resource).get(&"launch_angle_degrees")) == 35.0, "sanitized: NaN angle -> 35")
	check(float(wild.get(&"launch_angle_degrees")) != 35.0 or is_nan(float(wild.get(&"launch_angle_degrees"))),
		"sanitized() never writes the source resource")
	var bloated := load(BLOATED) as EnemyDefinition
	var shipped: Resource = bloated.spit_attack if bloated != null else null
	check(shipped != null and float(shipped.get(&"speed")) == 6.0 and float(shipped.get(&"launch_angle_degrees")) == 35.0
		and float(shipped.get(&"max_distance")) == 9.0 and float(shipped.get(&"lifetime")) == 1.5
		and float(shipped.get(&"radius")) == SPIT_RADIUS, "bloated.tres: 6 m/s horizontal, 35 deg, 9 m, 1.5 s, 0.22 m")
	check(shipped != null and float(shipped.get(&"warning_seconds")) == 0.9 and float(shipped.get(&"cooldown_seconds")) == 7.0,
		"bloated.tres: 0.9 s warning, 7 s cooldown")


# ----------------------------------------------------------------- flight --

func _test_flight() -> void:
	var made := new_pool(Vector3(500, 0, 500))
	var pool: Node = made[0]
	var actor: Node3D = made[1]
	await physics_frame
	await physics_frame
	check((pool.get(&"slots") as Array).size() == 12 and (pool.get(&"puffs") as Array).size() == 6, "12 pooled spits and 6 puffs, made once")
	var nodes_before := pool.get_child_count()
	var base := Vector3(0, 0, -200)
	var holder := keep(Holder.new()) as Node3D
	holder.global_position = base
	check(bool(pool.call(&"try_begin_warning", holder)) and int(pool.call(&"warning_count")) == 1, "a warning slot is granted")
	# STEP 7 CHANGED CONTRACT ("Fix08"): explicit authored profile, see
	# make_profiled_spec(). Same 6 m/s / 35 deg kinematics as make_spec().
	var spec := make_profiled_spec()
	var spawn_point := base + Vector3(1.02, 0.9, 0)
	var ground := base + Vector3(6.0, 0, 0)
	check(bool(pool.call(&"launch", holder, base + Vector3(0, 0.9, 0), spawn_point, ground, spec)), "one lob is launched")
	check(int(pool.call(&"warning_count")) == 0, "the launch released the warning")
	var spit: SpitScript = null
	for node: Node3D in pool.get(&"slots"):
		if bool(node.get(&"active")):
			spit = node as SpitScript
	if spit == null:
		check(false, "REQUIRED: an active spit")
		return
	var attack := spit.context
	check(attack != null and attack.is_enemy() and attack.infects and attack.may_be_intercepted()
		and attack.source_id == holder.get_instance_id() and is_equal_approx(attack.hp_damage, 10.0)
		and attack.hostile_attack_key() == &"bloated_spit",
		"ENEMY, infects, interceptable; only the holder's id (explicit 10 HP bloated_spit profile frozen at launch)")
	check(not spit.is_physics_processing() and spit is ParentScript, "a pool-driven ProjectileAttack3D (no own physics step)")
	check(spit.global_position.is_equal_approx(spawn_point) and absf(spit.lob_time - 4.98 / 6.0) < 0.0001,
		"it starts at the real spawn point; flight time 4.98 m / 6 m/s")
	var expected_target := ground + Vector3.UP * SPIT_RADIUS
	check(spit.lob_target.is_equal_approx(expected_target) and is_equal_approx(spit.ground_y, ground.y),
		"the target is the ground point lifted by the ball radius")
	# SHARED GEOMETRY: the drawn glob spans the frozen physical diameter.
	check(absf(spit.glob_extent() - 2.0 * SPIT_RADIUS) < 0.0001 and is_equal_approx(spit.trail.pixel_size, spit.glob.pixel_size)
		and is_equal_approx(spit.shadow.pixel_size, spit.glob.pixel_size)
		and spit.glob.texture_filter == BaseMaterial3D.TEXTURE_FILTER_NEAREST,
		"the glob is drawn 2 x %.2f m (%.3f m); trail / shadow share its pixel size" % [SPIT_RADIUS, spit.glob_extent()])
	var frozen_extent := spit.glob_extent()
	var frozen_time := spit.lob_time
	var frozen_rise := spit.lob_rise
	var frozen_gravity := spit.lob_gravity
	# A resource change after the launch changes nothing in flight.
	spec.set(&"speed", 2.0)
	spec.set(&"launch_angle_degrees", 60.0)
	spec.set(&"radius", 0.5)
	var on_curve := true
	var glob_on := true
	var shadow_below := true
	var pieces_ok := true
	var first_y := -1.0
	var max_y := spawn_point.y
	var rising_seen := false
	var falling_seen := false
	var steps_flown := 0
	var heading := spit.lob_heading
	var no_homing := true
	while spit.active and steps_flown < 120:
		var pieces_before := int(pool.get(&"pieces_judged"))
		if steps_flown == 10:
			# The player moves near the path: nothing in the flight follows it.
			actor.global_position = base + Vector3(4.0, 0.0, 3.0)
		pool.call(&"advance", STEP)
		steps_flown += 1
		if not spit.active:
			break
		pieces_ok = pieces_ok and int(pool.get(&"pieces_judged")) - pieces_before == SpitScript.MOTION_PIECES
		on_curve = on_curve and spit.global_position.distance_to(spit.point_at(spit.age)) < 0.0005
		glob_on = glob_on and spit.glob.global_position.distance_to(spit.global_position) < 0.0001 and spit.glob.visible
		shadow_below = shadow_below and absf(spit.shadow.global_position.x - spit.global_position.x) < 0.001 \
			and absf(spit.shadow.global_position.z - spit.global_position.z) < 0.001 \
			and absf(spit.shadow.global_position.y - (ground.y + SpitScript.SHADOW_LIFT)) < 0.001
		if first_y < 0.0:
			first_y = spit.global_position.y
		max_y = maxf(max_y, spit.global_position.y)
		var vy := spit.velocity().y
		rising_seen = rising_seen or vy > 0.5
		falling_seen = falling_seen or vy < -0.5
		no_homing = no_homing and spit.lob_heading == heading
	check(pieces_ok, "every step judged exactly %d motion pieces" % SpitScript.MOTION_PIECES)
	check(on_curve, "every committed position IS the frozen lob point (no hidden straight line)")
	check(glob_on and shadow_below, "the glob sits on the ball; the shadow lies on the ground below it")
	check(first_y > spawn_point.y, "the first step goes UP (%.3f > %.3f)" % [first_y, spawn_point.y])
	check(max_y > spawn_point.y + 0.3, "a visible apex (%.2f m above the mouth)" % (max_y - spawn_point.y))
	check(rising_seen and falling_seen, "positive vy while rising, negative vy while falling")
	check(no_homing and spit.lob_time == frozen_time and spit.lob_rise == frozen_rise and spit.lob_gravity == frozen_gravity
		and spit.radius == SPIT_RADIUS, "the frozen lob survived the resource change and the player's move (no homing)")
	check(spit.glob_extent() == frozen_extent, "the drawn size kept the FROZEN radius (the resource now says 0.5 m)")
	var outcome := last_outcome(pool)
	check(not spit.active and StringName(outcome.get("outcome", &"")) == &"ground", "it ended as a GROUND contact")
	check((outcome.get("point", Vector3.INF) as Vector3).distance_to(expected_target) < 0.02, "it landed on the fixed target (%s)"
		% outcome.get("point", Vector3.INF))
	check(absf(float(steps_flown) - ceilf(frozen_time / STEP)) <= 1.0, "flight steps match the flight time (%d)" % steps_flown)
	check(int(pool.get(&"ground_stops")) == 1 and int(pool.get(&"expired")) == 0 and judge_calls == 0,
		"one ground stop, no expiry, no judge call")
	check(int(pool.call(&"visible_puffs")) == 1 and not spit.visible and not spit.glob.visible and not spit.shadow.visible,
		"ONE puff shows; the ball, its trail and shadow are hidden")
	for index in range(20):
		pool.call(&"advance", STEP)
	check(int(pool.call(&"visible_puffs")) == 0, "the puff fades within %.2f s" % HostileScript.PUFF_SECONDS)
	check(pool.get_child_count() == nodes_before, "no node was created per flight, piece or puff")
	# Data variants fly differently (9 m/s, 20 deg) from the same geometry.
	actor.global_position = Vector3(500, 0, 500)
	pool.call(&"try_begin_warning", holder)
	pool.call(&"launch", holder, base + Vector3(0, 0.9, 0), spawn_point, ground, make_spec(9.0, 20.0))
	var variant: SpitScript = null
	for node: Node3D in pool.get(&"slots"):
		if bool(node.get(&"active")):
			variant = node as SpitScript
	check(variant != null and absf(variant.lob_time - 4.98 / 9.0) < 0.0001 and variant.lob_rise < frozen_rise,
		"9 m/s / 20 deg: a shorter, flatter real flight")
	if variant != null:
		var variant_steps := fly_until_done(pool, variant, 120)
		check(absf(float(variant_steps) - ceilf((4.98 / 9.0) / STEP)) <= 1.0 and StringName(last_outcome(pool).outcome) == &"ground",
			"the variant lands on the same target after %d steps" % variant_steps)
	# A RADIUS variant: the same pooled sprite is redrawn at the new frozen
	# diameter (node parameter only; the shared texture stays).
	var wide_raw: Resource = SpitAttackScript.new()
	wide_raw.set(&"radius", 0.35)
	var wide_spec: Resource = wide_raw.call(&"sanitized")
	var shared_texture: Texture2D = spit.glob.texture
	pool.call(&"try_begin_warning", holder)
	pool.call(&"launch", holder, base + Vector3(0, 0.9, 0), spawn_point, ground, wide_spec)
	var wide: SpitScript = null
	for node: Node3D in pool.get(&"slots"):
		if bool(node.get(&"active")):
			wide = node as SpitScript
	check(wide != null and is_equal_approx(wide.radius, 0.35) and absf(wide.glob_extent() - 0.7) < 0.0001
		and wide.glob.texture == shared_texture, "radius 0.35 m: the glob is drawn 0.70 m with the shared texture")
	if wide != null:
		fly_until_done(pool, wide, 120)
		check(absf(wide.glob_extent() - 0.7) < 0.0001 and StringName(last_outcome(pool).outcome) == &"ground",
			"the wide ball keeps its frozen size for its whole flight and lands")
	# Budgets: two warnings, twelve spits, reservations.
	var holders: Array[Node3D] = []
	for index in range(14):
		var extra := keep(Holder.new()) as Node3D
		extra.global_position = base + Vector3(0, 0, 3.0 + float(index))
		holders.append(extra)
	check(bool(pool.call(&"try_begin_warning", holders[0])) and bool(pool.call(&"try_begin_warning", holders[1]))
		and not bool(pool.call(&"try_begin_warning", holders[2])), "at most TWO warnings at once")
	check(bool(pool.call(&"try_begin_warning", holders[0])) and int(pool.call(&"warning_count")) == 2, "asking again while holding is idempotent")
	holders[1].queue_free()
	await process_frame
	check(int(pool.call(&"warning_count")) == 1, "a freed holder never keeps its slot")
	pool.call(&"end_warning", holders[0])
	# The capacity scenario needs a VALID standard specification: `spec` was
	# mutated above (2 m/s, 60 deg, 0.5 m) to prove the frozen lob, and an
	# 8.5 m lob at 2 m/s is correctly refused. A fresh default spec.
	spec = make_spec()
	var launched := 0
	for index in range(2, 14):
		var who := holders[index]
		if bool(pool.call(&"try_begin_warning", who)) and bool(pool.call(&"launch", who, who.global_position + Vector3(0, 0.9, 0),
				who.global_position + Vector3(1.02, 0.9, 0), who.global_position + Vector3(8.5, 0, 0), spec)):
			launched += 1
	check(launched == 12 and int(pool.call(&"active_count")) == 12, "twelve spits fly at once (%d)" % launched)
	check(not bool(pool.call(&"try_begin_warning", holders[0])) and int(pool.get(&"pool_refused")) >= 1,
		"a thirteenth warning is refused (no free spit to reserve)")
	var casts_ok := true
	for index in range(5):
		var casts_before := int(pool.get(&"shape_casts"))
		pool.call(&"advance", STEP)
		casts_ok = casts_ok and int(pool.get(&"shape_casts")) - casts_before <= 12 * SpitScript.MOTION_PIECES
	check(casts_ok and int(pool.get(&"max_shape_casts_in_step")) <= 12 * SpitScript.MOTION_PIECES + 3,
		"at most 12 x 4 world casts per step (%d)" % int(pool.get(&"max_shape_casts_in_step")))
	# Travel cancels holders AT ONCE and drops every spit.
	var first_holder := holders[2] as Node3D
	var second_holder := holders[3] as Node3D
	pool.call(&"clear_for_travel")
	check(int(pool.call(&"active_count")) == 0 and int(pool.call(&"visible_puffs")) == 0, "travel drops every spit and puff")
	first_holder.set(&"cancels", 0)
	second_holder.set(&"cancels", 0)
	check(bool(pool.call(&"try_begin_warning", first_holder)) and bool(pool.call(&"try_begin_warning", second_holder)),
		"the pool stays usable after travel")
	pool.call(&"clear_for_travel")
	check(int(first_holder.get(&"cancels")) == 1 and int(second_holder.get(&"cancels")) == 1
		and int(pool.call(&"warning_count")) == 0, "travel told BOTH warning holders at once (no wait for their tick)")
	# A refused lob (target beyond 9 m) releases the warning and uses no slot.
	pool.call(&"try_begin_warning", first_holder)
	var refused_before := int(pool.get(&"lob_refused"))
	check(not bool(pool.call(&"launch", first_holder, base + Vector3(0, 0.9, 0), spawn_point, base + Vector3(12, 0, 0), spec))
		and int(pool.get(&"lob_refused")) == refused_before + 1 and int(pool.call(&"warning_count")) == 0
		and int(pool.call(&"active_count")) == 0, "an impossible lob is refused cleanly")
	check(not bool(pool.call(&"launch", first_holder, base, spawn_point, ground, spec)), "a launch without a held warning is refused")
	# Close: idempotent, cancels holders, nothing starts or flies afterwards.
	pool.call(&"try_begin_warning", first_holder)
	pool.call(&"try_begin_warning", second_holder)
	pool.call(&"launch", second_holder, base + Vector3(0, 0.9, 0), spawn_point, ground, make_spec())
	pool.call(&"close")
	pool.call(&"close")
	check(bool(pool.get(&"closed")) and int(pool.get(&"closes")) == 1 and int(first_holder.get(&"cancels")) == 2,
		"close is idempotent and cancels the holder at once")
	check(int(pool.call(&"active_count")) == 0 and not bool(pool.call(&"try_begin_warning", first_holder))
		and int(pool.get(&"refused_after_close")) >= 1, "after close: no spit, no new warning")
	var steps_closed := int(pool.get(&"steps"))
	pool.call(&"advance", STEP)
	check(int(pool.get(&"steps")) == steps_closed, "a closed pool never steps")


# ------------------------------------------------------------------ world --

func _test_world() -> void:
	var base := Vector3(0, 0, 200)
	# A grazing wall edge 0.12 m beside the line, a tall wall, a low wall.
	add_box(base + Vector3(3.0, 1.5, 1.0 + 0.12), Vector3(0.2, 3.0, 2.0))
	await physics_frame
	await physics_frame
	var space := root.get_world_3d().direct_space_state
	var line_from := base + Vector3(0, 0.9, 0)
	var line_to := base + Vector3(6, 0.9, 0)
	var ray := PhysicsRayQueryParameters3D.create(line_from, line_to, 1)
	check(space.intersect_ray(ray).is_empty(), "a centre RAY misses the edge 0.12 m beside the line")
	var query := Kernel.make_sphere_query(1, SPIT_RADIUS)
	var t := Kernel.sweep_sphere_world(space, query, SPIT_RADIUS, line_from, line_to)
	check(t >= 0.0 and absf(t - (2.9 - sqrt(SPIT_RADIUS * SPIT_RADIUS - 0.0144)) / 6.0) < 0.02,
		"the 0.22 m SPHERE grazes the edge (t %.3f)" % t)
	check(Kernel.sweep_sphere_world(space, query, SPIT_RADIUS, base + Vector3(0, 0.9, -2), base + Vector3(6, 0.9, -2)) == Kernel.NO_HIT,
		"a line 2 m away is clear")
	check(Kernel.sphere_overlaps(space, query, SPIT_RADIUS, base + Vector3(3.0, 1.0, 1.3))
		and not Kernel.sphere_overlaps(space, query, SPIT_RADIUS, base + Vector3(3.0, 1.0, -1.0)), "start overlap is detected")
	# The pool: a wall between body and spawn point, then in-flight walls.
	var made := new_pool(Vector3(500, 0, -500))
	var pool: Node = made[0]
	var holder := keep(Holder.new()) as Node3D
	var lane := base + Vector3(0, 0, 10)
	holder.global_position = lane
	add_box(lane + Vector3(0.55, 1.0, 0), Vector3(0.1, 2.0, 2.0))
	add_box(lane + Vector3(0, 0, 6) + Vector3(3.0, 2.0, 0), Vector3(0.3, 4.0, 3.0))
	add_box(lane + Vector3(0, 0, 12) + Vector3(2.0, 0.15, 0), Vector3(0.3, 0.3, 3.0))
	await physics_frame
	await physics_frame
	var spec := make_spec()
	pool.call(&"try_begin_warning", holder)
	check(not bool(pool.call(&"launch", holder, lane + Vector3(0, 0.9, 0), lane + Vector3(1.02, 0.9, 0), lane + Vector3(6, 0, 0), spec))
		and int(pool.get(&"spawn_blocked")) == 1, "a wall between body and spawn point refuses the launch (real ball radius)")
	var high_lane := lane + Vector3(0, 0, 6)
	holder.global_position = high_lane
	pool.call(&"try_begin_warning", holder)
	check(bool(pool.call(&"launch", holder, high_lane + Vector3(0, 0.9, 0), high_lane + Vector3(1.02, 0.9, 0),
		high_lane + Vector3(6, 0, 0), spec)), "a lob towards a 4 m wall is launched")
	var high_spit := (pool.get(&"slots") as Array)[0] as SpitScript
	fly_until_done(pool, high_spit, 120)
	var wall_out := last_outcome(pool)
	check(StringName(wall_out.get("outcome", &"")) == &"wall" and int(pool.get(&"wall_stops")) == 1, "the HIGH wall stops the ball")
	check(absf((wall_out.get("point", Vector3.ZERO) as Vector3).x - (high_lane.x + 2.85 - SPIT_RADIUS)) < 0.05,
		"at the wall face minus the ball radius (x %.3f)" % (wall_out.get("point", Vector3.ZERO) as Vector3).x)
	var low_lane := lane + Vector3(0, 0, 12)
	holder.global_position = low_lane
	pool.call(&"try_begin_warning", holder)
	pool.call(&"launch", holder, low_lane + Vector3(0, 0.9, 0), low_lane + Vector3(1.02, 0.9, 0), low_lane + Vector3(6, 0, 0), spec)
	var low_spit := (pool.get(&"slots") as Array)[0] as SpitScript
	var over_y := low_spit.point_at((2.0 - 1.02) / 6.0).y
	fly_until_done(pool, low_spit, 120)
	check(over_y - SPIT_RADIUS > 0.3 and StringName(last_outcome(pool).get("outcome", &"")) == &"ground",
		"a 0.3 m LOW wall is flown over (ball bottom %.2f m there) and the ball lands" % (over_y - SPIT_RADIUS))
	# The grazing edge in a real flight.
	var graze_lane := lane + Vector3(0, 0, 18)
	add_box(graze_lane + Vector3(3.0, 2.0, 1.0 + 0.12), Vector3(0.2, 4.0, 2.0))
	await physics_frame
	await physics_frame
	holder.global_position = graze_lane
	pool.call(&"try_begin_warning", holder)
	pool.call(&"launch", holder, graze_lane + Vector3(0, 0.9, 0), graze_lane + Vector3(1.02, 0.9, 0), graze_lane + Vector3(6, 0, 0), spec)
	fly_until_done(pool, (pool.get(&"slots") as Array)[0] as SpitScript, 120)
	check(StringName(last_outcome(pool).get("outcome", &"")) == &"wall", "a GRAZING wall edge stops the real ball in flight")
	# A real floor: the contact is the ground.
	var floor_lane := lane + Vector3(0, 0, 24)
	add_box(floor_lane + Vector3(3.0, -0.5, 0), Vector3(10.0, 1.0, 3.0))
	await physics_frame
	await physics_frame
	holder.global_position = floor_lane
	pool.call(&"try_begin_warning", holder)
	pool.call(&"launch", holder, floor_lane + Vector3(0, 0.9, 0), floor_lane + Vector3(1.02, 0.9, 0), floor_lane + Vector3(5, 0, 0), spec)
	fly_until_done(pool, (pool.get(&"slots") as Array)[0] as SpitScript, 120)
	var floor_out := last_outcome(pool)
	check(StringName(floor_out.get("outcome", &"")) == &"ground" and absf((floor_out.get("point", Vector3.ZERO) as Vector3).y
		- (floor_lane.y + SPIT_RADIUS)) < 0.03, "on a real floor the ball ends as GROUND at its radius height")
	check(int(pool.get(&"blocked")) == 0 and int(pool.get(&"player_contacts")) == 0 and judge_calls == 0,
		"walls / ground never reach the judge or a shield")
	pool.call(&"close")


# --------------------------------------------------------------- straight --

func _test_straight() -> void:
	var base := Vector3(0, 0, 400)
	var scene := load(BULLET_SCENE) as PackedScene
	var bullet := scene.instantiate() as Node3D
	bullet.call(&"configure", null, false, 0)
	bullet.set(&"direction", Vector3.RIGHT)
	bullet.set(&"speed", 20.0)
	bullet.set(&"lifetime", 2.0)
	keep(bullet)
	bullet.set_physics_process(false)
	bullet.global_position = base + Vector3(0, 0.9, 0)
	var spit_node: SpitScript = SpitScript.new()
	check(bullet is ParentScript and spit_node is ParentScript, "bullet and spit share the ProjectileAttack3D parent")
	var ctx: AttackContext = bullet.get(&"context")
	check(ctx != null and ctx.is_friendly() and not ctx.may_be_intercepted() and ctx.damage_kind == DamageSource.PROJECTILE,
		"a bullet's context: PLAYER, PROJECTILE kind, never interceptable")
	check(int(bullet.call(&"_motion_pieces", STEP)) == 1 and ParentScript.MAX_MOTION_PIECES == 4, "a bullet flies ONE straight piece per step")
	var from := Vector3(0.3, 0.9, -1.7)
	var straight_end: Vector3 = bullet.call(&"_motion_end", from, STEP, 0.0, 1.0)
	check(straight_end == from + Vector3.RIGHT * 20.0 * STEP, "the straight piece is bit-exact with the historical segment")
	var target := keep(Target.new()) as Node3D
	target.global_position = base + Vector3(2.0, 0, 0)
	await physics_frame
	await physics_frame
	var before := bullet.global_position
	bullet.call(&"step_flight", STEP)
	check(bullet.global_position.is_equal_approx(before + Vector3.RIGHT * 20.0 * STEP) and is_equal_approx(float(bullet.get(&"age")), STEP),
		"one step moves 20 x 1/60 m; the flight clock advances")
	var guard := 0
	while is_instance_valid(bullet) and not bullet.is_queued_for_deletion() and guard < 30:
		bullet.call(&"step_flight", STEP)
		guard += 1
	check(int(target.get(&"hits_taken")) == 1 and (target.get(&"kinds") as Array) == [DamageSource.PROJECTILE],
		"the bullet hit the target ONCE with the PROJECTILE kind")
	check(is_instance_valid(bullet) and bullet.is_queued_for_deletion(), "the hit consumed the bullet")
	# A wall stops a bullet without a hit; a lifetime ends one.
	var walled := scene.instantiate() as Node3D
	walled.call(&"configure", null, false, 0)
	walled.set(&"direction", Vector3.RIGHT)
	walled.set(&"speed", 20.0)
	keep(walled)
	walled.set_physics_process(false)
	walled.global_position = base + Vector3(0, 0.9, 5)
	add_box(base + Vector3(1.0, 1.0, 5), Vector3(0.2, 2.0, 1.0))
	var far_target := keep(Target.new()) as Node3D
	far_target.global_position = base + Vector3(2.0, 0, 5)
	await physics_frame
	await physics_frame
	for index in range(10):
		if is_instance_valid(walled) and not walled.is_queued_for_deletion():
			walled.call(&"step_flight", STEP)
	check(int(far_target.get(&"hits_taken")) == 0 and walled.is_queued_for_deletion(), "a wall stops the bullet; nothing behind is hit")
	var short := scene.instantiate() as Node3D
	short.call(&"configure", null, false, 0)
	short.set(&"lifetime", 0.03)
	keep(short)
	short.set_physics_process(false)
	short.global_position = base + Vector3(0, 0.9, -20)
	short.call(&"step_flight", STEP)
	short.call(&"step_flight", STEP)
	check(short.is_queued_for_deletion(), "the lifetime ends a bullet")
	var sentinel_source := (load(SENTINEL_EFFECT) as GDScript).source_code
	check(sentinel_source.contains("res://scripts/combat/projectile_kernel.gd") and sentinel_source.contains("Kernel.sweep(")
		and sentinel_source.contains("Kernel.segment_length("), "the pooled Sentinel shots compose the SAME kernel")
	check(not sentinel_source.contains("ProjectileAttack3D.new") and not sentinel_source.contains("projectile_attack_3d.gd"),
		"the Sentinel adds no node per shot (no parent node)")
	check(int(spit_node.call(&"_motion_pieces", STEP)) == SpitScript.MOTION_PIECES and SpitScript.MOTION_PIECES <= ParentScript.MAX_MOTION_PIECES,
		"the lob uses the bounded ballistic motion hook")
	spit_node.free()
	await _test_sentinel_contexts()


func _test_sentinel_contexts() -> void:
	# The REAL Sentinel Revolvers producer: every fired shot carries its OWN
	# frozen AttackContext in the fixed pool (no template, no node per shot).
	var base := Vector3(0, 0, 600)
	var hero := keep(Node3D.new()) as Node3D
	hero.global_position = base
	var left := keep(Target.new()) as Node3D
	left.global_position = base + Vector3(-3.0, 0, 0)
	var right := keep(Target.new()) as Node3D
	right.global_position = base + Vector3(3.0, 0, 0)
	await physics_frame
	await physics_frame
	var space := root.get_world_3d().direct_space_state
	var effect: RefCounted = (load(SENTINEL_EFFECT) as GDScript).new()
	effect.call(&"setup", RunFlow.new(), hero, Callable(), null)
	var hero_id := hero.get_instance_id()
	# Rank III: one tick fires BOTH revolvers (two simultaneous flights).
	var guard := 0
	while int(effect.get(&"shots_fired")) < 2 and guard < 60:
		effect.call(&"advance", STEP, 3, space)
		guard += 1
	var first: Array = effect.call(&"projectile_records")
	check(first.size() == 2 and int(effect.get(&"ticks")) == 1, "rank III: one tick, two live shots (%d)" % first.size())
	if first.size() != 2:
		effect.call(&"close")
		return
	var a: Dictionary = first[0]
	var b: Dictionary = first[1]
	var fields_ok := true
	for record: Dictionary in first:
		fields_ok = fields_ok and int(record.get("team", -1)) == AttackContext.TEAM_PLAYER and int(record.get("source_id", 0)) == hero_id \
			and int(record.get("damage_kind", -1)) == DamageSource.PASSIVE and not bool(record.get("infects", true)) \
			and not bool(record.get("interceptable", true)) and bool(record.get("frozen", false)) and int(record.get("flight_id", 0)) > 0
	check(fields_ok, "each shot: PLAYER, the owner's instance id, PASSIVE, not infecting, not interceptable, frozen")
	check(int(a.attack_id) == int(b.attack_id) and int(a.attack_id) == int(effect.get(&"ticks"))
		and int(a.flight_id) != int(b.flight_id), "simultaneous shots: the same tick id %d, distinct flight ids %d / %d"
		% [int(a.attack_id), int(a.flight_id), int(b.flight_id)])
	check(int(effect.call(&"live_context_count")) == 2 and int(effect.get(&"contexts_issued")) == 2,
		"one context per live shot, issued once per shot")
	# A later rank change touches nothing already flying.
	effect.call(&"advance", STEP, 0, space)
	var later: Array = effect.call(&"projectile_records")
	var kept := later.size() == 2
	for index in range(mini(later.size(), 2)):
		var now: Dictionary = later[index]
		var was: Dictionary = first[index]
		kept = kept and int(now.flight_id) == int(was.flight_id) and int(now.attack_id) == int(was.attack_id) \
			and int(now.slot) == int(was.slot) and is_equal_approx(float(now.damage), float(was.damage))
	check(kept, "after a rank III -> 0 change the flights keep their frozen ids and damage")
	var first_ids := [int(a.flight_id), int(b.flight_id)]
	var used_slots := [int(a.slot), int(b.slot)]
	# The hits use the context's kind; every ended shot retires its context.
	guard = 0
	while int(effect.call(&"active_count")) > 0 and guard < 60:
		effect.call(&"advance", STEP, 0, space)
		guard += 1
	var kinds: Array = []
	kinds.append_array(left.get(&"kinds"))
	kinds.append_array(right.get(&"kinds"))
	check(kinds == [DamageSource.PASSIVE, DamageSource.PASSIVE], "both shots hit with the context's PASSIVE kind (%s)" % str(kinds))
	check(int(effect.call(&"live_context_count")) == 0 and int(effect.get(&"contexts_retired")) == 2,
		"both contexts retired with their shots")
	# A REUSED slot gets a NEW global flight id and the new tick id.
	guard = 0
	while int(effect.get(&"shots_fired")) < 3 and guard < 60:
		effect.call(&"advance", STEP, 0, space)
		guard += 1
	var reused: Array = effect.call(&"projectile_records")
	var third: Dictionary = reused[0] if reused.size() == 1 else {}
	check(not third.is_empty() and used_slots.has(int(third.slot)) and not first_ids.has(int(third.flight_id))
		and int(third.flight_id) > maxi(int(first_ids[0]), int(first_ids[1])) and int(third.attack_id) == int(effect.get(&"ticks"))
		and int(third.attack_id) == 2, "slot %s reused: new flight id %s, tick 2" % [str(third.get("slot")), str(third.get("flight_id"))])
	# Close retires a context still in flight.
	effect.call(&"close")
	check(int(effect.call(&"live_context_count")) == 0 and (effect.call(&"projectile_records") as Array).is_empty()
		and int(effect.get(&"contexts_retired")) == int(effect.get(&"contexts_issued")) and int(effect.get(&"contexts_issued")) == 3,
		"close releases the live context (issued %d, retired %d)" % [int(effect.get(&"contexts_issued")),
			int(effect.get(&"contexts_retired"))])


# ----------------------------------------------------------------- slices --

func _test_slices() -> void:
	var flow := RunFlow.new()
	var hero := keep(Node3D.new()) as Node3D
	hero.global_position = Vector3(0, 0, 300)
	var effect := ScrapEffect.new()
	effect.setup(flow, hero, Callable(), null)
	effect.advance(STEP, 0)
	check(effect.previous_positions() == effect.shield_positions() and effect.is_armed(), "first step: previous = current; armed")
	hero.global_position += Vector3(1.0, 0, 0)
	effect.advance(STEP, 0)
	var previous: Array[Vector3] = effect.previous_positions()
	var current: Array[Vector3] = effect.shield_positions()
	check(previous.size() == 2 and previous[0].distance_to(current[0]) > 0.95, "the shield moved about 1 m in this step")
	var point := previous[0]
	var nudge := point + Vector3(0, 0.001, 0)
	var whole := effect.earliest_intercept(point, nudge, SPIT_RADIUS)
	check(whole.x == 0.0 and int(whole.y) == 0, "judged on the WHOLE step, a ball at the old shield centre is inside it")
	var late := effect.earliest_intercept(point, nudge, SPIT_RADIUS, 0.75, 1.0)
	check(late.x < 0.0, "on the slice [0.75, 1] the shield is already 0.75 m away: no block (no full-frame motion per piece)")
	var early := effect.earliest_intercept(point, nudge, SPIT_RADIUS, 0.0, 0.25)
	check(early.x == 0.0 and int(early.y) == 0, "on the slice [0, 0.25] it is still there")
	var middle_point := previous[0].lerp(current[0], 0.5)
	var middle := effect.earliest_intercept(middle_point, middle_point + Vector3(0, 0.001, 0), SPIT_RADIUS, 0.5, 0.75)
	check(middle.x == 0.0, "a ball at the shield's mid-step centre is met on the slice starting there")
	var crossing := effect.earliest_intercept(current[0] + Vector3(0, 0, -2), current[0] + Vector3(0, 0, 2), SPIT_RADIUS, 0.75, 1.0)
	check(crossing.x > 0.0 and crossing.x < 1.0 and int(crossing.y) == 0, "a ball crossing the late slice position is met in flight")
	check(int(effect.intercept_candidates) >= 4 and effect.charges == 1, "queries spend nothing")
	check(effect.claim_block(9001, 0, point) and effect.charges == 0 and not effect.is_armed(), "one claim spends the one charge")
	check(not effect.claim_block(9002, 1, point) and int(effect.claims_refused) == 1, "a second spit cannot spend the same last charge")
	check(effect.earliest_intercept(point, nudge, SPIT_RADIUS).x < 0.0, "an empty pool intercepts nothing (no invisible immunity)")
	for index in range(int(ceilf(ScrapRules.BASE_RECHARGE / ScrapRules.MAX_STEP)) + 1):
		effect.advance(ScrapRules.MAX_STEP, 0)
	check(effect.charges == 1 and int(effect.recharges) == 1, "one charge returns after 4 s of active time")
	check(not effect.claim_block(9001, 0, point) and int(effect.duplicate_claims) == 1, "the same flight id is never blocked twice")
	check(not effect.claim_block(9003, 7, point) and int(effect.invalid_claims) == 1, "an unknown shield index is refused")
	check(effect.claim_block(9004, 1, point) and int(effect.blocks) == 2, "a new flight is blocked again")
	effect.close()
	check(not effect.is_armed() and not effect.claim_block(9005, 0, point), "a closed effect never blocks")
