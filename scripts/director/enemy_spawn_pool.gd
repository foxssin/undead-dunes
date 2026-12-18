extends RefCounted

# ---------------------------------------------------------------------------
# ENEMY SPAWN POOL (EXPERIMENT, OPT-IN, NOT USED BY THE GAME)
#
# A bounded, per-type object pool for the PLAIN enemy scene
# (scenes/enemies/enemy.tscn + scripts/enemies/enemy.gd), measured by
# tests/regression/enemy_spawn_pool.gd in an isolated arena. Nothing in the
# live game references this file; SpawnDirector keeps instantiating and
# freeing enemies exactly as before. No user-visible strings: every text here
# is a debug reason for logs.
#
# LIFECYCLE
#   register_type(id, definition, capacity, visual_callback)
#       Explicit opt-in per type. Refused unless the definition uses the plain
#       scene (definition.scene null or enemy.tscn), is not a boss and carries
#       no module other than melee_attack / flesh_throw (both are torn down by
#       enemy.gd _exit_tree, verified by the test). A probe instance verifies
#       the scene root runs exactly enemy.gd and the scene has no persisted
#       signal connections (they would not survive the script reset).
#   acquire(id, config) -> handle (int > 0) or 0
#       Takes the OLDEST idle shell released in an EARLIER process frame
#       (one-frame quarantine: deferred calls of the previous life, e.g. the
#       death's ContactArea.set_deferred("monitoring", false), are flushed
#       onto the detached shell BEFORE it is restored), restores the scene
#       snapshot, re-attaches a FRESH enemy.gd instance (every member back to
#       its initializer), request_ready(), assigns the definition and
#       configure_spawn(), then calls the visual callback. Without an
#       eligible idle shell a new one is instantiated (an "allocation").
#       The caller sets the position and add_child()s the node (as the
#       director does).
#   lookup(handle) -> Node3D or null
#       Verified on every call: live lease, same generation, node valid, not
#       queued for deletion, script attached. A handle is a pool-unique,
#       never-reused integer; a released / superseded handle stays dead even
#       when the same node is leased again.
#   release(handle) -> RELEASED or a REFUSED_* code (see RESULT_NAMES)
#       Refuses (lease kept, nothing changed): during a physics frame, inside
#       the enemy's own hit transaction (e.g. from a `defeated` listener),
#       with an external signal connection in or out of the subtree (incl.
#       SceneTreeTimer / Timer callbacks into it), a runtime group, a replaced
#       script or a changed scene structure. The only exempt incoming
#       connections are verified engine bookkeeping (_engine_connection): a
#       native signal of EXACTLY the PhysicsServer3D singleton or of a Resource
#       into a native C++ handler of the node. Drops the lease without recycling when the
#       node is already freed or queued for deletion (the despawn path in
#       enemy.gd calls queue_free() itself). Otherwise: kills the known
#       node-bound tweens (hit_tween with its queue_free callback,
#       beacon_tween), detaches (enemy._exit_tree runs), frees every dynamic
#       descendant (ground shadow, custom visuals, callback nodes), removes
#       the remaining internal connections and collision exceptions and
#       DETACHES THE SCRIPT: an idle shell is an inert CharacterBody3D with
#       no take_hit, no `defeated` signal, no state. Beyond `capacity` idle
#       shells per type the shell is freed instead.
#   discard(handle)   frees a leased node that release() refused.
#   flush()           frees every idle shell.  close() = flush + drop leases.
#   set_defeat_listener(callable(handle, type_id))
#       The pool owns the `defeated` connection: at most ONE credit per life
#       (stats.duplicate_kills counts suppressed repeats, stats.stale_events
#       signals from a non-current lease).
#
# ONLY RECYCLES ITS OWN NODES: release() takes a handle, never a node, so a
# live production enemy (instantiated by SpawnDirector) can never enter it.
#
# VISUAL CALLBACK: Callable(node: Node3D, type_id: StringName, life: int),
# called after configure_spawn() and before add_child() on every acquire.
# Anything it adds as a child is a dynamic child and is freed on release;
# baseline properties it changes are restored on the next acquire. A custom
# look via EnemyDefinition.appearance works too (register a duplicated
# definition); its visual is rebuilt by _ready() each life, so the pool does
# NOT save visual instancing cost.
#
# BLOCKERS FOR PRODUCTION ADOPTION (why this stays an experiment)
#   * INSTANCE IDS ARE REUSED. Every life of a shell has the same
#     get_instance_id(). enemy.gd freezes it into HitProvenance, DeathContext,
#     melee / flesh AttackContexts, impact claims and the melee seed; other
#     enemies cache it (_crowd_blocker_ids); a flying flesh ball or a combo /
#     slot ledger in the melee service, the run's death renderer, kill
#     ledgers and assist clocks may hold it across a release. Life 2 would be
#     indistinguishable from life 1 to all of them (wrong credit, refused
#     effects, "already hit" ledgers). Production needs a per-life identity
#     in every such context (e.g. instance id + spawn generation).
#   * RAW REFERENCES AND WEAK REFERENCES. Only handle users are protected.
#     Anyone holding the Node3D (targets lists, weakref(), Callables in
#     arrays, projectile homing targets, CombatController.track_enemy, the
#     arena's enemy_spawned bookkeeping, SpawnDirector.live_by_id via
#     tree_exiting) sees the SAME object come back alive. A weakref stays
#     valid across lives. The pool refuses visible connections and groups but
#     cannot see references stored in variables.
#   * STALE TIMERS / TWEENS / DEFERRED CALLS. Connections from timers are
#     detected and refused, and the known tweens are killed, but a tween
#     created on the node by OTHER code (node.create_tween()) cannot be
#     enumerated: it pauses while detached and RESUMES in the next life
#     (the test prints this as a NOTE). Deferred calls are absorbed by the
#     one-frame quarantine only when release happens in the frame of death.
#   * ATTACKS. Melee / flesh services, slot budgets, warnings and pooled
#     flesh art are only reset through enemy._exit_tree; projectiles already
#     in flight keep the frozen source id (see first item).
#   * COLLISIONS. Our own collision exceptions are cleared; exceptions OTHER
#     bodies added against this body, CharacterBody3D floor / platform
#     internals (non-property state) and physics-server query caches are not
#     reset. Release is refused during physics frames.
#   * REWARDS. XP / cure / hazard credit relies on the arena's `defeated`
#     handling; in production the arena connects it itself (external, so the
#     pool refuses release) and dedups per node, which a reused node defeats.
#   * VARIANTS. Only the plain scene; behavior variants (own scripts,
#     charge / special / spit / range / flank modules, death hazards, bosses,
#     cure carriers with beacons) need their own audited reset first.
#   * COST. The script instance, materials, collision shape duplicates,
#     ground shadow and visuals are still rebuilt every life; the savings are
#     limited to PackedScene instancing and node allocation. The benchmark
#     reports timings; it does not assume a win.
# ---------------------------------------------------------------------------

const BASE_SCENE_PATH := "res://scenes/enemies/enemy.tscn"
const BASE_SCRIPT_PATH := "res://scripts/enemies/enemy.gd"
const MAX_CAPACITY := 512
const HANDLE_STRIDE := 1 << 40
# Node-bound tweens enemy.gd creates on its root (the lethal one ends in queue_free).
const KNOWN_TWEENS: Array[StringName] = [&"hit_tween", &"beacon_tween"]
# Nonzero while enemy.gd is inside take_hit / a staged hit (defeated fires there).
const BUSY_COUNTERS: Array[StringName] = [&"_hit_depth", &"_staged_depth"]
# Definition modules that imply behavior the reset was not audited for.
const REFUSED_MODULES: Array[StringName] = [&"charge_attack", &"special_attack", &"spit_attack", &"range_band",
	&"flank_role", &"death_hazard"]
const SKIP_PROPERTIES := {&"script": true, &"owner": true, &"name": true, &"scene_file_path": true,
	&"unique_name_in_owner": true}
# Engine servers whose native signals the engine itself connects to collision objects. Matched by
# exact singleton identity (is_same), never by class name; nothing else (timers, autoloads,
# gameplay singletons) is ever exempt.
const ENGINE_SERVERS: Array[StringName] = [&"PhysicsServer3D"]

const RELEASED := 0
const REFUSED_STALE := 1
const REFUSED_CLOSED := 2
const REFUSED_LOST := 3
const REFUSED_QUEUED := 4
const REFUSED_PHYSICS := 5
const REFUSED_BUSY := 6
const REFUSED_EXTERNAL := 7
const REFUSED_CORRUPT := 8
const REFUSED_UNKNOWN_TYPE := 9
const REFUSED_INSTANCE := 10
const RESULT_NAMES := {
	RELEASED: "released", REFUSED_STALE: "stale_handle", REFUSED_CLOSED: "closed", REFUSED_LOST: "lost",
	REFUSED_QUEUED: "queued_for_deletion", REFUSED_PHYSICS: "physics_frame", REFUSED_BUSY: "busy_hit",
	REFUSED_EXTERNAL: "external_reference", REFUSED_CORRUPT: "structure_changed",
	REFUSED_UNKNOWN_TYPE: "unknown_type", REFUSED_INSTANCE: "instance_failed",
}

static var _pool_serial: int = 0


class Shell extends RefCounted:
	var node: Node3D
	var type_id: StringName
	var script_ref: Script
	# [{node, parent, props, groups, metas}] captured from the fresh instance.
	var baseline: Array[Dictionary] = []
	var baseline_ids := {}
	var life := 0
	var handle := 0
	var released_frame := -1


class Lease extends RefCounted:
	var handle := 0
	var shell: Shell
	var life := 0
	var kills := 0
	var acquired_frame := 0
	var on_defeated := Callable()


var last_refusal := {}
var _scene: PackedScene
var _script: Script
var _pool_id := 0
var _next_serial := 0
var _closed := false
var _types := {}
var _leases := {}
var _defeat_listener := Callable()
var _stats := {
	"allocations": 0, "reuses": 0, "releases": 0, "refusals": 0, "overflow_frees": 0, "flush_frees": 0,
	"discards": 0, "lost": 0, "quarantine_skips": 0, "dynamic_children_freed": 0, "tweens_killed": 0,
	"kills": 0, "duplicate_kills": 0, "stale_events": 0, "engine_connections": 0,
}
var _refusals_by_name := {}
var _engine_sources: Array[Object] = []
# Script -> {method name: true}, filled lazily (one get_script_method_list per script).
var _script_methods := {}


# Dependency injection: the caller passes the (already loaded) enemy PackedScene; this file never
# loads resources itself.
func _init(scene: PackedScene) -> void:
	_pool_serial += 1
	_pool_id = _pool_serial
	_scene = scene
	for server in ENGINE_SERVERS:
		if Engine.has_singleton(server):
			_engine_sources.append(Engine.get_singleton(server))
	if scene != null:
		var state := scene.get_state()
		for i in state.get_node_property_count(0):
			if state.get_node_property_name(0, i) == &"script":
				_script = state.get_node_property_value(0, i) as Script


# ---------------------------------------------------------------- types --

func register_type(type_id: StringName, definition: Resource, capacity: int,
		visual_callback: Callable = Callable()) -> bool:
	if _closed or type_id == &"" or _types.has(type_id) or _scene == null or _script == null:
		_refuse(REFUSED_CLOSED if _closed else REFUSED_INSTANCE, 0, "register %s" % type_id)
		return false
	var problem := _definition_problem(definition)
	if problem == "" and (capacity < 1 or capacity > MAX_CAPACITY):
		problem = "capacity %d" % capacity
	if problem == "":
		problem = _scene_problem()
	if problem != "":
		_refuse(REFUSED_INSTANCE, 0, "register %s: %s" % [type_id, problem])
		return false
	_types[type_id] = {"definition": definition, "capacity": capacity, "callback": visual_callback, "idle": []}
	return true


func has_type(type_id: StringName) -> bool:
	return _types.has(type_id)


func set_defeat_listener(listener: Callable) -> void:
	_defeat_listener = listener


func _definition_problem(definition: Resource) -> String:
	if definition == null or not (&"xp_reward" in definition) or not (&"id" in definition):
		return "not an EnemyDefinition"
	if bool(definition.get(&"is_boss")):
		return "boss"
	var scene = definition.get(&"scene")
	if scene != null and (not (scene is PackedScene) or (scene as PackedScene).resource_path != BASE_SCENE_PATH):
		return "variant scene"
	for module in REFUSED_MODULES:
		if module in definition and definition.get(module) != null:
			return "module %s" % module
	return ""


func _scene_problem() -> String:
	var probe := _scene.instantiate()
	var problem := ""
	if not (probe is Node3D) or probe.get_script() != _script:
		problem = "scene root is not plain enemy.gd"
	else:
		var stack: Array[Node] = [probe]
		while not stack.is_empty() and problem == "":
			var node: Node = stack.pop_back()
			for info in node.get_signal_list():
				if not node.get_signal_connection_list(info.name).is_empty():
					problem = "persisted connection %s.%s" % [node.name, info.name]
					break
			stack.append_array(node.get_children(true))
	probe.free()
	return problem


# -------------------------------------------------------------- acquire --

func acquire(type_id: StringName, config: Dictionary = {}) -> int:
	if _closed:
		_refuse(REFUSED_CLOSED, 0, "acquire")
		return 0
	var entry: Dictionary = _types.get(type_id, {})
	if entry.is_empty():
		_refuse(REFUSED_UNKNOWN_TYPE, 0, "acquire %s" % type_id)
		return 0
	var shell := _take_idle(entry)
	if shell != null and not _restore(shell):
		_free_shell(shell)
		_stats.lost += 1
		shell = null
	if shell != null:
		_stats.reuses += 1
	else:
		shell = _new_shell(type_id)
		if shell == null:
			_refuse(REFUSED_INSTANCE, 0, "instantiate %s" % type_id)
			return 0
		_stats.allocations += 1
	var node := shell.node
	node.set(&"definition", entry.definition)
	node.call(&"configure_spawn", float(config.get("health_multiplier", 1.0)), bool(config.get("elite", false)),
		int(config.get("xp_reward", -1)), int(config.get("seed", 0)))
	_next_serial += 1
	var lease := Lease.new()
	lease.handle = _pool_id * HANDLE_STRIDE + _next_serial
	lease.shell = shell
	shell.life += 1
	shell.handle = lease.handle
	lease.life = shell.life
	lease.acquired_frame = Engine.get_process_frames()
	lease.on_defeated = _on_defeated.bind(lease.handle)
	node.connect(&"defeated", lease.on_defeated)
	_leases[lease.handle] = lease
	var callback: Callable = entry.callback
	if callback.is_valid():
		callback.call(node, type_id, shell.life)
	return lease.handle


func _take_idle(entry: Dictionary) -> Shell:
	# FIFO: idle[0] is the oldest release; if it is still quarantined, so is the rest.
	var idle: Array = entry.idle
	var frame := Engine.get_process_frames()
	while not idle.is_empty():
		var shell: Shell = idle[0]
		if not is_instance_valid(shell.node) or shell.node.is_queued_for_deletion():
			idle.pop_front()
			_stats.lost += 1
			continue
		if shell.released_frame >= frame:
			_stats.quarantine_skips += 1
			return null
		idle.pop_front()
		return shell
	return null


func _new_shell(type_id: StringName) -> Shell:
	var instance := _scene.instantiate()
	if not (instance is Node3D) or instance.get_script() != _script:
		instance.free()
		return null
	var shell := Shell.new()
	shell.node = instance as Node3D
	shell.type_id = type_id
	shell.script_ref = _script
	var stack: Array[Node] = [instance]
	while not stack.is_empty():
		var node: Node = stack.pop_back()
		var metas := {}
		for meta in node.get_meta_list():
			metas[meta] = node.get_meta(meta)
		var groups: Array[StringName] = []
		for group in node.get_groups():
			if not String(group).begins_with("_"):
				groups.append(group)
		shell.baseline.append({"node": node, "parent": node.get_parent(), "props": _storage_props(node),
			"groups": groups, "metas": metas})
		shell.baseline_ids[node.get_instance_id()] = true
		stack.append_array(node.get_children(true))
	return shell


func _storage_props(node: Node) -> Dictionary:
	# Engine (non-script) stored properties of the fresh, never-ready instance.
	var props := {}
	for info in node.get_property_list():
		var usage: int = info.usage
		if usage & PROPERTY_USAGE_STORAGE == 0 or usage & PROPERTY_USAGE_SCRIPT_VARIABLE != 0:
			continue
		var prop: StringName = info.name
		if SKIP_PROPERTIES.has(prop) or String(prop).begins_with("metadata/"):
			continue
		props[prop] = node.get(prop)
	return props


func _restore(shell: Shell) -> bool:
	# Detached, script-less shell -> exact scene state, then a fresh script instance.
	for record in shell.baseline:
		var node: Node = record.node
		if not is_instance_valid(node) or (record.parent != null and node.get_parent() != record.parent):
			return false
		var props: Dictionary = record.props
		for prop in props:
			var want = props[prop]
			var have = node.get(prop)
			if typeof(have) != typeof(want) or have != want:
				node.set(prop, want)
		var groups: Array[StringName] = record.groups
		for group in node.get_groups():
			if not String(group).begins_with("_") and not groups.has(group):
				node.remove_from_group(group)
		for group in groups:
			if not node.is_in_group(group):
				node.add_to_group(group, true)
		var metas: Dictionary = record.metas
		for meta in node.get_meta_list():
			if not metas.has(meta):
				node.remove_meta(meta)
		for meta in metas:
			node.set_meta(meta, metas[meta])
	var root := shell.node
	if root.get_parent() != null or root.get_script() != null:
		return false
	root.set_script(shell.script_ref)
	if root.get_script() != shell.script_ref or not root.has_method(&"configure_spawn"):
		return false
	root.request_ready()
	return true


# --------------------------------------------------------------- lookup --

func lookup(handle: int) -> Node3D:
	var lease: Lease = _leases.get(handle)
	if lease == null:
		return null
	var shell := lease.shell
	if shell.handle != handle or not is_instance_valid(shell.node) or shell.node.is_queued_for_deletion() \
			or shell.node.get_script() != shell.script_ref:
		return null
	return shell.node


func is_current(handle: int) -> bool:
	return lookup(handle) != null


func lease_kills(handle: int) -> int:
	var lease: Lease = _leases.get(handle)
	return lease.kills if lease != null else -1


func _on_defeated(enemy: Node3D, handle: int) -> void:
	var lease: Lease = _leases.get(handle)
	if lease == null or lease.shell.node != enemy or lease.shell.handle != handle:
		_stats.stale_events += 1
		return
	lease.kills += 1
	if lease.kills > 1:
		_stats.duplicate_kills += 1
		return
	_stats.kills += 1
	if _defeat_listener.is_valid():
		_defeat_listener.call(handle, lease.shell.type_id)


# -------------------------------------------------------------- release --

func release(handle: int) -> int:
	if _closed:
		return _refuse(REFUSED_CLOSED, handle, "release")
	var lease: Lease = _leases.get(handle)
	if lease == null or lease.shell.handle != handle:
		return _refuse(REFUSED_STALE, handle, "release")
	var shell := lease.shell
	var node := shell.node
	if not is_instance_valid(node):
		_drop_lease(lease)
		_stats.lost += 1
		return _refuse(REFUSED_LOST, handle, "freed while leased")
	if node.is_queued_for_deletion():
		_drop_lease(lease)
		_stats.lost += 1
		return _refuse(REFUSED_QUEUED, handle, "queued while leased")
	if Engine.is_in_physics_frame():
		return _refuse(REFUSED_PHYSICS, handle, "release")
	if node.get_script() != shell.script_ref:
		return _refuse(REFUSED_CORRUPT, handle, "script replaced while leased")
	for counter in BUSY_COUNTERS:
		var depth = node.get(counter)
		if not (depth is int) or depth > 0:
			return _refuse(REFUSED_BUSY, handle, String(counter))
	var problem := _structure_problem(shell)
	if problem != "":
		return _refuse(REFUSED_CORRUPT, handle, problem)
	problem = _external_problem(shell)
	if problem != "":
		return _refuse(REFUSED_EXTERNAL, handle, problem)
	# Point of no return: the handle is dead from here on.
	_drop_lease(lease)
	_retire(shell)
	_stats.releases += 1
	var entry: Dictionary = _types[shell.type_id]
	var idle: Array = entry.idle
	if idle.size() >= int(entry.capacity):
		_free_shell(shell)
		_stats.overflow_frees += 1
	else:
		idle.append(shell)
	return RELEASED


func discard(handle: int) -> bool:
	# For a lease release() refused: the node is freed, never recycled.
	var lease: Lease = _leases.get(handle)
	if lease == null or lease.shell.handle != handle:
		_refuse(REFUSED_STALE, handle, "discard")
		return false
	_drop_lease(lease)
	var node := lease.shell.node
	if is_instance_valid(node) and not node.is_queued_for_deletion():
		if node.is_inside_tree():
			node.queue_free()
		else:
			node.free()
	_stats.discards += 1
	return true


func _drop_lease(lease: Lease) -> void:
	_leases.erase(lease.handle)
	var shell := lease.shell
	if shell.handle == lease.handle:
		shell.handle = 0
	var node := shell.node
	if is_instance_valid(node) and node.has_signal(&"defeated") and node.is_connected(&"defeated", lease.on_defeated):
		node.disconnect(&"defeated", lease.on_defeated)


func _structure_problem(shell: Shell) -> String:
	for record in shell.baseline:
		var node: Node = record.node
		if not is_instance_valid(node) or node.is_queued_for_deletion():
			return "baseline node freed"
		if record.parent != null and node.get_parent() != record.parent:
			return "baseline node %s moved" % node.name
	return ""


func _external_problem(shell: Shell) -> String:
	# Anything outside the subtree that can still reach a node of it.
	var root := shell.node
	var stack: Array[Node] = [root]
	while not stack.is_empty():
		var node: Node = stack.pop_back()
		for info in node.get_signal_list():
			for connection in node.get_signal_connection_list(info.name):
				var callable: Callable = connection.callable
				var target: Object = callable.get_object()
				if target != self and not _inside(root, target):
					return "outgoing %s.%s -> %s" % [node.name, info.name, str(callable)]
		for connection in node.get_incoming_connections():
			var incoming: Signal = connection.signal
			var source: Object = incoming.get_object()
			if _inside(root, source):
				continue
			if _engine_connection(node, source, incoming.get_name(), connection.callable):
				_stats.engine_connections += 1
				continue
			return "incoming %s.%s from %s -> %s" % [node.name, incoming.get_name(),
				source.get_class() if source != null else "null", str(connection.callable)]
		stack.append_array(node.get_children(true))
	for record in shell.baseline:
		var groups: Array[StringName] = record.groups
		for group in (record.node as Node).get_groups():
			if not String(group).begins_with("_") and not groups.has(group):
				return "group %s" % group
	return ""


func _inside(root: Node, object: Object) -> bool:
	if object == null:
		return false
	if object == root:
		return true
	return object is Node and root.is_ancestor_of(object as Node)


func _engine_connection(node: Node, source: Object, signal_name: StringName, callable: Callable) -> bool:
	# Intrinsic engine bookkeeping into `node`, verified, never guessed:
	#   source  : EXACTLY the PhysicsServer3D singleton (is_same), or a Resource (shape / mesh /
	#             sprite frames / animation library `changed`-style signals)
	#   signal  : a native ClassDB signal of the source (not a user signal, not a script signal)
	#   handler : a native C++ handler on `node` (callable_mp), not a script method, lambda or a
	#             bind() of one. Standard Callables (Callable(node, "m"), node.m) are what gameplay
	#             code creates, so they are only accepted from the server, and only for an engine-
	#             internal ("_"-prefixed) native method.
	# Timers, SceneTreeTimers, Tweens, nodes and autoloads never reach an exemption.
	if source == null or callable.get_object() != node:
		return false
	var from_server := false
	for server in _engine_sources:
		if is_same(source, server):
			from_server = true
			break
	if not from_server and not (source is Resource):
		return false
	if not source.has_signal(signal_name) or source.has_user_signal(signal_name):
		return false
	var source_script := source.get_script() as Script
	if source_script != null and source_script.has_script_signal(signal_name):
		return false
	if callable.is_standard():
		var method := callable.get_method()
		return from_server and String(method).begins_with("_") \
			and ClassDB.class_has_method(node.get_class(), method) and not _is_script_method(node, method)
	# Custom callable. Debug builds name a method pointer "Class::method"; release export builds
	# strip the name (""). Script callables render as "Class(file.gd)::m" or a lambda name.
	var bound := callable.get_bound_arguments_count()
	var text := str(callable)
	if text == "":
		return bound == 0
	if text.begins_with("&"):
		text = text.substr(1)
	var parts := text.split("::")
	if parts.size() != 2 or not parts[0].is_valid_ascii_identifier() or not parts[1].is_valid_ascii_identifier():
		return false
	if not ClassDB.class_exists(parts[0]) or not ClassDB.is_parent_class(node.get_class(), parts[0]):
		return false
	if _is_script_method(node, StringName(parts[1])):
		return false
	# bind()/unbind() wrappers: only engine-internal handlers (gameplay binds public API methods).
	return bound == 0 or parts[1].begins_with("_")


func _is_script_method(node: Node, method: StringName) -> bool:
	var script := node.get_script() as Script
	if script == null:
		return false
	var names: Dictionary = _script_methods.get(script, {})
	if not _script_methods.has(script):
		for info in script.get_script_method_list():
			names[StringName(info.name)] = true
		_script_methods[script] = names
	return names.has(method)


func _retire(shell: Shell) -> void:
	var node := shell.node
	for prop in KNOWN_TWEENS:
		var tween = node.get(prop)
		if tween is Tween and (tween as Tween).is_valid():
			(tween as Tween).kill()
			_stats.tweens_killed += 1
	var parent := node.get_parent()
	if parent != null:
		parent.remove_child(node)
	for record in shell.baseline:
		var owner_node: Node = record.node
		for child in owner_node.get_children(true):
			if not shell.baseline_ids.has(child.get_instance_id()):
				owner_node.remove_child(child)
				child.free()
				_stats.dynamic_children_freed += 1
	for record in shell.baseline:
		var base: Node = record.node
		for info in base.get_signal_list():
			for connection in base.get_signal_connection_list(info.name):
				base.disconnect(info.name, connection.callable)
	var body := node as PhysicsBody3D
	if body != null:
		for other in body.get_collision_exceptions():
			body.remove_collision_exception_with(other)
	node.set_script(null)
	shell.released_frame = Engine.get_process_frames()


func _free_shell(shell: Shell) -> void:
	if is_instance_valid(shell.node):
		if shell.node.is_inside_tree():
			shell.node.queue_free()
		else:
			shell.node.free()
	shell.baseline.clear()


# ---------------------------------------------------------------- flush --

func flush() -> int:
	var freed := 0
	for type_id in _types:
		var idle: Array = _types[type_id].idle
		for shell in idle:
			_free_shell(shell)
			freed += 1
		idle.clear()
	_stats.flush_frees += freed
	return freed


func close() -> void:
	# Leased nodes stay with their owner (still in the tree) as ordinary nodes.
	flush()
	for handle in _leases.keys():
		_drop_lease(_leases[handle])
	_closed = true


# ---------------------------------------------------------------- debug --

func stats() -> Dictionary:
	var out := _stats.duplicate()
	out["live_leases"] = _leases.size()
	var idle := {}
	for type_id in _types:
		idle[type_id] = (_types[type_id].idle as Array).size()
	out["idle"] = idle
	out["refusals_by_name"] = _refusals_by_name.duplicate()
	return out


func idle_count(type_id: StringName) -> int:
	return (_types[type_id].idle as Array).size() if _types.has(type_id) else 0


func debug_leases() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var handles := _leases.keys()
	handles.sort()
	for handle in handles:
		var lease: Lease = _leases[handle]
		var node := lease.shell.node
		out.append({"handle": handle, "type": lease.shell.type_id, "life": lease.life, "kills": lease.kills,
			"acquired_frame": lease.acquired_frame, "current": lookup(handle) != null,
			"instance_id": node.get_instance_id() if is_instance_valid(node) else 0,
			"in_tree": is_instance_valid(node) and node.is_inside_tree()})
	return out


static func result_name(code: int) -> String:
	return RESULT_NAMES.get(code, "code_%d" % code)


func _refuse(code: int, handle: int, detail: String) -> int:
	_stats.refusals += 1
	var key := result_name(code)
	_refusals_by_name[key] = int(_refusals_by_name.get(key, 0)) + 1
	last_refusal = {"code": code, "name": key, "handle": handle, "detail": detail}
	return code
