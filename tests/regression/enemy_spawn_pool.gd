extends SceneTree

# ---------------------------------------------------------------------------
# ENEMY SPAWN POOL EXPERIMENT (scripts/director/enemy_spawn_pool.gd)
#
# Isolated arena under the root (no run scene, no director, no player, no
# CombatController, no saves): real scenes/enemies/enemy.tscn instances with
# the real Walker and Runner EnemyDefinitions. The shipped definitions are
# never modified; a custom look (--pool-visual with an appearance) uses
# in-memory duplicates.
#
#   registration  explicit opt-in, incompatible definitions refused
#   lifecycle     per type (Walker, Runner): dirty a life (elite, x2 HP, XP
#                 override, damage, velocity, knockback, bleed), refuse a
#                 release from inside `defeated`, ONE credit per life, release
#                 in the death frame kills the queue_free tween, release twice
#                 refused, one-frame quarantine, the SAME node comes back with
#                 a new handle and a state identical to a fresh instance, the
#                 stale handle stays dead and earns no credit
#   refusals      unknown handles / types, external connection, external Timer
#                 and SceneTreeTimer callbacks, gameplay bindings through a
#                 Resource signal (script method, bind(), native public method)
#                 and through a PhysicsServer3D signal (when it has one),
#                 runtime group, physics frame, queued for deletion, changed
#                 structure + discard, closed pool
#   bounds        per-type capacity (overflow freed), per-type isolation,
#                 debug leases, flush frees idle shells
#   benchmark     identical deterministic waves (default 64 Walkers + 64
#                 Runners), warm-up cycles then measured cycles, baseline
#                 (instantiate + free) vs pool (acquire + release) interleaved
#                 per cycle; per-enemy and per-wave setup / teardown in
#                 microseconds (median, P95), allocations / reuses. The state
#                 of every enemy is compared A vs B. Timing is REPORTED ONLY,
#                 never asserted.
#
# Waits are frame-based only (no timers, no wall-clock waits). A frame-count
# independent watchdog (40 s) only guards against a hang.
# Optional flags after "--":
#   --pool-wave=N      enemies per type per wave (8..128, default 64)
#   --pool-warmup=N    warm-up cycles (1..8, default 2)
#   --pool-cycles=N    measured cycles (1..20, default 4)
#   --pool-visual=res://...  SpriteFrames (AnimatedSprite3D child), PackedScene
#                      (rig child) or ActorAppearance (assigned to duplicated
#                      definitions); applied identically in both modes
#   --pool-zombies     benchmark only: sets enemy.zombie_rig_trial = true on
#                      every enemy BEFORE add_child, in both modes (the property
#                      is added to enemy.gd separately; requested but missing
#                      = one failed check, nothing is set)
# Summary: "ENEMY SPAWN POOL checks=N failures=M sections=K/5"; exit 1 on any
# failure. Run:
#   <godot_console.exe> --headless --path . --audio-driver Dummy --fixed-fps 60 \
#     --script res://tests/regression/enemy_spawn_pool.gd [-- --pool-visual=res://...]
# ---------------------------------------------------------------------------

const PoolScript := preload("res://scripts/director/enemy_spawn_pool.gd")
var ENEMY_SCENE: PackedScene
const WALKER := preload("res://data/enemies/walker.tres")
const RUNNER := preload("res://data/enemies/runner.tres")
const LETHAL := 1.0e7
const SECTIONS := 5
const WATCHDOG_MS := 40000
const SECTION_MINIMUMS := {"registration": 6, "lifecycle": 60, "refusals": 23, "bounds": 10, "benchmark": 9}

var checks := 0
var failures := 0
var section := ""
var section_counts := {}
var sections_complete := 0
var started_ms := 0
var arena: Node3D
var walker_def: Resource = WALKER
var runner_def: Resource = RUNNER
var visual_callback := Callable()
var visual_label := "none"
var wave_per_type := 64
var warmup_cycles := 2
var measured_cycles := 4
var zombie_trial := false
# Set once per benchmark: zombie trial requested AND enemy.gd has the property.
var zombie_apply := false
# handle -> credits from the pool's defeat listener
var credits := {}
var base_kills := 0
# Reentrant release probe (from inside `defeated`).
var reentrant_pool: RefCounted = null
var reentrant_handle := 0
var reentrant_result := -1
var visual_resource: Resource = null


func _initialize() -> void:
	started_ms = Time.get_ticks_msec()
	run.call_deferred()


func _process(_delta: float) -> bool:
	if started_ms > 0 and Time.get_ticks_msec() - started_ms > WATCHDOG_MS:
		print("FAIL: WATCHDOG test exceeded %d ms (hang guard)" % WATCHDOG_MS)
		quit(1)
		started_ms = 0
	return false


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
	var minimum := int(SECTION_MINIMUMS.get(section, 1))
	if count < minimum:
		failures += 1
		print("FAIL: SECTION INCOMPLETE %s (%d < %d)" % [section, count, minimum])
	else:
		sections_complete += 1


func frames(count: int = 1) -> void:
	for index in range(count):
		await process_frame


func run() -> void:
	ENEMY_SCENE = load("res://scenes/enemies/enemy.tscn") as PackedScene
	_parse_args()
	arena = Node3D.new()
	arena.name = "PoolArena"
	root.add_child(arena)
	await frames(2)
	var orphans_before := int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT))
	await section_registration()
	await section_lifecycle()
	await section_refusals()
	await section_bounds()
	await section_benchmark()
	for child in arena.get_children():
		child.queue_free()
	await frames(3)
	var orphans_after := int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT))
	section = "teardown"
	check(orphans_after <= orphans_before, "no orphan nodes left (%d -> %d)" % [orphans_before, orphans_after])
	arena.queue_free()
	await frames(2)
	print("ENEMY SPAWN POOL checks=%d failures=%d sections=%d/%d elapsed_ms=%d" % [checks, failures,
		sections_complete, SECTIONS, Time.get_ticks_msec() - started_ms])
	started_ms = 0
	quit(0 if failures == 0 and sections_complete == SECTIONS else 1)


# ------------------------------------------------------------- options --

func _parse_args() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--pool-wave="):
			wave_per_type = clampi(int(arg.get_slice("=", 1)), 8, 128)
		elif arg.begins_with("--pool-warmup="):
			warmup_cycles = clampi(int(arg.get_slice("=", 1)), 1, 8)
		elif arg.begins_with("--pool-cycles="):
			measured_cycles = clampi(int(arg.get_slice("=", 1)), 1, 20)
		elif arg.begins_with("--pool-visual="):
			_setup_visual(arg.get_slice("=", 1))
		elif arg == "--pool-zombies" or arg.begins_with("--pool-zombies="):
			var value := arg.get_slice("=", 1).to_lower() if arg.contains("=") else "1"
			zombie_trial = not (value in ["0", "false", "no", "off"])
	print("CONFIG wave_per_type=%d warmup=%d measured=%d visual=%s zombies=%s" % [wave_per_type, warmup_cycles,
		measured_cycles, visual_label, zombie_trial])


func _setup_visual(path: String) -> void:
	var resource: Resource = load(path) if ResourceLoader.exists(path) else null
	section = "options"
	if resource is SpriteFrames or resource is PackedScene:
		visual_resource = resource
		visual_callback = _attach_visual
		visual_label = "%s %s" % [resource.get_class(), path]
	elif resource != null and resource.has_method(&"uses_custom_body"):
		# ActorAppearance: in-memory duplicates only, the shipped files stay untouched.
		walker_def = WALKER.duplicate()
		walker_def.set(&"appearance", resource)
		runner_def = RUNNER.duplicate()
		runner_def.set(&"appearance", resource)
		visual_label = "appearance %s" % path
	else:
		check(false, "--pool-visual is not SpriteFrames / PackedScene / ActorAppearance: %s" % path)


func _attach_visual(node: Node3D, _type_id: StringName, _life: int) -> void:
	# Injected look: a dynamic child (freed on release); the capsule is hidden
	# (a baseline property the pool restores on the next acquire).
	var visual: Node3D = null
	if visual_resource is SpriteFrames:
		var sprite := AnimatedSprite3D.new()
		sprite.sprite_frames = visual_resource as SpriteFrames
		sprite.billboard = BaseMaterial3D.BILLBOARD_FIXED_Y
		sprite.pixel_size = 0.02
		sprite.position.y = 0.9
		if sprite.sprite_frames.has_animation(&"default"):
			sprite.play(&"default")
		visual = sprite
	elif visual_resource is PackedScene:
		visual = (visual_resource as PackedScene).instantiate() as Node3D
	if visual == null:
		return
	visual.name = "PoolVisual"
	node.add_child(visual)
	var capsule := node.get_node_or_null(^"MeshInstance3D") as Node3D
	if capsule != null:
		capsule.visible = false


# ------------------------------------------------------------- helpers --

func _definition_for(type_id: StringName) -> Resource:
	return walker_def if type_id == &"walker" else runner_def


func _on_pool_kill(handle: int, _type_id: StringName) -> void:
	credits[handle] = int(credits.get(handle, 0)) + 1
	if reentrant_pool != null and handle == reentrant_handle:
		reentrant_result = reentrant_pool.release(handle)


func _on_base_kill(_enemy: Node3D) -> void:
	base_kills += 1


func _fresh(type_id: StringName, config: Dictionary) -> Node3D:
	# Exactly SpawnDirector._instantiate + configure_spawn (the baseline path).
	var enemy = ENEMY_SCENE.instantiate()
	enemy.definition = _definition_for(type_id)
	enemy.configure_spawn(float(config.get("health_multiplier", 1.0)), bool(config.get("elite", false)),
		int(config.get("xp_reward", -1)), int(config.get("seed", 0)))
	if visual_callback.is_valid():
		visual_callback.call(enemy, type_id, 1)
	return enemy


func _signature(enemy) -> Array:
	# Everything observable that a recycled life could leak.
	var body := enemy.get_node(^"CollisionShape3D") as CollisionShape3D
	var contact := enemy.get_node(^"ContactArea") as Area3D
	var contact_shape := contact.get_node(^"CollisionShape3D") as CollisionShape3D
	var capsule := enemy.get_node(^"MeshInstance3D") as MeshInstance3D
	var material: StandardMaterial3D = enemy.hit_material
	var nodes: Array[String] = []
	var stack: Array[Node] = [enemy]
	while not stack.is_empty():
		var node: Node = stack.pop_back()
		var label := node.get_class()
		# The scene tree adds a generated suffix to a simultaneous sibling.
		# Compare the root by class and all authored children by class and name.
		if node != enemy and not String(node.name).begins_with("@"):
			label += ":" + String(node.name)
		nodes.append(label)
		stack.append_array(node.get_children(true))
	nodes.sort()
	var groups: Array[String] = []
	for group in enemy.get_groups():
		groups.append(String(group))
	groups.sort()
	return [String(enemy.definition.id), enemy.health, enemy.max_health, enemy.movement_speed, enemy.is_elite,
		enemy.get_xp_reward(), enemy.is_dead, enemy.velocity, enemy.knockback_velocity, enemy.body_shove_velocity,
		enemy.ultimate_pull_velocity, enemy.has_active_bleed(), enemy.bleed_damage_taken, enemy.collision_layer,
		enemy.collision_mask, contact.monitoring, contact.monitorable, (body.shape as CapsuleShape3D).radius,
		(body.shape as CapsuleShape3D).height, body.position, (contact_shape.shape as CapsuleShape3D).radius,
		capsule.visible, capsule.transform, capsule.mesh, enemy.transform.basis, enemy.max_slides,
		material.albedo_color, material.emission_enabled, material.emission,
		enemy.enemy_reward_claimed, enemy.weapon_death_presented, enemy.death_cause,
		enemy.get_death_context() == null, enemy.get_last_accepted_hit() == null, enemy.uses_custom_visual(),
		enemy.melee_starts, enemy.flesh_starts, enemy.provenance_hits_accepted, nodes, groups]


func _same_signature(a: Array, b: Array, label: String) -> bool:
	if a.size() != b.size():
		print("  DIFF %s size %d != %d" % [label, a.size(), b.size()])
		return false
	for index in range(a.size()):
		if typeof(a[index]) != typeof(b[index]) or a[index] != b[index]:
			print("  DIFF %s field %d: %s != %s" % [label, index, str(a[index]), str(b[index])])
			return false
	return true


func _grid(index: int) -> Vector3:
	return Vector3(float(index % 16) * 2.0 - 15.0, 0.0, float(index / 16) * 2.0 + 4.0)


# -------------------------------------------------------- registration --

func section_registration() -> void:
	begin_section("registration")
	var pool = PoolScript.new(ENEMY_SCENE)
	check(pool.register_type(&"walker", WALKER, 4), "walker opts in")
	check(pool.register_type(&"runner", RUNNER, 4), "runner opts in")
	check(not pool.register_type(&"walker", WALKER, 4), "duplicate type refused")
	var boss: Resource = WALKER.duplicate()
	boss.set(&"is_boss", true)
	check(not pool.register_type(&"boss_probe", boss, 4), "boss definition refused")
	var variant: Resource = RUNNER.duplicate()
	variant.set(&"scene", PackedScene.new())
	check(not pool.register_type(&"variant_probe", variant, 4), "variant scene refused")
	check(not pool.register_type(&"cap_probe", RUNNER, 0) and not pool.register_type(&"cap_probe", RUNNER, 100000),
		"capacity out of bounds refused")
	check(pool.acquire(&"tank") == 0 and pool.last_refusal.get("code") == PoolScript.REFUSED_UNKNOWN_TYPE,
		"unregistered type never acquired")
	check(WALKER.get(&"is_boss") == false and RUNNER.get(&"scene") == null, "shipped definitions untouched")
	pool.close()
	end_section()


# ----------------------------------------------------------- lifecycle --

func section_lifecycle() -> void:
	begin_section("lifecycle")
	var pool = PoolScript.new(ENEMY_SCENE)
	pool.set_defeat_listener(_on_pool_kill)
	check(pool.register_type(&"walker", walker_def, 4, visual_callback), "walker registered")
	check(pool.register_type(&"runner", runner_def, 4, visual_callback), "runner registered")
	await _lifecycle_for(pool, &"walker", Vector3(-6.0, 0.0, -6.0))
	await _lifecycle_for(pool, &"runner", Vector3(6.0, 0.0, -6.0))
	var stats: Dictionary = pool.stats()
	print("  lifecycle stats ", stats)
	check(int(stats.kills) == 4 and int(stats.duplicate_kills) == 0 and int(stats.stale_events) == 0,
		"one credit per life (2 lives x 2 types), no repeats, no stale events")
	check(pool.flush() >= 2, "flush frees idle shells")
	pool.close()
	end_section()


func _lifecycle_for(pool, type_id: StringName, at: Vector3) -> void:
	var definition: Resource = _definition_for(type_id)
	var tag := String(type_id)
	# --- life 1: dirty everything ---
	var h1: int = pool.acquire(type_id, {"health_multiplier": 2.0, "elite": true, "xp_reward": 7, "seed": 11})
	var enemy = pool.lookup(h1)
	check(h1 > 0 and enemy != null, tag + " acquired")
	if enemy == null:
		return
	enemy.position = at
	arena.add_child(enemy)
	await frames(2)
	var max1: float = enemy.max_health
	check(is_equal_approx(max1, float(definition.max_health) * 2.0), tag + " x2 health applied")
	check(enemy.is_elite and enemy.get_xp_reward() == 7, tag + " elite + XP override applied")
	enemy.take_hit(50.0)
	check(is_equal_approx(enemy.health, max1 - 50.0), tag + " damaged")
	enemy.velocity = Vector3(3.0, 0.0, 1.0)
	enemy.apply_knockback(Vector3.RIGHT, 5.0)
	check(enemy.knockback_velocity.length() > 0.0, tag + " knockback set")
	enemy.apply_bleed(30.0, 2.0, 3)
	check(enemy.has_active_bleed(), tag + " bleeding")
	var old_id: int = enemy.get_instance_id()
	# --- death: a release from inside `defeated` is refused (busy hit) ---
	reentrant_pool = pool
	reentrant_handle = h1
	reentrant_result = -1
	check(enemy.take_hit(LETHAL) == true, tag + " killed")
	reentrant_pool = null
	check(reentrant_result == PoolScript.REFUSED_BUSY, tag + " release inside defeated refused (%s)"
		% PoolScript.result_name(reentrant_result))
	check(pool.lookup(h1) == enemy, tag + " lease survives the refused release")
	check(int(credits.get(h1, 0)) == 1, tag + " one credit")
	check(enemy.take_hit(LETHAL) == false and enemy.take_attributed_hit(LETHAL, 0) == false,
		tag + " corpse refuses more hits")
	check(int(credits.get(h1, 0)) == 1 and pool.lease_kills(h1) == 1, tag + " still one credit per life")
	var death_tween: Tween = enemy.hit_tween
	check(death_tween != null and death_tween.is_valid(), tag + " lethal queue_free tween pending")
	# --- release in the death frame ---
	var first_release: int = pool.release(h1)
	check(first_release == PoolScript.RELEASED, tag + " released %s" % (
		"" if first_release == PoolScript.RELEASED else str(pool.last_refusal)))
	check(death_tween == null or not death_tween.is_valid(), tag + " pending queue_free tween killed")
	check(is_instance_valid(enemy) and not enemy.is_inside_tree(), tag + " shell detached, not freed")
	check(not enemy.has_method(&"take_hit") and not enemy.has_signal(&"defeated"), tag + " idle shell is inert")
	check(enemy.get_child_count() == 3, tag + " dynamic children freed (%d left)" % enemy.get_child_count())
	check(pool.lookup(h1) == null and not pool.is_current(h1), tag + " handle dead after release")
	check(pool.release(h1) == PoolScript.REFUSED_STALE, tag + " release twice refused")
	check(pool.lease_kills(h1) == -1, tag + " stale handle has no kill ledger")
	# --- quarantine: the same frame never hands the shell out again ---
	var h2: int = pool.acquire(type_id, {"seed": 12})
	var other = pool.lookup(h2)
	check(other != null and other != enemy and h2 != h1, tag + " quarantined shell skipped")
	if other == null:
		return
	other.position = at + Vector3(3.0, 0.0, 0.0)
	arena.add_child(other)
	await frames(1)
	check(pool.release(h2) == PoolScript.RELEASED, tag + " live enemy released")
	await frames(1)
	# --- life 2 on the same node ---
	var h3: int = pool.acquire(type_id, {"seed": 11})
	var reused = pool.lookup(h3)
	check(reused == enemy, tag + " oldest shell reused after quarantine")
	check(h3 != h1 and h3 != h2 and pool.lookup(h1) == null, tag + " new handle, old handle still dead")
	check(reused != null and reused.get_instance_id() == old_id, tag + " instance id reused (production blocker)")
	if reused == null:
		return
	reused.position = at
	arena.add_child(reused)
	var fresh = _fresh(type_id, {"seed": 11})
	fresh.position = at + Vector3(0.0, 0.0, 3.0)
	arena.add_child(fresh)
	await frames(2)
	check(_same_signature(_signature(reused), _signature(fresh), tag), tag + " reused state == fresh instance")
	check(is_equal_approx(reused.health, float(definition.max_health)) and reused.health == reused.max_health,
		tag + " HP reset")
	check(not reused.is_elite and reused.get_xp_reward() == int(definition.xp_reward), tag + " elite / XP reset")
	check(reused.velocity == Vector3.ZERO and reused.knockback_velocity == Vector3.ZERO, tag + " velocity reset")
	check(not reused.has_active_bleed() and reused.bleed_stacks.is_empty(), tag + " status reset")
	check(not reused.is_dead and reused.can_take_damage() and reused.get_death_context() == null,
		tag + " alive, no death context")
	check((reused.get_node(^"ContactArea") as Area3D).monitoring, tag + " stale deferred monitoring absorbed")
	check(reused.collision_layer == fresh.collision_layer and reused.collision_mask == fresh.collision_mask,
		tag + " collision bits restored")
	check((reused.get_node(^"MeshInstance3D") as Node3D).scale == Vector3.ONE, tag + " death squash undone")
	# --- stale-handle probe: the new life's kill credits only the new handle ---
	check(reused.take_hit(LETHAL) == true, tag + " life 2 killed")
	check(int(credits.get(h3, 0)) == 1 and int(credits.get(h1, 0)) == 1 and not credits.has(h2),
		tag + " credit per life, none to stale or survivors")
	check(pool.lookup(h1) == null and pool.release(h1) == PoolScript.REFUSED_STALE, tag + " stale probe refused")
	check(pool.release(h3) == PoolScript.RELEASED, tag + " life 2 released")
	arena.remove_child(fresh)
	fresh.free()


# ------------------------------------------------------------ refusals --

func section_refusals() -> void:
	begin_section("refusals")
	var pool = PoolScript.new(ENEMY_SCENE)
	check(pool.register_type(&"walker", walker_def, 8, visual_callback), "registered")
	for bogus in [0, -5, 1 << 50]:
		check(pool.release(bogus) == PoolScript.REFUSED_STALE, "unknown handle %d refused" % bogus)
	# External outgoing connection.
	var h: int = pool.acquire(&"walker")
	var enemy = pool.lookup(h)
	enemy.position = Vector3(-10.0, 0.0, 10.0)
	arena.add_child(enemy)
	await frames(1)
	var listener := func() -> void: pass
	enemy.connect(&"tree_exiting", listener)
	check(pool.release(h) == PoolScript.REFUSED_EXTERNAL and pool.lookup(h) == enemy,
		"external listener refused, lease kept")
	enemy.disconnect(&"tree_exiting", listener)
	# External Timer node calling into the enemy.
	var wake := Callable(enemy, &"wake_crowd_motion")
	var timer := Timer.new()
	arena.add_child(timer)
	timer.timeout.connect(wake)
	check(pool.release(h) == PoolScript.REFUSED_EXTERNAL, "external Timer callback refused")
	timer.timeout.disconnect(wake)
	timer.free()
	# Pending SceneTreeTimer into the enemy (stale timer).
	var tree_timer := create_timer(600.0)
	tree_timer.timeout.connect(wake)
	check(pool.release(h) == PoolScript.REFUSED_EXTERNAL, "pending SceneTreeTimer refused")
	tree_timer.timeout.disconnect(wake)
	# Gameplay bindings through engine-looking sources are NOT engine bookkeeping.
	var resource := Resource.new()
	resource.changed.connect(wake)
	check(pool.release(h) == PoolScript.REFUSED_EXTERNAL, "Resource signal -> script method refused")
	resource.changed.disconnect(wake)
	var bound_wake := wake.bind(1)
	resource.changed.connect(bound_wake)
	check(pool.release(h) == PoolScript.REFUSED_EXTERNAL, "Resource signal -> bound script method refused")
	resource.changed.disconnect(bound_wake)
	var native_free := Callable(enemy, &"queue_free")
	resource.changed.connect(native_free)
	check(pool.release(h) == PoolScript.REFUSED_EXTERNAL, "Resource signal -> native public method refused")
	resource.changed.disconnect(native_free)
	var server := Engine.get_singleton(&"PhysicsServer3D")
	var server_signals: Array = []
	if server != null:
		server_signals = server.get_signal_list()
	if server_signals.is_empty():
		print("  NOTE PhysicsServer3D exposes no signal here; server gameplay-binding probe skipped")
	else:
		var server_signal := StringName(server_signals[0].name)
		server.connect(server_signal, wake)
		check(pool.release(h) == PoolScript.REFUSED_EXTERNAL,
			"PhysicsServer3D.%s -> script method refused" % server_signal)
		server.disconnect(server_signal, wake)
	check(pool.lookup(h) == enemy, "lease kept through every external refusal")
	# Runtime registration via a group.
	enemy.add_to_group(&"pool_probe_registry")
	check(pool.release(h) == PoolScript.REFUSED_EXTERNAL, "runtime group refused")
	enemy.remove_from_group(&"pool_probe_registry")
	# Physics frame.
	await physics_frame
	check(pool.release(h) == PoolScript.REFUSED_PHYSICS, "release during physics frame refused")
	await frames(1)
	# Limitation probe (NOT asserted as a feature): a tween created by OTHER code survives.
	var foreign_tween: Tween = enemy.create_tween()
	foreign_tween.tween_interval(600.0)
	check(pool.release(h) == PoolScript.RELEASED, "clean release accepted")
	print("  NOTE limitation: foreign node-bound tween still valid after release: ", foreign_tween.is_valid())
	foreign_tween.kill()
	await frames(1)
	# Queued for deletion (the despawn path): lease dropped, never recycled.
	var hq: int = pool.acquire(&"walker")
	var queued = pool.lookup(hq)
	arena.add_child(queued)
	queued.queue_free()
	check(pool.lookup(hq) == null, "queued node not returned by lookup")
	check(pool.release(hq) == PoolScript.REFUSED_QUEUED, "queued node refused")
	check(pool.release(hq) == PoolScript.REFUSED_STALE, "queued lease dropped")
	var lost_before := int(pool.stats().lost)
	await frames(1)
	check(not is_instance_valid(queued) and int(pool.stats().lost) == lost_before, "queued node freed by engine only")
	# Changed scene structure, then discard.
	var hc: int = pool.acquire(&"walker")
	var corrupt = pool.lookup(hc)
	arena.add_child(corrupt)
	await frames(1)
	var moved := corrupt.get_node(^"MeshInstance3D") as Node
	corrupt.remove_child(moved)
	arena.add_child(moved)
	check(pool.release(hc) == PoolScript.REFUSED_CORRUPT, "moved baseline child refused")
	check(pool.discard(hc) and pool.lookup(hc) == null, "refused lease discarded")
	await frames(1)
	check(not is_instance_valid(corrupt), "discarded node freed")
	moved.free()
	# Closed pool.
	var hl: int = pool.acquire(&"walker")
	var left = pool.lookup(hl)
	pool.close()
	check(pool.acquire(&"walker") == 0 and pool.release(hl) == PoolScript.REFUSED_CLOSED, "closed pool refuses")
	check(is_instance_valid(left) and pool.lookup(hl) == null, "close leaves leased nodes with their owner")
	left.free()
	print("  refusal stats ", pool.stats().refusals_by_name)
	end_section()


# -------------------------------------------------------------- bounds --

func section_bounds() -> void:
	begin_section("bounds")
	var pool = PoolScript.new(ENEMY_SCENE)
	check(pool.register_type(&"runner", runner_def, 2, visual_callback), "runner capacity 2")
	check(pool.register_type(&"walker", walker_def, 2, visual_callback), "walker capacity 2")
	var handles: Array[int] = []
	var nodes: Array = []
	for index in range(4):
		var h: int = pool.acquire(&"runner", {"seed": index + 1})
		var enemy = pool.lookup(h)
		enemy.position = _grid(index)
		arena.add_child(enemy)
		handles.append(h)
		nodes.append(enemy)
	await frames(1)
	var leases: Array = pool.debug_leases()
	var unique := {}
	for info in leases:
		unique[info.handle] = true
	check(leases.size() == 4 and unique.size() == 4, "4 unique debug leases")
	check(leases.size() > 0 and leases[0].type == &"runner" and leases[0].life == 1 and leases[0].current
		and leases[0].in_tree, "debug lease fields")
	for h in handles:
		check(pool.release(h) == PoolScript.RELEASED, "runner released")
	var freed := 0
	for node in nodes:
		if not is_instance_valid(node):
			freed += 1
	check(pool.idle_count(&"runner") == 2 and freed == 2 and int(pool.stats().overflow_frees) == 2,
		"capacity bound: 2 idle, 2 freed")
	await frames(1)
	var hw: int = pool.acquire(&"walker")
	var walker = pool.lookup(hw)
	check(walker != null and not nodes.has(walker) and String(walker.definition.id) == "walker",
		"per-type isolation: walker never gets a runner shell")
	check(pool.discard(hw), "unused walker lease discarded")
	var idle_nodes: Array = []
	for node in nodes:
		if is_instance_valid(node):
			idle_nodes.append(node)
	check(pool.flush() == 2, "flush count")
	var still := 0
	for node in idle_nodes:
		if is_instance_valid(node):
			still += 1
	check(still == 0 and pool.idle_count(&"runner") == 0, "flush frees idle shells")
	pool.close()
	end_section()


# ----------------------------------------------------------- benchmark --

func _wave_config(index: int, cycle: int) -> Dictionary:
	var elite := (index + cycle) % 8 == 0
	return {"health_multiplier": 1.0 + float((index + cycle) % 3) * 0.5, "elite": elite,
		"xp_reward": 3 if elite else -1, "seed": 1000 + index}


func _wave_type(index: int) -> StringName:
	return &"walker" if index % 2 == 0 else &"runner"


func section_benchmark() -> void:
	begin_section("benchmark")
	var total := wave_per_type * 2
	var pool = PoolScript.new(ENEMY_SCENE)
	pool.set_defeat_listener(_on_pool_kill)
	check(pool.register_type(&"walker", walker_def, wave_per_type, visual_callback)
		and pool.register_type(&"runner", runner_def, wave_per_type, visual_callback), "benchmark types registered")
	var samples := {}
	for mode in ["baseline", "pool"]:
		samples[mode] = {"setup_enemy": [], "teardown_enemy": [], "setup_wave": [], "teardown_wave": [],
			"allocations": 0, "reuses": 0, "objects_delta": []}
	zombie_apply = false
	if zombie_trial:
		const Variants := preload("res://scripts/presentation/actors/zombie_variant.gd")
		check(Variants.use_trial(load("res://data/appearances/trial/walker.tres"),
			load("res://data/appearances/trial/runner.tres"), false), "benchmark assets bound")
		var probe := ENEMY_SCENE.instantiate()
		zombie_apply = &"zombie_rig_trial" in probe
		probe.free()
		check(zombie_apply, "--pool-zombies: enemy.gd has zombie_rig_trial (trial %s)"
			% ("applied" if zombie_apply else "NOT applied"))
	var ab_mismatches := 0
	var credit_errors := 0
	var release_errors := 0
	var pool_warm_allocations := 0
	for cycle in range(warmup_cycles + measured_cycles):
		var measured := cycle >= warmup_cycles
		var signatures := {}
		for mode in ["baseline", "pool"]:
			var data: Dictionary = samples[mode]
			var objects_before := int(Performance.get_monitor(Performance.OBJECT_COUNT))
			var stats_before: Dictionary = pool.stats()
			seed(9000 + cycle)
			var enemies: Array = []
			var handles: Array[int] = []
			# --- setup ---
			var wave_start := Time.get_ticks_usec()
			for index in range(total):
				var type_id := _wave_type(index)
				var config := _wave_config(index, cycle)
				var t0 := Time.get_ticks_usec()
				var enemy
				if mode == "baseline":
					enemy = _fresh(type_id, config)
					enemy.connect(&"defeated", _on_base_kill)
				else:
					var h: int = pool.acquire(type_id, config)
					handles.append(h)
					enemy = pool.lookup(h)
				if zombie_apply:
					enemy.set(&"zombie_rig_trial", true)  # before add_child -> _ready, both modes
				enemy.position = _grid(index)
				arena.add_child(enemy)
				if zombie_apply:
					var bound := int(enemy.get(&"zombie_variant_index")) >= 0
					if bound == bool(config["elite"]):
						ab_mismatches += 1
				if measured:
					data.setup_enemy.append(Time.get_ticks_usec() - t0)
				enemies.append(enemy)
			var wave_setup := Time.get_ticks_usec() - wave_start
			await frames(2)
			var sigs: Array = []
			for enemy in enemies:
				sigs.append(_signature(enemy))
			signatures[mode] = sigs
			# --- kill everything (gameplay, not timed) ---
			base_kills = 0
			var credited_before := 0
			for h in handles:
				credited_before += int(credits.get(h, 0))
			for enemy in enemies:
				enemy.take_hit(LETHAL)
				enemy.take_hit(LETHAL)
			var credited := base_kills
			if mode == "pool":
				credited = -credited_before
				for h in handles:
					credited += int(credits.get(h, 0))
			if credited != total:
				credit_errors += 1
			# --- teardown (same frame as the deaths: the removal tweens never step) ---
			var tear_start := Time.get_ticks_usec()
			for index in range(total):
				var t0 := Time.get_ticks_usec()
				if mode == "baseline":
					var enemy = enemies[index]
					arena.remove_child(enemy)
					enemy.free()
				elif pool.release(handles[index]) != PoolScript.RELEASED:
					# Report the first few reasons, then discard so a broken release cannot
					# pile live corpses into later cycles.
					if release_errors < 3:
						print("  release refused: ", pool.last_refusal)
					release_errors += 1
					pool.discard(handles[index])
				if measured:
					data.teardown_enemy.append(Time.get_ticks_usec() - t0)
			var wave_teardown := Time.get_ticks_usec() - tear_start
			await frames(1)
			var stats_after: Dictionary = pool.stats()
			var allocations := total if mode == "baseline" else int(stats_after.allocations) - int(stats_before.allocations)
			var reuses := 0 if mode == "baseline" else int(stats_after.reuses) - int(stats_before.reuses)
			if measured:
				data.setup_wave.append(wave_setup)
				data.teardown_wave.append(wave_teardown)
				data.allocations += allocations
				data.reuses += reuses
				data.objects_delta.append(int(Performance.get_monitor(Performance.OBJECT_COUNT)) - objects_before)
				if mode == "pool" and allocations != 0:
					pool_warm_allocations += allocations
		var a: Array = signatures.baseline
		var b: Array = signatures.pool
		for index in range(mini(a.size(), b.size())):
			if not _same_signature(a[index], b[index], "cycle %d enemy %d" % [cycle, index]):
				ab_mismatches += 1
		if a.size() != b.size():
			ab_mismatches += 1
	var measured_spawns := total * measured_cycles
	check(credit_errors == 0, "every wave credited exactly %d kills in both modes" % total)
	check(release_errors == 0, "every pooled enemy released")
	check(ab_mismatches == 0, "pooled waves identical to baseline waves (%d mismatches)" % ab_mismatches)
	check(int(samples.baseline.allocations) == measured_spawns, "baseline allocates every spawn")
	check(pool_warm_allocations == 0 and int(samples.pool.allocations) == 0, "warm pool allocates nothing")
	check(int(samples.pool.reuses) == measured_spawns, "warm pool reuses every spawn")
	var stats: Dictionary = pool.stats()
	check(int(stats.kills) == total * (warmup_cycles + measured_cycles) and int(stats.duplicate_kills) == 0
		and int(stats.stale_events) == 0, "one credit per life, repeat hits never credited, no stale events")
	check(int(stats.live_leases) == 0 and int(stats.refusals) == 0, "no leaks, no refusals")
	for mode in ["baseline", "pool"]:
		var data: Dictionary = samples[mode]
		print("POOL_BENCH mode=%s spawns=%d allocations=%d reuses=%d" % [mode, measured_spawns,
			int(data.allocations), int(data.reuses)])
		print("POOL_BENCH mode=%s setup_enemy_us %s setup_wave_us %s" % [mode, _stat_text(data.setup_enemy),
			_stat_text(data.setup_wave)])
		print("POOL_BENCH mode=%s teardown_enemy_us %s teardown_wave_us %s" % [mode, _stat_text(data.teardown_enemy),
			_stat_text(data.teardown_wave)])
		print("POOL_BENCH mode=%s object_count_delta_per_cycle %s" % [mode, str(data.objects_delta)])
	print("POOL_BENCH pool_stats ", stats)
	pool.flush()
	pool.close()
	end_section()


func _stat_text(values: Array) -> String:
	if values.is_empty():
		return "n=0"
	var sorted := values.duplicate()
	sorted.sort()
	var count := sorted.size()
	var median: float = float(sorted[count / 2]) if count % 2 == 1 \
		else (float(sorted[count / 2 - 1]) + float(sorted[count / 2])) * 0.5
	var p95: int = int(sorted[clampi(ceili(0.95 * float(count)) - 1, 0, count - 1)])
	return "n=%d median=%.1f p95=%d max=%d" % [count, median, p95, int(sorted[count - 1])]
