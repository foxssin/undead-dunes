extends SceneTree

# ---------------------------------------------------------------------------
# COMBAT LIFECYCLE (package 4a): the shared death / deferred-effect / area
# primitives as models and inside REAL composed arenas (real SpawnDirector
# spawns, real physics, the Arena's ONE kill pipeline). Headless.
#
#   context    DeathContext: frozen fields, refused writes, value-only
#              describe(), the DamageSource predicates for EVERY kind,
#              non-finite input
#   queue      DeferredEffectQueue: capacity / FIFO / overflow, read-only
#              entries and copied snapshots, drain budget and gate, reentrant
#              drain refused, clear / close during a drain, idempotent clear /
#              close / reopen, remove_where / any_where / take_all, separate
#              instances never share capacity; clear / close / clear+push
#              INSIDE the gate (regression: no Nil pop, no stuck guard, new
#              epoch work waits for the next drain)
#   batch      HazardField's detached flush batch (regression, runtime-loaded
#              tests/fixtures/hazard_field_batch_probe.gd): clear_all, close,
#              close+reopen, clear+push and evict_kind after the first
#              creation invalidate the rest; push and nested flush keep order
#   death      a real lethal hit: ONE context created BEFORE `defeated`
#              (victim id, death point, kind, definition id), several hits and
#              a reentrant listener hit -> one notice, one kill, one context;
#              moving and freeing the corpse never moves the frozen point; the
#              Arena drops the shard at the frozen point; a listener BEFORE the
#              Arena that moves the corpse and rewrites death_cause changes no
#              consumer (regression: blast, direct-kill class, drop point)
#   removal    distance cleanup, cap replacement, crowd thinning and travel
#              clean-up: no context, no `defeated`, no kill, no proc, no
#              hazard request
#   sources    every DamageSource kind through a REAL death of a marked
#              enemy: only PROJECTILE / MELEE / PRIMARY_BLEED queue a blast,
#              Soul Harvest only MELEE / PRIMARY_BLEED (predicate table and the
#              real controller agree)
#   geometry   EffectQueries.area_targets on real bodies: body radius,
#              height gap, wall, exclusion, a body with TWO colliders counted
#              once, the explicit candidate bound; within_flat_reach's
#              inclusive boundary and the puddle circle test agreeing with it
#
# Each section prints "SECTION <name>" and "SECTION <name> checks=N"; a section
# below its minimum fails as "FAIL: SECTION INCOMPLETE". The summary is
# "COMBAT LIFECYCLE checks=N failures=M sections=K/7".
#
# Run (from the project root, after a fresh import):
#   <godot_console.exe> --headless --path . --audio-driver Dummy \
#       --script res://tests/regression/combat_lifecycle.gd
# Node-derived production scripts are loaded at runtime (see the constants).
# GameInput, GameLocale, GameAudio and GameProgress leases are taken BEFORE the
# first scene; the real settings/profile files are compared by SHA-256.
# ---------------------------------------------------------------------------

const DamageSource := preload("res://scripts/combat/damage_source.gd")
const DeathContext := preload("res://scripts/combat/death_context.gd")
const DeferredEffectQueue := preload("res://scripts/combat/deferred_effect_queue.gd")
const EffectQueriesScript := preload("res://scripts/combat/effect_queries.gd")
const PowderMarks := preload("res://scripts/combat/powder_marks.gd")
# Node-derived production scripts (the puddle, the HazardField, the
# CombatController) reference autoloads (GameAudio ...), which do not exist yet
# when this SceneTree main script is compiled. They are therefore LOADED at
# runtime inside run() (after the autoloads), never preloaded or named here.
const PUDDLE_PATH := "res://scripts/hazards/infectious_puddle.gd"
const HAZARD_FIELD_PATH := "res://scripts/hazards/hazard_field.gd"
const COMBAT_CONTROLLER_PATH := "res://scripts/combat/combat_controller.gd"
const HAZARD_BATCH_PROBE_PATH := "res://tests/fixtures/hazard_field_batch_probe.gd"
const ARENA_SCENE := "res://scenes/run/arena.tscn"
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
const WALKER := "res://data/enemies/walker.tres"
const BLOATED := "res://data/enemies/bloated.tres"
const GUNSLINGER := 0
const SECTION_MINIMUMS := {"context": 25, "queue": 40, "batch": 15, "death": 28, "removal": 16, "sources": 40,
	"geometry": 17}

var checks := 0
var failures := 0
var gi: Node
var gl: Node
var ga: Node
var gp: Node
var session: Node
var section := ""
var section_counts := {}
var sections_complete := 0
var captured: Array = []
# instance id -> number of `defeated` notices seen
var notices := {}
# instance id -> [context seen inside `defeated`, death_cause inside `defeated`]
var seen_in_notice := {}
var hazard_requests: Array = []


func check(value: bool, label: String) -> void:
	checks += 1
	section_counts[section] = int(section_counts.get(section, 0)) + 1
	if not value:
		failures += 1
		print("FAIL: [", section, "] ", label)


func begin_section(name: String) -> void:
	section = name
	section_counts[name] = 0
	print("SECTION ", name)


func end_section() -> void:
	var count := int(section_counts.get(section, 0))
	print("SECTION %s checks=%d" % [section, count])
	if count < int(SECTION_MINIMUMS.get(section, 1)):
		failures += 1
		print("FAIL: SECTION INCOMPLETE %s (%d < %d)" % [section, count, int(SECTION_MINIMUMS.get(section, 1))])
	else:
		sections_complete += 1


func frames(count: int = 3) -> void:
	for index in range(count):
		await process_frame


func physics(count: int) -> void:
	for index in range(maxi(count, 0)):
		await physics_frame


func near(a: float, b: float, tolerance: float = 0.0001) -> bool:
	return absf(a - b) <= tolerance


func flat_near(a: Vector3, b: Vector3, tolerance: float = 0.001) -> bool:
	return Vector2(a.x - b.x, a.z - b.z).length() <= tolerance


func _initialize() -> void:
	run.call_deferred()


func run() -> void:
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
	gl.set_locale_now("en")
	begin_section("context")
	_test_context()
	end_section()
	begin_section("queue")
	_test_queue()
	end_section()
	begin_section("batch")
	await _test_batch()
	end_section()
	begin_section("death")
	await _test_death()
	end_section()
	begin_section("removal")
	await _test_removal()
	end_section()
	begin_section("sources")
	await _test_sources()
	end_section()
	begin_section("geometry")
	await _test_geometry()
	end_section()
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(6)
	session.selected_character = saved_character
	session.selected_mode = saved_mode
	gl.set_locale_now("en")
	gp.end_debug_lease()
	gl.end_debug_lease()
	gi.end_debug_lease()
	ga.debug_persistence_leases = maxi(0, int(ga.debug_persistence_leases) - 1)
	ga.stop_all_sfx()
	ga.stop_music(0.0)
	section = "teardown"
	check(_file_stamps() == stamps, "the real input/locale/audio/progress files are byte-identical (SHA-256)")
	await create_timer(0.3, true, false, true).timeout
	print("COMBAT LIFECYCLE checks=%d failures=%d sections=%d/%d" % [checks, failures, sections_complete,
		SECTION_MINIMUMS.size()])
	quit(0 if failures == 0 and sections_complete == SECTION_MINIMUMS.size() else 1)


# ------------------------------------------------------------- helpers --

func _file_stamps() -> Dictionary:
	var result := {}
	for path: String in PERSISTED:
		result[path] = FileAccess.get_sha256(path) if FileAccess.file_exists(path) else "missing"
	return result


func new_arena(character_index: int) -> Node:
	paused = false
	session.selected_character = character_index
	session.selected_mode = 0
	var arena: Node = (load(ARENA_SCENE) as PackedScene).instantiate()
	arena.set("travel_fade_seconds", 0.0)
	for property in ["spawn_seed", "upgrade_seed", "area_seed", "loot_seed", "boss_seed", "oasis_seed", "mutation_seed"]:
		arena.set(property, 4242)
	change_scene_to_node(arena)
	await frames(5)
	arena.director.spawning_enabled = false
	arena.run_state.immunity_remaining = 1.0e6
	arena.combat.clear_transient_actors(null)
	await physics(2)
	notices.clear()
	seen_in_notice.clear()
	hazard_requests.clear()
	return arena


func spawn(arena: Node, path: String, offset: Vector3, health_multiplier: float = 1.0, xp: int = 0) -> Node3D:
	# The real director path; instance speed 0 (physics, collisions and bleed
	# stay real). XP 0 unless asked, so a kill never opens a level-up by accident.
	var hero: Node3D = arena.player
	var enemy: Node3D = arena.director.spawn_definition(load(path), {"health_multiplier": health_multiplier, "xp_reward": xp},
		hero.global_position + offset)
	if enemy != null:
		enemy.set("movement_speed", 0.0)
		enemy.connect(&"defeated", _on_notice)
		enemy.connect(&"hazard_requested", _on_hazard_request)
	return enemy


func pin(enemy: Node3D) -> void:
	# Freeze a test body exactly where it stands: without a player reference
	# enemy.gd skips its motion step (no pursuit, no gravity), physics stays.
	enemy.set("player", null)
	enemy.set("knockback_velocity", Vector3.ZERO)


func _on_notice(enemy: Node3D) -> void:
	var id := enemy.get_instance_id()
	notices[id] = int(notices.get(id, 0)) + 1
	seen_in_notice[id] = [enemy.call("get_death_context"), int(enemy.get("death_cause"))]


func _on_hazard_request(definition: HazardDefinition, at: Vector3) -> void:
	hazard_requests.append([definition, at])


func notice_count(id: int) -> int:
	return int(notices.get(id, 0))


func capture(_origin: Vector3, _direction: Vector3, payload: AttackPayload, critical: bool) -> void:
	captured.append([payload, critical])


func marking_payloads(arena: Node) -> Array:
	# Three REAL trigger payloads of the Gunslinger (Powder Mark rank 1); the
	# bullets themselves are discarded before they fly.
	var payloads: Array = []
	arena.player.shot_requested.connect(capture)
	for index in range(3):
		captured.clear()
		arena.player.shot_cooldown = 0.0
		arena.player._perform_attack(Vector3.BACK)
		if not captured.is_empty():
			payloads.append(captured[0][0])
	arena.player.shot_requested.disconnect(capture)
	for bullet: Node in arena.bullets.get_children():
		arena.bullets.remove_child(bullet)
		bullet.queue_free()
	return payloads


func mark(arena: Node, enemy: Node3D, payloads: Array) -> void:
	for payload: AttackPayload in payloads:
		arena.combat.on_projectile_contact(enemy, payload)


func add_wall(arena: Node, center: Vector3, size: Vector3) -> StaticBody3D:
	var body := StaticBody3D.new()
	body.name = "LifecycleWall"
	body.collision_layer = 1
	body.collision_mask = 0
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = size
	shape.shape = box
	body.add_child(shape)
	arena.add_child(body)
	body.global_position = center
	return body


# ------------------------------------------------------------- context --

func _test_context() -> void:
	var at := Vector3(3.5, 0.25, -7.0)
	var context := DeathContext.new(4711, at, DamageSource.MELEE, &"walker")
	check(context.frozen and context.is_valid(), "a new context is frozen and valid")
	check(context.victim_id == 4711 and context.position == at and context.cause == DamageSource.MELEE
		and context.definition_id == &"walker", "it carries exactly the given victim id, point, kind and definition id")
	context.victim_id = 1
	context.position = Vector3.ZERO
	context.cause = DamageSource.NONE
	context.definition_id = &"tank"
	context.frozen = false
	check(context.victim_id == 4711 and context.position == at and context.cause == DamageSource.MELEE
		and context.definition_id == &"walker" and context.frozen, "every later write is refused")
	check(context.writes_refused == 5, "five refused writes counted (%d)" % context.writes_refused)
	context.set("position", Vector3.ONE)
	check(context.position == at and context.writes_refused == 6, "set() is refused too")
	var described := context.describe()
	described["position"] = Vector3(99.0, 0.0, 99.0)
	described["victim_id"] = 1
	check(context.position == at and context.victim_id == 4711 and context.describe() != described,
		"describe() hands out a NEW dictionary; editing it changes nothing")
	var held := context.position
	held.x = 1000.0
	check(context.position == at, "the position getter returns a value copy")
	var bad := DeathContext.new(5, Vector3(INF, 0.0, NAN), DamageSource.PROJECTILE)
	check(bad.position == Vector3.ZERO and bad.is_valid(), "a non-finite death point is sanitised to the origin")
	check(not DeathContext.new().is_valid(), "a context without a victim id is not valid")
	# Every DamageSource kind (NONE .. PASSIVE and an unknown value): the
	# context's predicates are exactly the ONE DamageSource policy.
	for kind in range(DamageSource.NONE, DamageSource.PASSIVE + 2):
		var probe := DeathContext.new(77, Vector3.ZERO, kind)
		check(probe.may_detonate_mark() == DamageSource.may_detonate_mark(kind)
			and probe.may_spread_bleed() == DamageSource.may_spread_bleed(kind)
			and probe.counts_for_soul_harvest() == DamageSource.counts_for_soul_harvest(kind)
			and probe.is_player_attributed() == DamageSource.is_player_attributed(kind),
			"kind %d: the context predicates equal DamageSource" % kind)
	# The policy itself (unchanged by 4a): only own direct damage or own bleed.
	var detonating: Array = []
	for kind in range(DamageSource.NONE, DamageSource.PASSIVE + 1):
		if DamageSource.may_detonate_mark(kind):
			detonating.append(kind)
	check(detonating == [DamageSource.PROJECTILE, DamageSource.MELEE, DamageSource.PRIMARY_BLEED],
		"only PROJECTILE / MELEE / PRIMARY_BLEED may detonate (%s)" % str(detonating))
	check(not DamageSource.may_detonate_mark(DamageSource.POWDER_BLAST) and not DamageSource.may_spread_bleed(DamageSource.INHERITED_BLEED)
		and not DamageSource.counts_for_soul_harvest(DamageSource.PROJECTILE), "the chain-forbidding rules hold")


# --------------------------------------------------------------- queue --

var _handled: Array = []
var _probe_queue: DeferredEffectQueue = null
var _reentry_result := -1
var _gate_open := true
var _entry_read_only := false


func _note_read_only(entry: Dictionary) -> void:
	_entry_read_only = entry.is_read_only()


func _record(entry: Dictionary) -> void:
	_handled.append(int(entry["n"]))


func _record_then_clear(entry: Dictionary) -> void:
	_handled.append(int(entry["n"]))
	if int(entry["n"]) == 1:
		_probe_queue.clear()


func _record_then_close(entry: Dictionary) -> void:
	_handled.append(int(entry["n"]))
	_probe_queue.close()


func _record_then_reenter(entry: Dictionary) -> void:
	_handled.append(int(entry["n"]))
	_reentry_result = _probe_queue.drain(8, _record)


func _record_then_push(entry: Dictionary) -> void:
	_handled.append(int(entry["n"]))
	if int(entry["n"]) == 0:
		_probe_queue.push({"n": 100})


func _record_then_shut(entry: Dictionary) -> void:
	_handled.append(int(entry["n"]))
	_gate_open = false


func _gate() -> bool:
	return _gate_open


var _gate_pushed := false


func _gate_clears() -> bool:
	# A gate is a callback boundary: it clears the queue and still says "go".
	_probe_queue.clear()
	return true


func _gate_clears_then_pushes() -> bool:
	# Clear, then push NEW-epoch work once; always says "go".
	if not _gate_pushed:
		_gate_pushed = true
		_probe_queue.clear()
		_probe_queue.push({"n": 50})
	return true


func _gate_closes() -> bool:
	_probe_queue.close()
	return true


func _filled(capacity: int, count: int) -> DeferredEffectQueue:
	var queue := DeferredEffectQueue.new(capacity)
	for index in range(count):
		queue.push({"n": index})
	return queue


func _test_queue() -> void:
	var queue := _filled(4, 0)
	check(queue.capacity() == 4 and queue.is_empty() and not queue.is_closed() and not queue.is_draining(), "an empty open queue")
	check(DeferredEffectQueue.new(0).capacity() == 1 and DeferredEffectQueue.new(-5).capacity() == 1, "the capacity is at least one")
	var results: Array = []
	for index in range(5):
		results.append(queue.push({"n": index}))
	check(results == [0, 0, 0, 0, DeferredEffectQueue.PUSH_FULL] and queue.size() == 4 and queue.overflowed == 1,
		"four accepted, the fifth refused at the cap (%s)" % str(results))
	check(queue.max_seen == 4 and queue.pushed == 4, "diagnostics count pushes and the peak")
	# Read-only entries and copied snapshots.
	var source := {"n": 9}
	var copy_queue := DeferredEffectQueue.new(2)
	copy_queue.push(source)
	source["n"] = 10
	var snapshot := copy_queue.snapshot()
	check(int(snapshot[0]["n"]) == 9, "push copies the entry (a later edit of the caller's dictionary changes nothing)")
	snapshot[0]["n"] = 11
	check(int(copy_queue.snapshot()[0]["n"]) == 9, "snapshot() returns new copies")
	_entry_read_only = false
	copy_queue.drain(1, _note_read_only)
	check(_entry_read_only, "a handler receives a read-only entry")
	# FIFO and the budget.
	_handled.clear()
	var done := queue.drain(3, _record)
	check(done == 3 and _handled == [0, 1, 2] and queue.size() == 1, "drain(3) handles the three oldest in FIFO order (%s)" % str(_handled))
	check(queue.drain(0, _record) == 0 and queue.drain(5, Callable()) == 0 and queue.size() == 1,
		"a zero budget or an invalid handler drains nothing")
	_handled.clear()
	queue.drain(10, _record)
	check(_handled == [3] and queue.is_empty() and queue.drained == 4, "the rest drains later, nothing is lost or repeated")
	# The gate is asked before EVERY entry (no catch-up after it closes).
	_probe_queue = _filled(8, 5)
	_handled.clear()
	_gate_open = true
	done = _probe_queue.drain(4, _record_then_shut, _gate)
	check(done == 1 and _handled == [0] and _probe_queue.size() == 4,
		"a gate closed by an entry stops the drain before the next one (%d done)" % done)
	_gate_open = false
	check(_probe_queue.drain(4, _record, _gate) == 0 and _probe_queue.size() == 4, "a closed gate handles nothing")
	_gate_open = true
	_handled.clear()
	check(_probe_queue.drain(4, _record, _gate) == 4 and _handled == [1, 2, 3, 4], "reopened: the waiting entries follow in order")
	# Regression: clear()/close() INSIDE the gate (which then returns true).
	# The drain must re-check before popping: no Nil pop, no stuck guard.
	_probe_queue = _filled(8, 3)
	_handled.clear()
	done = _probe_queue.drain(4, _record, _gate_clears)
	check(done == 0 and _handled.is_empty() and _probe_queue.is_empty() and _probe_queue.dropped == 3,
		"a gate that clears and returns true pops nothing (%d done, %s)" % [done, str(_handled)])
	check(not _probe_queue.is_draining() and _probe_queue.drained == 0, "the draining guard is released after a clear in the gate")
	check(_probe_queue.push({"n": 7}) == DeferredEffectQueue.PUSH_OK and _probe_queue.drain(4, _record) == 1 and _handled == [7],
		"the queue keeps working after a clear in the gate")
	_probe_queue = _filled(8, 3)
	_handled.clear()
	_gate_pushed = false
	done = _probe_queue.drain(4, _record, _gate_clears_then_pushes)
	check(done == 0 and _handled.is_empty() and _probe_queue.size() == 1 and not _probe_queue.is_draining(),
		"work pushed under the NEW epoch inside the gate waits for the next drain (%d done)" % done)
	done = _probe_queue.drain(4, _record, _gate_clears_then_pushes)
	check(done == 1 and _handled == [50] and _probe_queue.is_empty(), "the next drain handles it, once")
	_probe_queue = _filled(8, 2)
	_handled.clear()
	done = _probe_queue.drain(4, _record, _gate_closes)
	check(done == 0 and _handled.is_empty() and _probe_queue.is_closed() and _probe_queue.is_empty()
		and not _probe_queue.is_draining(), "a gate that closes and returns true pops nothing")
	_probe_queue.reopen()
	check(_probe_queue.push({"n": 8}) == DeferredEffectQueue.PUSH_OK and _probe_queue.drain(1, _record) == 1 and _handled == [8],
		"reopened after a close in the gate: new work drains normally")
	# Reentrant drain.
	_probe_queue = _filled(8, 3)
	_handled.clear()
	_reentry_result = -1
	done = _probe_queue.drain(1, _record_then_reenter)
	check(done == 1 and _reentry_result == 0 and _probe_queue.reentrant_drains == 1 and _probe_queue.size() == 2,
		"a drain started inside a handler is refused (%d)" % _reentry_result)
	check(not _probe_queue.is_draining(), "the draining flag is released afterwards")
	# Clear during a drain: the current entry finishes, nothing after it runs.
	_probe_queue = _filled(8, 5)
	_handled.clear()
	done = _probe_queue.drain(4, _record_then_clear)
	check(done == 2 and _handled == [0, 1] and _probe_queue.is_empty() and _probe_queue.dropped == 3,
		"clear() inside entry 1 stops the drain; the three later entries are dropped unexecuted (%s)" % str(_handled))
	# Close during a drain.
	_probe_queue = _filled(8, 3)
	_handled.clear()
	done = _probe_queue.drain(4, _record_then_close)
	check(done == 1 and _probe_queue.is_closed() and _probe_queue.is_empty(), "close() inside a handler stops the drain too")
	check(_probe_queue.push({"n": 5}) == DeferredEffectQueue.PUSH_CLOSED and _probe_queue.refused_closed == 1 and _probe_queue.is_empty(),
		"a closed queue refuses pushes")
	check(_probe_queue.close() == 0 and _probe_queue.close() == 0 and _probe_queue.is_closed(), "close() is idempotent")
	_probe_queue.reopen()
	check(not _probe_queue.is_closed() and _probe_queue.push({"n": 6}) == DeferredEffectQueue.PUSH_OK, "reopen() accepts again")
	var clears_before := _probe_queue.clears
	check(_probe_queue.clear() == 1 and _probe_queue.clear() == 0 and _probe_queue.clear() == 0
		and _probe_queue.clears == clears_before + 3 and _probe_queue.is_empty(), "clear() is idempotent")
	# Push from a handler appends to the tail, same capacity.
	_probe_queue = _filled(3, 3)
	_handled.clear()
	done = _probe_queue.drain(8, _record_then_push)
	check(done == 4 and _handled == [0, 1, 2, 100], "a push from a handler is handled after the older entries (%s)" % str(_handled))
	# remove_where / any_where / take_all.
	var mixed := _filled(8, 6)
	check(mixed.any_where(func(entry: Dictionary) -> bool: return int(entry["n"]) == 4), "any_where finds an entry")
	check(not mixed.any_where(func(entry: Dictionary) -> bool: return int(entry["n"]) == 40), "any_where reports a miss")
	var removed := mixed.remove_where(func(entry: Dictionary) -> bool: return int(entry["n"]) % 2 == 0)
	var order: Array = []
	for entry: Dictionary in mixed.snapshot():
		order.append(int(entry["n"]))
	check(removed == 3 and order == [1, 3, 5] and mixed.dropped == 3, "remove_where drops (never runs) and keeps the order (%s)" % str(order))
	var batch := mixed.take_all()
	check(batch.size() == 3 and mixed.is_empty() and int(batch[0]["n"]) == 1, "take_all hands over the whole FIFO once")
	check(mixed.take_all().is_empty(), "a second take_all is empty")
	# Separate instances (Powder Marks vs HazardField) never share capacity.
	var blasts := DeferredEffectQueue.new(PowderMarks.MAX_QUEUE)
	var puddles := DeferredEffectQueue.new(16)
	for index in range(40):
		puddles.push({"n": index})
	for index in range(PowderMarks.MAX_QUEUE):
		blasts.push({"n": index})
	check(puddles.size() == 16 and puddles.overflowed == 24 and blasts.size() == PowderMarks.MAX_QUEUE and blasts.overflowed == 0,
		"a flood of puddle requests never takes a blast slot")
	check(blasts.push({"n": 99}) == DeferredEffectQueue.PUSH_FULL and blasts.overflowed == 1, "the blast queue overflows only on its own")
	var diagnostics := blasts.diagnostics()
	diagnostics["size"] = 0
	check(blasts.size() == PowderMarks.MAX_QUEUE and int(blasts.diagnostics()["capacity"]) == PowderMarks.MAX_QUEUE,
		"diagnostics() is a new dictionary")
	# The production owners really use separate kernels with their own caps.
	var model := PowderMarks.new()
	check(int(model.queue_diagnostics()["capacity"]) == PowderMarks.MAX_QUEUE, "PowderMarks owns a 32-entry kernel")
	model.clear()
	model.clear()
	check(model.pending_count() == 0 and int(model.queue_diagnostics()["clears"]) == 2, "PowderMarks.clear() is idempotent")
	var field: Node3D = (load(HAZARD_FIELD_PATH) as GDScript).new()
	check(int(field.call("request_queue_diagnostics")["capacity"]) == 16, "HazardField owns its own 16-entry kernel")
	field.free()


# --------------------------------------------------------------- death --

var _mover_offset := Vector3.ZERO


func _rehit(enemy: Node3D) -> void:
	# A listener that hits the corpse again inside `defeated` (reentry).
	# Step 7 scale contract (Changed-Contracts-DE.md "Fix07"): the legacy 50.0
	# re-hit is x100 like every enemy HP (Enemy.health = authored max_health x
	# health_multiplier, Walker 100), so it stays a lethal-size re-hit.
	enemy.call("take_attributed_hit", 5000.0, DamageSource.PROJECTILE)
	enemy.call("take_hit", 5000.0)


func _move_corpse(enemy: Node3D) -> void:
	enemy.global_position += _mover_offset


func _test_death() -> void:
	var arena: Node = await new_arena(GUNSLINGER)
	var walker := spawn(arena, WALKER, Vector3(4.0, 0.0, 2.0), 3.0, 1)
	await physics(2)
	pin(walker)
	var id := walker.get_instance_id()
	var death_point := walker.global_position
	check(walker.call("get_death_context") == null, "a living enemy has no death context")
	var kills_before: int = arena.kill_count
	var drops_before: int = arena.shards.model.drops
	var procs_before: int = arena.combat.death_procs_handled
	walker.connect(&"defeated", _rehit)
	# Several hits in one step: the first ones survive, one kills, the rest
	# reach a corpse; the listener re-hits the corpse from inside `defeated`.
	# Step 7 scale contract (Fix07): Walker x3 is 300 HP (was 3), each hit 100.0
	# (was 1.0); the THIRD hit is still the exactly-lethal one.
	var results: Array = []
	for index in range(5):
		results.append(bool(walker.call("take_attributed_hit", 100.0, DamageSource.PROJECTILE)))
	var lethal := results.count(true)
	check(lethal == 1, "exactly one of five hits in one step is lethal (%s)" % str(results))
	check(notice_count(id) == 1, "ONE `defeated` notice despite the reentrant listener (%d)" % notice_count(id))
	var context: DeathContext = walker.call("get_death_context")
	check(context != null and context.victim_id == id and flat_near(context.position, death_point)
		and context.cause == DamageSource.PROJECTILE and context.definition_id == &"walker",
		"the frozen context: victim id, death point, PROJECTILE, walker")
	var seen: Array = seen_in_notice.get(id, [null, -1])
	check(seen[0] == context and int(seen[1]) == DamageSource.PROJECTILE,
		"the context and death_cause already existed when `defeated` fired")
	check(walker.call("get_death_context") == context, "the reentrant hits never replaced the context")
	check(int(arena.kill_count) == kills_before + 1 and int(arena.combat.death_procs_handled) == procs_before + 1,
		"one kill and one proc claim")
	check(int(arena.shards.model.drops) == drops_before + 1, "one shard drop for the XP-carrying kill")
	# A repeated Arena notice (duplicate signal) is refused by the existing dedupe.
	arena.on_enemy_defeated(walker)
	arena.combat.on_kill_accepted(walker)
	check(int(arena.kill_count) == kills_before + 1 and int(arena.combat.death_procs_handled) == procs_before + 1
		and int(arena.shards.model.drops) == drops_before + 1, "a duplicated notice changes nothing (Arena dedupe + proc claim)")
	# Moving and then freeing the corpse never moves the frozen point.
	walker.global_position += Vector3(12.0, 0.0, -9.0)
	check(flat_near(context.position, death_point) and flat_near((walker.call("get_death_context") as DeathContext).position, death_point),
		"moving the corpse leaves the frozen death point where it died")
	walker.free()
	check(not is_instance_valid(walker) and flat_near(context.position, death_point) and context.victim_id == id,
		"the held context stays readable after the node is freed")
	# The Arena drops the shard at the FROZEN point even when an earlier
	# listener moved the corpse before the Arena ran.
	var second := spawn(arena, WALKER, Vector3(-4.0, 0.0, 3.0), 1.0, 1)
	await physics(2)
	pin(second)
	var second_point := second.global_position
	# Re-order: the mover must run BEFORE the Arena's own connection.
	var arena_notice := Callable(arena, &"on_enemy_defeated")
	second.disconnect(&"defeated", arena_notice)
	_mover_offset = Vector3(6.0, 0.0, 6.0)
	second.connect(&"defeated", _move_corpse)
	second.connect(&"defeated", arena_notice)
	var records_before: int = arena.shards.model.drops
	# Step 7 scale contract (Fix07): 50.0 -> 5000.0 against the 100 HP Walker.
	second.call("take_attributed_hit", 5000.0, DamageSource.PROJECTILE)
	check(int(arena.shards.model.drops) == records_before + 1, "the second kill dropped one shard")
	# The newest shard record's drop point ("home", MutationShardModel.drop).
	var newest_id := -1
	var newest_home := Vector3.INF
	for record: Variant in arena.shards.model.records():
		var entry := record as Dictionary
		if int(entry.get("id", -1)) > newest_id:
			newest_id = int(entry.get("id", -1))
			newest_home = entry.get("home", Vector3.INF) as Vector3
	var frozen_second: DeathContext = second.call("get_death_context")
	check(frozen_second != null and flat_near(frozen_second.position, second_point)
		and not flat_near(second.global_position, second_point), "the corpse moved, its context did not")
	check(flat_near(controller_death_context(second, DamageSource.PROJECTILE).position, second_point),
		"the Arena's drop origin (death_context_of) is the frozen point, not the moved corpse")
	check(newest_id >= 0 and flat_near(newest_home, second_point, 0.01),
		"the shard was dropped at the frozen death point (%s vs %s)" % [str(newest_home), str(second_point)])
	# The adapter for a hand-emitted notice (no lethal hit): a snapshot now.
	var manual := spawn(arena, WALKER, Vector3(2.0, 0.0, -5.0), 5.0)
	await physics(2)
	pin(manual)
	var adapted := controller_death_context(manual, DamageSource.NONE)
	check(manual.call("get_death_context") == null and adapted.victim_id == manual.get_instance_id()
		and flat_near(adapted.position, manual.global_position) and adapted.definition_id == &"walker",
		"a hand-made notice gets a fresh snapshot of the same victim (thin adapter)")
	check(adapted.cause == DamageSource.NONE and controller_death_context(manual, DamageSource.MELEE).cause == DamageSource.MELEE,
		"without a genuine death the adapter uses the given legacy kind")
	await _test_rewritten_death(arena)


# A `defeated` listener attached BEFORE the Arena that moves the corpse AND
# rewrites the legacy death_cause (regression: the frozen facts of a genuine
# lethal hit must win for every consumer).
func _rewrite_death(enemy: Node3D) -> void:
	enemy.global_position += _mover_offset
	enemy.set("death_cause", DamageSource.PASSIVE)


func _test_rewritten_death(arena: Node) -> void:
	check(bool(arena.player.apply_upgrade(&"powder_mark")), "Powder Mark rank 1 applies (rewritten death)")
	var payloads := marking_payloads(arena)
	var marks: PowderMarks = arena.combat.powder_marks
	var victim := spawn(arena, WALKER, Vector3(-3.0, 0.0, -6.0), 5.0, 1)
	await physics(2)
	pin(victim)
	mark(arena, victim, payloads)
	check(marks.is_marked(victim), "a marked walker for the rewritten-death case")
	var point := victim.global_position
	var arena_notice := Callable(arena, &"on_enemy_defeated")
	victim.disconnect(&"defeated", arena_notice)
	_mover_offset = Vector3(7.0, 0.0, -5.0)
	victim.connect(&"defeated", _rewrite_death)
	victim.connect(&"defeated", arena_notice)
	var queued_before := marks.explosions_queued
	var without_before := marks.marks_consumed_without_blast
	var direct_before: int = arena.direct_weapon_kills
	var kills_before: int = arena.kill_count
	var drops_before: int = arena.shards.model.drops
	check(bool(victim.call("take_attributed_hit", 5000.0, DamageSource.PROJECTILE)), "the PROJECTILE hit is lethal")
	var frozen: DeathContext = victim.call("get_death_context")
	check(int(victim.get("death_cause")) == DamageSource.PASSIVE and not flat_near(victim.global_position, point),
		"the listener really rewrote the legacy kind and moved the corpse")
	check(frozen != null and frozen.cause == DamageSource.PROJECTILE and flat_near(frozen.position, point),
		"the frozen context keeps PROJECTILE and the death point")
	var resolved := controller_death_context(victim, int(victim.get("death_cause")))
	check(resolved == frozen, "death_context_of returns the genuine frozen context, not a rewritten copy")
	check(int(arena.kill_count) == kills_before + 1 and int(arena.direct_weapon_kills) == direct_before + 1,
		"the Arena classified the kill from the frozen kind (direct weapon kill)")
	check(marks.explosions_queued == queued_before + 1 and marks.marks_consumed_without_blast == without_before,
		"the Powder Mark blast is still queued (frozen PROJECTILE may detonate)")
	var pending := marks._queue.snapshot()
	check(not pending.is_empty() and flat_near(pending[pending.size() - 1]["position"] as Vector3, point),
		"the blast is queued at the frozen death point, not at the moved corpse")
	check(int(arena.shards.model.drops) == drops_before + 1 and flat_near(newest_shard_home(arena), point),
		"the shard drops at the frozen death point")
	# The legacy adapter with a rewritten cause cannot override a genuine context.
	marks.on_kill_accepted(victim, DamageSource.PASSIVE)
	check(marks.explosions_queued == queued_before + 1, "a repeated legacy notice adds no blast (mark consumed once)")
	await physics(3)


func controller_death_context(enemy: Node3D, cause: int) -> DeathContext:
	# CombatController.death_context_of, reached through the runtime-loaded
	# script (see the constants: never named at compile time here).
	var script := load(COMBAT_CONTROLLER_PATH) as GDScript
	return script.call(&"death_context_of", enemy, cause) as DeathContext


func newest_shard_home(arena: Node) -> Vector3:
	# The newest shard record's drop point ("home", MutationShardModel.drop).
	var newest_id := -1
	var newest_home := Vector3.INF
	for record: Variant in arena.shards.model.records():
		var entry := record as Dictionary
		if int(entry.get("id", -1)) > newest_id:
			newest_id = int(entry.get("id", -1))
			newest_home = entry.get("home", Vector3.INF) as Vector3
	return newest_home


# --------------------------------------------------------------- batch --
# Regression: HazardField's flush detaches its batch (take_all) and then
# creates node after node. Each creation is a callback boundary; a clear,
# close or kind eviction issued from it must invalidate the REST of the
# detached batch (no revival by a reopen or a later deferred flush), while
# pushes and nested flushes keep the normal order and budgets.

func batch_field(action: StringName, definition: HazardDefinition) -> Node3D:
	var field: Node3D = (load(HAZARD_BATCH_PROBE_PATH) as GDScript).new()
	root.add_child(field)
	field.set("action", action)
	field.set("push_definition", definition)
	field.set("push_position", Vector3(60.0, 0.0, 60.0))
	return field


func request_three(field: Node3D, definition: HazardDefinition) -> bool:
	var accepted := true
	for index in range(3):
		accepted = bool(field.call("request_hazard", definition, Vector3(30.0 + float(index) * 6.0, 0.0, 30.0))) and accepted
	return accepted


func created(field: Node3D) -> int:
	return int(field.get("hazards_created"))


func invalidated(field: Node3D) -> int:
	return int(field.get("requests_invalidated"))


func live_nodes(field: Node3D) -> int:
	var count := 0
	for child: Node in field.get_children():
		if not child.is_queued_for_deletion():
			count += 1
	return count


func _test_batch() -> void:
	var definition: HazardDefinition = (load(BLOATED) as EnemyDefinition).death_hazard
	check(definition != null, "the Bloated death hazard definition loads")
	# Normal end-of-frame flush: all three requests become hazards.
	var plain := batch_field(&"", definition)
	check(request_three(plain, definition) and int(plain.call("pending_count")) == 3, "three requests pending")
	await frames(2)
	check(created(plain) == 3 and invalidated(plain) == 0 and int(plain.call("pending_count")) == 0,
		"the deferred end-of-frame flush creates the whole batch (%d)" % created(plain))
	plain.free()
	# clear_all() after the first creation (real deferred flush).
	var cleared := batch_field(&"clear", definition)
	request_three(cleared, definition)
	await frames(2)
	check(int(cleared.get("action_runs")) == 1 and created(cleared) == 1,
		"clear_all() inside the batch: only the first hazard was created (%d)" % created(cleared))
	check(invalidated(cleared) == 2 and live_nodes(cleared) == 0, "the rest of the detached batch is invalidated, the field empty")
	await frames(2)
	cleared.call("flush_now")
	check(created(cleared) == 1 and int(cleared.get("create_calls")) == 1, "no stale or later flush revives the cleared requests")
	cleared.free()
	# accepting = false after the first creation.
	var closed := batch_field(&"close", definition)
	request_three(closed, definition)
	await frames(2)
	check(created(closed) == 1 and invalidated(closed) == 2 and not bool(closed.get("accepting")),
		"closing inside the batch invalidates the rest (%d created)" % created(closed))
	closed.set("accepting", true)
	closed.call("flush_now")
	await frames(2)
	check(created(closed) == 1 and int(closed.call("pending_count")) == 0, "reopening later never revives them")
	closed.free()
	# Close then reopen inside the same callback.
	var reopened := batch_field(&"close_reopen", definition)
	request_three(reopened, definition)
	await frames(2)
	check(created(reopened) == 1 and invalidated(reopened) == 2 and bool(reopened.get("accepting")),
		"close + reopen inside the batch still invalidates the rest (%d created)" % created(reopened))
	reopened.free()
	# Clear, then push NEW work inside the callback: the old rest stays
	# invalidated, the new request waits for its own (next) flush, created once.
	var refilled := batch_field(&"clear_reopen_push", definition)
	request_three(refilled, definition)
	await frames(2)
	check(created(refilled) == 2 and invalidated(refilled) == 2 and int(refilled.call("pending_count")) == 0,
		"after a clear only the NEW request is created, by its own flush (%d created)" % created(refilled))
	refilled.free()
	# evict_kind() of the batch's kind after the first creation.
	var evicted := batch_field(&"evict", definition)
	request_three(evicted, definition)
	await frames(2)
	check(created(evicted) == 1 and invalidated(evicted) == 2,
		"evict_kind() inside the batch drops the rest of that kind (%d created)" % created(evicted))
	evicted.free()
	# A push from the callback (same epoch): the batch completes, the new
	# request belongs to the NEXT flush.
	var pushed := batch_field(&"push", definition)
	request_three(pushed, definition)
	pushed.call("flush_now")
	check(created(pushed) == 3 and invalidated(pushed) == 0 and int(pushed.call("pending_count")) == 1,
		"a push inside the batch waits for the next flush; the batch completes (%d created)" % created(pushed))
	await frames(2)
	check(created(pushed) == 4 and int(pushed.call("pending_count")) == 0, "the deferred flush creates the pushed request once")
	pushed.free()
	# A nested flush_now() from the callback (reentrant flush).
	var nested := batch_field(&"nested_flush", definition)
	request_three(nested, definition)
	nested.call("flush_now")
	check(created(nested) == 4 and invalidated(nested) == 0 and int(nested.call("pending_count")) == 0,
		"a nested flush creates its own request; the outer batch still completes (%d created)" % created(nested))
	await frames(2)
	check(created(nested) == 4, "nothing is created twice by the later deferred flush")
	nested.free()


# ------------------------------------------------------------- removal --

func _test_removal() -> void:
	var arena: Node = await new_arena(GUNSLINGER)
	check(bool(arena.player.apply_upgrade(&"powder_mark")), "Powder Mark rank 1 applies")
	var payloads := marking_payloads(arena)
	check(payloads.size() == 3, "three real Powder Mark trigger payloads")
	var marks: PowderMarks = arena.combat.powder_marks
	var kills_before: int = arena.kill_count
	var procs_before: int = arena.combat.death_procs_handled
	var hazard_received: int = arena.hazards.requests_received
	# 1. Distance cleanup (the enemy's own physics step).
	var far := spawn(arena, BLOATED, Vector3(3.0, 0.0, 0.0), 5.0)
	await physics(2)
	mark(arena, far, payloads)
	check(marks.is_marked(far), "a marked Bloated for distance cleanup")
	var far_id := far.get_instance_id()
	far.global_position = arena.player.global_position + Vector3(float(far.get("despawn_distance")) + 5.0, 0.0, 0.0)
	await physics(3)
	check(not is_instance_valid(far) or far.is_queued_for_deletion(), "distance cleanup freed it")
	check(notice_count(far_id) == 0 and int(arena.kill_count) == kills_before, "distance cleanup: no `defeated`, no kill")
	# 2. Cap replacement (make_room_for_special: the farthest ordinary enemy).
	var near_one := spawn(arena, BLOATED, Vector3(2.0, 0.0, 2.0), 5.0)
	var far_one := spawn(arena, BLOATED, Vector3(30.0, 0.0, 0.0), 5.0)
	await physics(2)
	pin(near_one)
	pin(far_one)
	mark(arena, far_one, payloads)
	var far_one_id := far_one.get_instance_id()
	var saved_cap: int = arena.director.max_enemies
	arena.director.max_enemies = arena.enemies.get_child_count()
	check(bool(arena.director.make_room_for_special()), "cap replacement made room")
	arena.director.max_enemies = saved_cap
	check(not is_instance_valid(far_one) or not far_one.is_inside_tree(), "cap replacement removed the farthest Bloated")
	check(notice_count(far_one_id) == 0 and int(arena.kill_count) == kills_before, "cap replacement: no `defeated`, no kill")
	# 3. Crowd thinning (boss pressure, off-screen and far).
	var thinned := spawn(arena, BLOATED, Vector3(-40.0, 0.0, 0.0), 5.0)
	await physics(2)
	pin(thinned)
	var thinned_id := thinned.get_instance_id()
	arena.director.set_event_pressure(true, 1.0, 1, 0)
	var removed_count: int = arena.director.thin_crowd(4, 20.0)
	arena.director.set_event_pressure(false)
	check(removed_count >= 1 and (not is_instance_valid(thinned) or not thinned.is_inside_tree()), "crowd thinning removed the far Bloated")
	check(notice_count(thinned_id) == 0 and int(arena.kill_count) == kills_before, "thinning: no `defeated`, no kill")
	# 4. Travel clean-up of the rest (the near Bloated included).
	var traveller := near_one
	var traveller_id := traveller.get_instance_id()
	mark(arena, traveller, payloads)
	arena.travel.debug_enabled = true
	check(bool(arena.travel.debug_travel_now(true)), "travel starts")
	await frames(10)
	check(not is_instance_valid(traveller) or not traveller.is_inside_tree(), "travel clean-up removed the Bloated")
	check(notice_count(traveller_id) == 0, "travel clean-up: no `defeated`")
	# Nothing of a death happened anywhere.
	await physics(3)
	await frames(3)
	check(int(arena.kill_count) == kills_before and int(arena.combat.death_procs_handled) == procs_before,
		"no kill and no proc claim from any removal")
	check(hazard_requests.is_empty() and int(arena.hazards.requests_received) == hazard_received
		and arena.hazards.live_hazards().is_empty(), "no hazard request and no puddle from any removal")
	check(marks.explosions_queued == 0 and marks.pending_count() == 0, "no Powder Mark explosion from any removal")
	for removed: Variant in [far, far_one, thinned, traveller]:
		if is_instance_valid(removed):
			check((removed as Node).call("get_death_context") == null, "a removed enemy never carries a death context")


# ------------------------------------------------------------- sources --

func _test_sources() -> void:
	var arena: Node = await new_arena(GUNSLINGER)
	check(bool(arena.player.apply_upgrade(&"powder_mark")), "Powder Mark rank 1 applies")
	var payloads := marking_payloads(arena)
	check(payloads.size() == 3, "three real Powder Mark trigger payloads")
	var marks: PowderMarks = arena.combat.powder_marks
	var kinds: Array[int] = []
	for kind in range(DamageSource.NONE, DamageSource.PASSIVE + 1):
		kinds.append(kind)
	for kind in kinds:
		var victim := spawn(arena, WALKER, Vector3(-3.0 + float(kind) * 0.1, 0.0, 6.0 + float(kind) * 1.4), 1.0)
		await physics(1)
		pin(victim)
		mark(arena, victim, payloads)
		var queued_before := marks.explosions_queued
		var without_before := marks.marks_consumed_without_blast
		var soul_before: int = arena.combat.soul_kills_reported
		# Step 7 scale contract (Fix07): 50.0 -> 5000.0 against the 100 HP Walker.
		var killed := bool(victim.call("take_attributed_hit", 5000.0, kind))
		var context: DeathContext = victim.call("get_death_context")
		check(killed and context != null and context.cause == kind, "kind %d: a real death with a frozen kind" % kind)
		var blasted := marks.explosions_queued == queued_before + 1
		check(blasted == DamageSource.may_detonate_mark(kind)
			and (blasted or marks.marks_consumed_without_blast == without_before + 1),
			"kind %d: the mark %s" % [kind, "explodes" if DamageSource.may_detonate_mark(kind) else "is consumed without a blast"])
		var soul_counted := int(arena.combat.soul_kills_reported) == soul_before + 1
		check(soul_counted == (DamageSource.counts_for_soul_harvest(kind) and arena.player.has_method("register_scythe_kill")),
			"kind %d: Soul Harvest counting follows the policy" % kind)
		# Drain so the next kind starts from an empty queue.
		await physics(2)
	check(marks.pending_count() == 0, "every queued blast resolved")


# ------------------------------------------------------------ geometry --

func _test_geometry() -> void:
	# Pure boundary first.
	check(EffectQueriesScript.within_flat_reach(Vector3.ZERO, Vector3(3.0, 0.0, 4.0), 5.0), "planar distance == reach is inside")
	check(not EffectQueriesScript.within_flat_reach(Vector3.ZERO, Vector3(3.0, 0.0, 4.0001), 5.0), "just beyond is outside")
	check(EffectQueriesScript.within_flat_reach(Vector3.ZERO, Vector3(3.0, 40.0, 4.0), 5.0), "height is never part of the planar test")
	var puddle: Node3D = (load(PUDDLE_PATH) as GDScript).new()
	var definition: HazardDefinition = (load(BLOATED) as EnemyDefinition).death_hazard
	puddle.call("configure", definition, 1)
	root.add_child(puddle)
	puddle.global_position = Vector3(10.0, 0.0, -4.0)
	var reach := definition.radius + definition.contact_margin
	var agree := true
	for step_x in range(-12, 13):
		for step_z in range(-12, 13):
			var point := Vector3(10.0 + float(step_x) * 0.25, 0.3, -4.0 + float(step_z) * 0.25)
			agree = agree and bool(puddle.call("contains_point", point)) \
				== EffectQueriesScript.within_flat_reach(puddle.global_position, point, reach)
	check(agree, "the puddle's circle contact test equals the shared planar primitive on a 25 x 25 grid")
	check(bool(puddle.call("contains_point", puddle.global_position + Vector3(reach, 0.0, 0.0)))
		and not bool(puddle.call("contains_point", puddle.global_position + Vector3(reach + 0.001, 0.0, 0.0))),
		"the puddle keeps its inclusive radius + contact margin boundary")
	puddle.free()
	# Real bodies.
	var arena: Node = await new_arena(GUNSLINGER)
	var hero: Node3D = arena.player
	var center := hero.global_position + Vector3(6.0, 0.0, 0.0)
	var radius := 1.5
	# Layout around the centre (6, 0) from the player (walker radius 0.45):
	#   inside   (6, 1.8)     1.8 m  <= 1.5 + 0.45
	#   outside  (6, -2.2)    2.2 m  >  1.95
	#   walled   (7.8, 0)     1.8 m, a wall at x = 7.2 between it and the centre
	#   high     (5, 0.6)     1.17 m planar, lifted 1.7 m (> 1.5 m gap)
	#   doubled  (5.2, -0.9)  1.2 m, a SECOND collision shape on the same body
	#   source   (6, 0)       the effect's own source (excluded)
	var inside := spawn(arena, WALKER, Vector3(6.0, 0.0, 1.8), 10.0)
	var outside := spawn(arena, WALKER, Vector3(6.0, 0.0, -2.2), 10.0)
	var walled := spawn(arena, WALKER, Vector3(7.8, 0.0, 0.0), 10.0)
	var high := spawn(arena, WALKER, Vector3(5.0, 0.0, 0.6), 10.0)
	var doubled := spawn(arena, WALKER, Vector3(5.2, 0.0, -0.9), 10.0)
	var source := spawn(arena, WALKER, Vector3(6.0, 0.0, 0.0), 10.0)
	for body: Node3D in [inside, outside, walled, high, doubled, source]:
		pin(body)
	add_wall(arena, center + Vector3(1.2, 1.5, 0.0), Vector3(0.1, 3.0, 1.0))
	await physics(3)
	high.global_position += Vector3.UP * 1.7
	# A second collider on one body (e.g. a wide variant's extra shape).
	var extra := CollisionShape3D.new()
	var capsule := CapsuleShape3D.new()
	capsule.radius = 0.3
	capsule.height = 1.2
	extra.shape = capsule
	extra.position = Vector3(0.15, 0.9, 0.0)
	doubled.add_child(extra)
	await physics(3)
	var queries := EffectQueriesScript.new()
	var space := hero.get_world_3d().direct_space_state
	var found := queries.area_targets(space, center, radius, 24, PowderMarks.MAX_VERTICAL_GAP, source.get_instance_id())
	check(found.has(inside), "1.8 m away: inside 1.5 m + the 0.45 m body radius")
	check(not found.has(outside), "2.2 m away: beyond radius + body radius")
	check(not found.has(walled), "behind a wall: the world ray blocks it")
	check(queries.area_rejected_sight >= 1, "the wall rejection was a sight rejection")
	check(not found.has(high), "1.7 m above the centre: beyond the 1.5 m height gap")
	check(found.count(doubled) == 1, "a body with two colliders is selected exactly once")
	check(not found.has(source), "the effect's own source is excluded")
	var all := queries.area_targets(space, center, radius, 24, PowderMarks.MAX_VERTICAL_GAP)
	check(all.has(source), "without an exclusion the source would be a target")
	var bounded := queries.area_targets(space, center, 3.0, 2, 10.0)
	check(bounded.size() <= 2 and queries.last_raw_results <= 2, "the explicit candidate bound holds (%d)" % bounded.size())
	check(queries.area_targets(null, center, radius, 24, 1.5).is_empty() and queries.area_targets(space, center, radius, 0, 1.5).is_empty(),
		"no space or no candidate budget selects nothing")
	# Selection never deals damage.
	check(near(float(inside.get("health")), float(inside.get("max_health"))) and not bool(inside.get("is_dead")),
		"target selection is side-effect free")
	# A dead body is never selected.
	# Step 7 scale contract (Fix07): Walker x10 is 1000 HP (was 10); the legacy
	# 1000.0 hit is x100 so the corpse case keeps its overkill margin instead
	# of an exact-zero kill.
	inside.call("take_attributed_hit", 100000.0, DamageSource.PROJECTILE)
	await physics(1)
	var after := queries.area_targets(space, center, radius, 24, PowderMarks.MAX_VERTICAL_GAP)
	check(not after.has(inside), "a corpse is never an area target")
