extends Node3D

# ---------------------------------------------------------------------------
# HazardField: the single owner of temporary ground hazards.
#
# WHERE REQUESTS COME FROM
# Any enemy may emit Enemy.hazard_requested(definition, position). The
# Bloated Zombie does so once on a REAL death (EnemyDefinition.death_hazard);
# a future boss attack module can do the same at any time. The Arena checks
# its flow state (PLAYING or UPGRADE only) and calls request_hazard(). There
# is no enemy-ID branch: the HazardDefinition resource is the whole recipe.
#
# WHY REQUESTS ARE QUEUED
# A death usually happens inside a physics callback (a bullet's ray sweep, a
# melee test inside the player's physics step, a bleed tick). Creating nodes
# right there is avoidable risk, so requests are queued and created by ONE
# deferred flush at the end of the frame. The flush runs even if the frame's
# kill opened the paused upgrade modal; the new hazard then simply waits,
# frozen, in its WARNING phase until play resumes.
#
# TIME
# advance(delta) is called by Arena._process() ONLY while PLAYING. All
# hazard phases, visuals and the ambient bubble cue advance there and
# nowhere else, so pause menus, upgrade modals and result screens freeze
# every hazard, and Restart/Title free them with the arena scene.
#
# CONTACT (no damage timer here)
# find_touching(point) returns an ACTIVE hazard under the player, or null.
# The Arena's contact poll calls it right after the zombie contacts, inside
# the same cures-first order and only while the player can be hit, then
# judges it with the same _try_contact_hit() as a bite. Standing in a puddle
# therefore re-infects/worsens only after the SAME 2 s global immunity, and
# never during Sand Step protection.
#
# CAPS AND EVICTION POLICY (density stays readable)
#   per kind   at most HazardDefinition.max_concurrent hazards of one id are
#              LIVE (warning or active). A new request at that cap EVICTS
#              the OLDEST live hazard of that id: it stops infecting at once
#              and fades out in 0.25 s. Oldest first because it is the one
#              closest to expiring anyway and was usually left behind; the
#              newest puddle (the one the player is reacting to) always
#              appears, even when its zombie died off-screen.
#   nodes      at most HARD_MAX_HAZARDS hazard NODES (including fading ones)
#              exist. Beyond that the oldest node is removed immediately:
#              fading ones first, then the oldest LIVE hazard
#              with the lowest HazardDefinition.cap_priority. Puddles all
#              have priority 0, so for them this is plain oldest-first; boss
#              attack markers have priority 1 and therefore survive a burst
#              of puddles while the player is reading them.
#   requests   at most MAX_PENDING_REQUESTS are queued per frame; a request
#              from the same source for the same hazard id AT THE SAME
#              POSITION in the same frame is ignored (a death can never drop
#              two puddles). Exception: the boss slam legitimately requests
#              several ring discs of one id in one frame, at different
#              positions, so the position is part of the duplicate test.
#              The queue is this field's OWN DeferredEffectQueue (combat lifecycle,
#              scripts/combat/deferred_effect_queue.gd): the same bounded
#              kernel PowderMarks uses for its explosions, but a separate
#              instance with this field's cap, dedupe and batch flush, so
#              puddles and player procs never compete for one queue.
#   closed     `accepting = false` (secured finale, result) CLOSES that queue:
#              requests still pending from the same frame are dropped (never
#              created) and new ones are rejected; `accepting = true`
#              reopens it. clear_all() is idempotent. A clear or close that
#              happens WHILE the flush creates its detached batch (a creation
#              callback ending the area) also drops the rest of that batch
#              (requests_invalidated); see _flush_pending().
#   kind       evict_kind(id) fades out every live hazard of one id (the boss
#              uses it when it dies, so its pending markers disappear).
#
# AUDIO (one cue per event, never per frame)
#   activation  HazardDefinition.activation_sound once per WARNING -> ACTIVE
#   ambient     at most one ambient_sound per ambient_interval for the WHOLE
#               field, only while an active hazard is near the player
# Both are gameplay sounds throttled per group in sound_bank.gd.
#   stale       a single long frame can carry a hazard from WARNING through
#               its whole ACTIVE phase into FADING; its activation cue would
#               then announce an eruption that is already over, so it is
#               skipped (counted in stale_activation_skips). activation_cues
#               still counts every activation.
#   pop sync    presentation only: when GameAudio ACCEPTS the ambient cue
#               (play_sfx() returns true) the hazard it was chosen from shows
#               one featured bubble pop (mark_ambient_pop()). A throttled or
#               dropped cue shows nothing extra; no timing depends on it.
#
# ENEMY EFFECT CONTEXT (docs/ARCHITECTURE.md "Enemy interactions")
#   request_hazard() takes an OPTIONAL trailing EnemyEffectContext (frozen by
#   the run's EnemyInteractions when the producer requested the piece). It is
#   carried as one more value of the queued entry and set on the created node
#   (InfectiousPuddle.enemy_effect). Nothing else changes: the duplicate test,
#   the 16 pending / 12 node / per-kind caps, eviction, the deferred batch and
#   its close / clear / evict invalidation treat the entry exactly as before
#   (a dropped or invalidated entry simply never creates its node, so its
#   context never damages anything). Every existing caller passes no context
#   and gets exactly the old hazard. enemy_effect_contexts() /
#   enemy_effect_fields() are read-only views for the EnemyInteractions step
#   (bookkeeping release and target work); this field never damages enemies.
#
# ESCALATED SLAM ORBIT (escalation Phase 2, docs/ARCHITECTURE.md "Escalated slam
# orbit")
#   request_hazard() takes a second OPTIONAL trailing value: a frozen
#   HazardOrbit (scripts/hazards/hazard_orbit.gd), sent ONLY by an escalated
#   Dune Abomination for its six outer boss_pulse columns
#   (CombatController._on_orbit_hazard_requested). It rides in the queued entry
#   exactly like the enemy context and is attached right after creation
#   (InfectiousPuddle.attach_orbit, which registers the column with the orbit).
#   Duplicates, caps, eviction, the deferred batch and its invalidation are
#   unchanged; a dropped entry creates no column and registers nothing.
#   find_touching(): an orbiting column additionally needs ONE clear world ray
#   from its swept arc to the player (contact_sight_clear; every other hazard
#   answers true without a ray). end_orbit_step(): called by CombatController
#   at the end of every PLAYING physics step (after the player poll and the
#   enemy resolve of that step) so each step judges exactly the arc travelled
#   since the previous one. Bounded by the node cap (12).
# ---------------------------------------------------------------------------

const PUDDLE_SCRIPT := preload("res://scripts/hazards/infectious_puddle.gd")
const DeferredEffectQueue := preload("res://scripts/combat/deferred_effect_queue.gd")
const HARD_MAX_HAZARDS := 12
const MAX_PENDING_REQUESTS := 16
# The ambient cue only plays while an active hazard is this close (metres).
const AMBIENT_RANGE := 14.0

# The player: provides the ground height for new hazards and the ambient
# range check. Assigned by the Arena.
var ground_reference: Node3D
# Queued requests of THIS frame, {"definition", "position", "source",
# "shape"} (read-only copies; see CAPS AND EVICTION POLICY, requests).
var _requests := DeferredEffectQueue.new(MAX_PENDING_REQUESTS)
# False rejects every new request and drops the ones still pending (the
# secured finale and the result set it; see CAPS AND EVICTION POLICY, closed).
var accepting := true:
	set(value):
		accepting = value
		if value:
			_requests.reopen()
		else:
			requests_dropped_closed += _requests.close()

var _flush_queued := false
# Nesting depth of _flush_pending() (flush_now() may run inside a batch) and
# the evict_kind() calls issued while a detached batch is being created.
var _flush_depth: int = 0
var _batch_evictions: Array[Dictionary] = []
var _spawn_counter: int = 0
var _ambient_cooldown: float = 0.0

# Diagnostics for validation (never read by gameplay).
var requests_received: int = 0
var requests_rejected: int = 0
var hazards_created: int = 0
var hazards_evicted: int = 0
var hazards_expired: int = 0
var hazards_removed_at_node_cap: int = 0
var activation_cues: int = 0
var ambient_cues: int = 0
var shaped_requests: int = 0
var stale_activation_skips: int = 0
var ambient_pops_synced: int = 0
var requests_dropped_closed: int = 0
# Entries of an already detached flush batch dropped because the field was
# cleared, closed or the kind evicted while that batch was being created.
var requests_invalidated: int = 0


func request_hazard(definition: HazardDefinition, position_value: Vector3, source_id: int = 0,
		hazard_shape: HazardShape = null, effect_context: RefCounted = null, orbit: RefCounted = null) -> bool:
	# Queue one hazard; returns false when it was rejected (invalid input,
	# field closed, duplicate from the same source, or too many this frame).
	# SHAPED HAZARDS (Gravebound Pursuer): an optional HazardShape replaces the
	# circle; the node is placed at the shape's anchor. Several pieces of one
	# attack legitimately share an id AND an anchor (the burial ring's arcs), so
	# a shaped request is a duplicate only of the SAME shape object.
	requests_received += 1
	if not accepting or definition == null or not position_value.is_finite():
		requests_rejected += 1
		return false
	if _requests.size() >= MAX_PENDING_REQUESTS:
		requests_rejected += 1
		return false
	if source_id != 0:
		var same_request := func(entry: Dictionary) -> bool:
			return int(entry["source"]) == source_id and (entry["definition"] as HazardDefinition).id == definition.id \
				and (entry["position"] as Vector3).is_equal_approx(position_value) and entry.get("shape") == hazard_shape
		if _requests.any_where(same_request):
			requests_rejected += 1
			return false
	if _requests.push({"definition": definition, "position": position_value, "source": source_id,
			"shape": hazard_shape, "enemy_effect": effect_context, "orbit": orbit}) != DeferredEffectQueue.PUSH_OK:
		requests_rejected += 1
		return false
	if hazard_shape != null:
		shaped_requests += 1
	if not _flush_queued:
		_flush_queued = true
		_flush_pending.call_deferred()
	return true


func flush_now() -> void:
	# Test helper: create queued hazards immediately (same code path).
	_flush_pending()


func _flush_pending() -> void:
	# ONE deferred end-of-frame batch (see WHY REQUESTS ARE QUEUED). A closed
	# field (accepting = false) has nothing left to take: close() dropped it.
	# DETACHED BATCH: every _create_hazard() is a callback boundary (a
	# subclass, an eviction or a listener may clear_all(), close the field or
	# evict a kind). Before EACH entry the queue epoch, `accepting` and the
	# tree are re-checked; a clear or close invalidates the whole rest of this
	# batch (counted in requests_invalidated, never created; a later reopen
	# or a stale deferred flush cannot revive it, the batch is local), and an
	# evict_kind() drops the rest's matching entries the same way it drops
	# queued ones. Requests pushed meanwhile belong to the next batch.
	_flush_queued = false
	var batch := _requests.take_all()
	if not is_inside_tree() or not accepting:
		return
	var epoch := _requests.epoch()
	_flush_depth += 1
	var evictions_seen := _batch_evictions.size()
	for index in range(batch.size()):
		if _requests.epoch() != epoch or not accepting or not is_inside_tree():
			requests_invalidated += batch.size() - index
			break
		var entry: Dictionary = batch[index]
		if _evicted_during_batch(entry, evictions_seen):
			requests_invalidated += 1
			continue
		var created := _create_hazard(entry["definition"], entry["position"], entry.get("shape") as HazardShape,
			int(entry.get("source", 0)))
		# ENEMY EFFECT CONTEXT: attached right after creation, in the
		# same call (the _create_hazard signature is unchanged for subclasses).
		# A node a creation callback already removed simply keeps nothing.
		var effect_context := entry.get("enemy_effect") as RefCounted
		if effect_context != null and is_instance_valid(created) and not created.is_queued_for_deletion() \
				and "enemy_effect" in created:
			created.set(&"enemy_effect", effect_context)
		# ESCALATED SLAM ORBIT: attached (and registered) the same way.
		var orbit := entry.get("orbit") as RefCounted
		if orbit != null and is_instance_valid(created) and not created.is_queued_for_deletion() \
				and created.has_method(&"attach_orbit"):
			created.call(&"attach_orbit", orbit)
	_flush_depth -= 1
	if _flush_depth == 0:
		_batch_evictions.clear()


func _evicted_during_batch(entry: Dictionary, since: int) -> bool:
	# True when an evict_kind() issued after this batch was detached selects
	# the entry (same id, and the same source unless the eviction was whole-kind).
	var kind := (entry["definition"] as HazardDefinition).id
	var source := int(entry.get("source", 0))
	for index in range(since, _batch_evictions.size()):
		var eviction: Dictionary = _batch_evictions[index]
		var evicted_source := int(eviction["source"])
		if StringName(eviction["id"]) == kind and (evicted_source == 0 or evicted_source == source):
			return true
	return false


func _create_hazard(source: HazardDefinition, position_value: Vector3, hazard_shape: HazardShape = null,
		source_id: int = 0) -> Node3D:
	var definition := source.sanitized()
	# Per-kind cap: evict the oldest LIVE hazard of this id until there is room.
	var live := _live_of_kind(definition.id)
	while live.size() >= definition.max_concurrent:
		var oldest: Node3D = live.pop_front()
		oldest.evict()
		hazards_evicted += 1
	# Node cap: remove the oldest node outright (fading ones first).
	while _node_count() >= HARD_MAX_HAZARDS:
		var victim := _oldest_node(true)
		if victim == null:
			victim = _lowest_priority_live_node()
		if victim == null:
			victim = _oldest_node(false)
		if victim == null:
			break
		remove_child(victim)
		victim.queue_free()
		hazards_removed_at_node_cap += 1
	var hazard := PUDDLE_SCRIPT.new()
	_spawn_counter += 1
	hazard.set_meta(&"hazard_source_id", source_id)
	hazard.configure(source, _spawn_counter, hazard_shape)
	add_child(hazard)
	var ground_y := position_value.y
	if is_instance_valid(ground_reference) and ground_reference.is_inside_tree():
		ground_y = ground_reference.global_position.y
	hazard.global_position = Vector3(position_value.x, ground_y, position_value.z)
	hazards_created += 1
	return hazard


func has_unresolved_kind(hazard_id: StringName, source_id: int = 0) -> bool:
	# Zero preserves the original whole-kind query. A bound actor identity
	# restricts both pending and live pieces to that actor's actual clocks.
	var pending_match := func(request: Dictionary) -> bool:
		return (request["definition"] as HazardDefinition).id == hazard_id \
			and (source_id == 0 or int(request.get("source", 0)) == source_id)
	if _requests.any_where(pending_match):
		return true
	for hazard: Node3D in live_hazards():
		if (hazard.get("definition") as HazardDefinition).id == hazard_id \
				and (source_id == 0 or int(hazard.get_meta(&"hazard_source_id", 0)) == source_id) \
				and int(hazard.get("phase")) < 2 and not bool(hazard.get("evicted")):
			return true
	return false


func advance(delta: float) -> void:
	# Called by Arena._process() only while PLAYING (see TIME).
	if not is_finite(delta) or delta <= 0.0:
		return
	var ambient_sound: StringName = &""
	var ambient_interval := 1.6
	var ambient_source: Node3D = null
	for hazard in get_children():
		if hazard.is_queued_for_deletion():
			continue
		var event: StringName = hazard.advance(delta)
		if event == PUDDLE_SCRIPT.EVENT_ACTIVATED:
			activation_cues += 1
			if hazard.is_active():
				GameAudio.play_sfx(hazard.definition.activation_sound)
			else:
				stale_activation_skips += 1
		elif event == PUDDLE_SCRIPT.EVENT_DONE:
			remove_child(hazard)
			hazard.queue_free()
			hazards_expired += 1
			continue
		if ambient_sound == &"" and hazard.is_active() and _is_near_player(hazard):
			ambient_sound = hazard.definition.ambient_sound
			ambient_interval = hazard.definition.ambient_interval
			ambient_source = hazard
	# ONE ambient cue for the whole field, at most once per interval.
	_ambient_cooldown = maxf(0.0, _ambient_cooldown - delta)
	if ambient_sound != &"" and _ambient_cooldown <= 0.0:
		ambient_cues += 1
		if GameAudio.play_sfx(ambient_sound) and ambient_source != null:
			ambient_pops_synced += 1
			ambient_source.mark_ambient_pop()
		_ambient_cooldown = ambient_interval


func find_touching(point: Vector3) -> Node3D:
	# The first ACTIVE hazard containing the point (the player's position)
	# whose frozen profile can hit (player health: a harmless field never hides a
	# damaging one lying under the same point).
	for hazard in get_children():
		if hazard.is_queued_for_deletion() or not hazard.can_infect():
			continue
		if hazard.has_method(&"current_player_attack") and hazard.call(&"current_player_attack") == null:
			continue
		if hazard.contains_point(point):
			# ESCALATED SLAM ORBIT: an orbiting column never hits behind scenery.
			if hazard.has_method(&"contact_sight_clear") and not bool(hazard.call(&"contact_sight_clear", point)):
				continue
			return hazard
	return null


func end_orbit_step() -> void:
	# See ESCALATED SLAM ORBIT: the end of one PLAYING physics step.
	for hazard in get_children():
		if not hazard.is_queued_for_deletion() and hazard.get(&"orbit") != null:
			hazard.call(&"end_orbit_step")


func live_hazards() -> Array[Node3D]:
	# Hazards still in WARNING or ACTIVE (for tests and future HUD use).
	var result: Array[Node3D] = []
	for hazard in get_children():
		if not hazard.is_queued_for_deletion() and hazard.is_live():
			result.append(hazard)
	return result


func pending_count() -> int:
	return _requests.size()


func enemy_effect_contexts() -> Array[RefCounted]:
	# ENEMY EFFECT CONTEXT: the contexts that still have WORK ahead:
	# every PENDING request that carries one and every LIVE (warning / active,
	# not evicted) node that carries one. Fading, evicted and removed pieces
	# are not listed: they can never damage again, so their chain and ledger
	# bookkeeping may be released. Bounded by 16 pending + 12 nodes. Read-only.
	var result: Array[RefCounted] = []
	var collect := func(entry: Dictionary) -> bool:
		var context := entry.get("enemy_effect") as RefCounted
		if context != null:
			result.append(context)
		return false
	_requests.any_where(collect)
	for hazard in get_children():
		if hazard.is_queued_for_deletion() or not hazard.is_live() or bool(hazard.get("evicted")):
			continue
		var context := hazard.get("enemy_effect") as RefCounted
		if context != null:
			result.append(context)
	return result


func enemy_effect_fields() -> Array[Node3D]:
	# Enemy interactions: the nodes that may damage enemies NOW: ACTIVE, not evicted, in the
	# tree (InfectiousPuddle.can_infect) and carrying a context; oldest first
	# (creation order). WARNING and FADING pieces are never listed.
	var result: Array[Node3D] = []
	for hazard in get_children():
		if hazard.is_queued_for_deletion() or not hazard.can_infect():
			continue
		if hazard.get("enemy_effect") != null:
			result.append(hazard)
	return result


func request_queue_diagnostics() -> Dictionary:
	# The request queue's own counters (a new dictionary; tests only).
	return _requests.diagnostics()


func clear_all() -> void:
	# Removes every hazard and pending request for the current area swap.
	# Restart/Title free this field together with the whole arena. Idempotent.
	_requests.clear()
	for hazard in get_children():
		remove_child(hazard)
		hazard.queue_free()


func _live_of_kind(id: StringName) -> Array[Node3D]:
	# Live hazards of one id, oldest first (children are in creation order,
	# spawn_order breaks any tie explicitly).
	var result: Array[Node3D] = []
	for hazard in get_children():
		if not hazard.is_queued_for_deletion() and hazard.is_live() and hazard.definition.id == id:
			result.append(hazard)
	result.sort_custom(func(a: Node3D, b: Node3D) -> bool: return a.spawn_order < b.spawn_order)
	return result


func _node_count() -> int:
	var count := 0
	for hazard in get_children():
		if not hazard.is_queued_for_deletion():
			count += 1
	return count


func evict_kind(id: StringName, source_id: int = 0) -> int:
	# Zero keeps the legacy whole-kind eviction. Boss-owned shaped pieces
	# use a captured actor identity, even after the actor has left the tree.
	var owned_request := func(entry: Dictionary) -> bool:
		return (entry["definition"] as HazardDefinition).id == id \
			and (source_id == 0 or int(entry.get("source", 0)) == source_id)
	_requests.remove_where(owned_request)
	if _flush_depth > 0:
		# A flush is creating a detached batch right now: its remaining
		# entries of this kind/source must not appear either (bounded: cleared
		# when the outermost flush ends).
		_batch_evictions.append({"id": id, "source": source_id})
	var count := 0
	for hazard in _live_of_kind(id):
		if source_id != 0 and int(hazard.get_meta(&"hazard_source_id", 0)) != source_id:
			continue
		hazard.evict()
		hazards_evicted += 1
		count += 1
	return count


func _lowest_priority_live_node() -> Node3D:
	# Node-cap victim among LIVE hazards: lowest cap_priority, then oldest.
	var best: Node3D = null
	for hazard in get_children():
		if hazard.is_queued_for_deletion() or not hazard.is_live():
			continue
		if best == null:
			best = hazard
			continue
		var priority: int = hazard.definition.cap_priority
		var best_priority: int = best.definition.cap_priority
		if priority < best_priority or (priority == best_priority and hazard.spawn_order < best.spawn_order):
			best = hazard
	return best


func _oldest_node(fading_only: bool) -> Node3D:
	var best: Node3D = null
	for hazard in get_children():
		if hazard.is_queued_for_deletion() or (fading_only and hazard.is_live()):
			continue
		if best == null or hazard.spawn_order < best.spawn_order:
			best = hazard
	return best


func _is_near_player(hazard: Node3D) -> bool:
	if not is_instance_valid(ground_reference) or not ground_reference.is_inside_tree():
		return false
	return hazard.global_position.distance_squared_to(ground_reference.global_position) <= AMBIENT_RANGE * AMBIENT_RANGE
