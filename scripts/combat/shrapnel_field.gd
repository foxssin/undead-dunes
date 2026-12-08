extends RefCounted

# ---------------------------------------------------------------------------
# ShrapnelField: the Scattergunner's SHRAPNEL CHARGE ground shards (stable id
# shrapnel_charge), run-owned and bounded. One instance per CombatController;
# Restart frees it with the scene, travel and the secured finale call clear().
#
# CREATION (drop(), called by bullet.gd only)
# A SELECTED real pellet (scripts/combat/shrapnel_context.gd ticket) drops
# exactly ONE shard, at its FIRST enemy contact (the impact point on its
# real flight path; Pierce never drops a second one) or at the end of its
# range (its last committed position). A pellet stopped by a wall drops
# nothing. bullet.gd calls drop() only from its own physics step, so scene
# exit, the travel clean-up (remove_child + queue_free) and the finale never
# create a shard; drop() additionally refuses once the flow no longer
# accepts same-frame events (RESULT, PAUSED, TRANSITION) or was secured.
# The shard lies on the WALKABLE floor straight below that point: one world
# ray must find an upward-facing floor within GROUND_TOLERANCE of the
# trigger's own floor height, otherwise nothing is created (its share is
# lost, never moved to another shard). Since the point lies on the pellet's
# actual flight path, which no wall crossed, a shard never lies beyond one.
#
# DAMAGE
# Each shard carries its fixed share (ShrapnelContext.per_shard = the
# trigger's shared budget / its selected pellet count), hits exactly ONE
# enemy ONCE (flat, DamageSource.SHRAPNEL: no crit, execute, knockback,
# bleed or proc) and disappears. Several shards of one trigger may hit the
# same enemy; together they never exceed their trigger's budget.
#
# LIMITS
#   MAX_SHARDS (32) alive; a new shard beyond it removes the OLDEST without
#   damage. LIFETIME 2.5 s of active time (advance() runs only in PLAYING
#   physics steps). At most MAX_QUERIES_PER_STEP shard queries per step,
#   round robin: each is ONE small cylinder query (max MAX_CANDIDATES
#   results) against the enemy hit layer, plus one world ray for the chosen
#   target. No shard ever walks the enemy list. With 32 shards every shard
#   is checked at least every second step.
#
# VISUALS: one node per shard (the shared immutable shard SHADOW plane of
# ScattergunnerPixelArt: a two-step dark pixel shadow in 0.10 m cells),
# parented to the run's effect root, freed on hit, expiry, replacement and
# clear(). Every node has a unique name ("Shrapnel_<serial>") and the
# metadata VISUAL_META = VISUAL_KIND; visual_nodes() lists the nodes this
# model OWNS (ownership is never inferred from a node name: Godot renames a
# duplicate sibling name). The upright 5 x 4 pixel shard above each shadow is
# drawn by the run's ScattergunnerPixelFx straight from the live records
# (shard_point / shard_serial / shard_age), so it exists exactly as long as
# the shard. Nothing visual ever decides a hit, damage or lifetime.
#
# AUDIO / PRESENTATION EVENTS (this model names no autoload)
#   shard_dropped(attack_id)  a shard now really LIES on the floor (the same
#                             moment `dropped` counts it); every refused drop
#                             (flow, invalid damage, no tree, no walkable
#                             floor) and a pellet stopped by a wall emit
#                             nothing. The router bundles one cue per trigger.
#   shard_struck              a shard really DAMAGES an enemy (`hits`);
#                             expiry, replacement and clear() emit nothing
#   shard_hit_at(point)       right after shard_struck, with the struck
#                             shard's floor point (its pixel strike accent)
# ---------------------------------------------------------------------------

signal shard_dropped(attack_id: int)
signal shard_struck
signal shard_hit_at(point: Vector3)

const DamageSource := preload("res://scripts/combat/damage_source.gd")
const EffectQueries := preload("res://scripts/combat/effect_queries.gd")
const ScatterArt := preload("res://scripts/presentation/scattergunner_pixel_art.gd")

const MAX_SHARDS := 32
const LIFETIME := 2.5
const TRIGGER_RADIUS := 0.55
const MAX_QUERIES_PER_STEP := 16
const MAX_CANDIDATES := 6
const GROUND_TOLERANCE := 0.35
const MAX_VERTICAL_GAP := 1.5
const SHARD_COLOR := Color(0.42, 0.36, 0.3)
const VISUAL_META := &"skill_effect"
const VISUAL_KIND := &"shrapnel"
# The shadow node's height above the floor point (PixelShadows.GROUND_LIFT).
const SHADOW_LIFT := 0.045

var queries := EffectQueries.new()
# Oldest first: {"position": Vector3, "damage": float, "remaining": float,
# "attack_id": int, "serial": int, "visual": MeshInstance3D or null}
var _shards: Array[Dictionary] = []
var _cursor: int = 0
var _serial: int = 0

# Diagnostics (tests and the load fixture).
var dropped: int = 0
var refused_no_ground: int = 0
var refused_flow: int = 0
var replaced: int = 0
var expired: int = 0
var hits: int = 0
var damage_dealt: float = 0.0
var cleared: int = 0
var max_alive_seen: int = 0
var queries_last_step: int = 0
var max_queries_seen: int = 0


func live_count() -> int:
	return _shards.size()


func shard_positions() -> Array[Vector3]:
	var result: Array[Vector3] = []
	for shard in _shards:
		result.append(shard["position"])
	return result


func shard_damages() -> PackedFloat64Array:
	var result := PackedFloat64Array()
	for shard in _shards:
		result.append(float(shard["damage"]))
	return result


func remaining_lifetimes() -> PackedFloat64Array:
	# Active seconds each live shard has left (tests: pause freezes them).
	var result := PackedFloat64Array()
	for shard in _shards:
		result.append(float(shard["remaining"]))
	return result


# Read-only draw accessors for ScattergunnerPixelFx (index < live_count(),
# oldest first; no allocation per call).
func shard_point(index: int) -> Vector3:
	return _shards[index]["position"]


func shard_serial(index: int) -> int:
	return int(_shards[index].get("serial", 0))


func shard_age(index: int) -> float:
	# Active seconds since the drop (advance() only runs in PLAYING steps).
	return LIFETIME - float(_shards[index]["remaining"])


func visual_count() -> int:
	return visual_nodes().size()


func visual_nodes() -> Array[MeshInstance3D]:
	# The slivers this model OWNS for its live shards, oldest first.
	var result: Array[MeshInstance3D] = []
	for shard in _shards:
		var visual: Variant = shard.get("visual", null)
		if is_instance_valid(visual) and not (visual as Node).is_queued_for_deletion():
			result.append(visual as MeshInstance3D)
	return result


func drop(point: Vector3, floor_y: float, damage: float, attack_id: int, effect_root: Node, flow: RunFlow) -> bool:
	# See CREATION. Returns true when a shard now lies on the floor. A pellet
	# resolving in the same physics step that queued a choice or a travel
	# still drops (like its kill still counts); a secured finale or a result
	# never gets a new shard.
	if flow != null and (not flow.accepts_same_frame_events() or flow.secured):
		refused_flow += 1
		return false
	if not is_finite(damage) or damage <= 0.0:
		return false
	var spatial := effect_root as Node3D
	if spatial == null or not spatial.is_inside_tree():
		return false
	var ground: Variant = queries.ground_below(spatial.get_world_3d().direct_space_state, point, floor_y, GROUND_TOLERANCE)
	if not (ground is Vector3):
		refused_no_ground += 1
		return false
	if _shards.size() >= MAX_SHARDS:
		var oldest: Dictionary = _shards.pop_front()
		_free_visual(oldest.get("visual", null))
		replaced += 1
	var at: Vector3 = ground
	var visual := _make_visual(effect_root, at)
	_shards.append({"position": at, "damage": damage, "remaining": LIFETIME, "attack_id": attack_id,
		"serial": _serial, "visual": visual})
	dropped += 1
	max_alive_seen = maxi(max_alive_seen, _shards.size())
	shard_dropped.emit(attack_id)
	return true


func clear() -> void:
	cleared += _shards.size()
	for shard in _shards:
		_free_visual(shard.get("visual", null))
	_shards.clear()
	_cursor = 0


func advance(delta: float, effect_root: Node, flow: RunFlow) -> void:
	# One PLAYING physics step: age, then at most MAX_QUERIES_PER_STEP shards
	# look for one enemy each (round robin).
	queries_last_step = 0
	var step := maxf(delta, 0.0)
	for index in range(_shards.size() - 1, -1, -1):
		var shard: Dictionary = _shards[index]
		shard["remaining"] = float(shard["remaining"]) - step
		if float(shard["remaining"]) <= 0.0:
			_free_visual(shard.get("visual", null))
			_shards.remove_at(index)
			expired += 1
	if _shards.is_empty():
		_cursor = 0
		return
	var spatial := effect_root as Node3D
	if spatial == null or not spatial.is_inside_tree():
		return
	var space := spatial.get_world_3d().direct_space_state
	var budget := mini(MAX_QUERIES_PER_STEP, _shards.size())
	var visited := 0
	_cursor = _cursor % _shards.size()
	while visited < budget and not _shards.is_empty():
		if flow != null and not flow.is_playing():
			break
		if _cursor >= _shards.size():
			_cursor = 0
		visited += 1
		queries_last_step += 1
		if _try_hit(_cursor, space):
			# The shard at _cursor was removed; the next one moved into it.
			continue
		_cursor += 1
	max_queries_seen = maxi(max_queries_seen, queries_last_step)


func _try_hit(index: int, space: PhysicsDirectSpaceState3D) -> bool:
	var shard: Dictionary = _shards[index]
	var at: Vector3 = shard["position"]
	var best: Node3D = null
	var best_distance := INF
	for enemy in queries.enemies_in_cylinder(space, at + Vector3.DOWN * 0.2, TRIGGER_RADIUS, 2.2, MAX_CANDIDATES):
		if not EffectQueries.usable_target(enemy, at.y, MAX_VERTICAL_GAP):
			continue
		var offset := enemy.global_position - at
		offset.y = 0.0
		var distance := offset.length_squared()
		if distance < best_distance:
			best = enemy
			best_distance = distance
	if best == null:
		return false
	if not queries.line_clear(space, at + Vector3.UP * 0.4, best.global_position + Vector3.UP * 0.4):
		return false
	var damage := float(shard["damage"])
	_free_visual(shard.get("visual", null))
	_shards.remove_at(index)
	hits += 1
	damage_dealt += damage
	# Audio event before the damage (a kill may open a choice mid-step), then
	# the strike accent at this shard's floor point (presentation only).
	shard_struck.emit()
	shard_hit_at.emit(at)
	best.call("take_attributed_hit", damage, DamageSource.SHRAPNEL)
	return true


func _free_visual(visual: Variant) -> void:
	if is_instance_valid(visual):
		(visual as Node).queue_free()


func _make_visual(effect_root: Node, at: Vector3) -> MeshInstance3D:
	# The shard's owned node: its pixel ground shadow (see VISUALS). Not
	# rotated: the cells stay on the 0.10 m ground grid. Shape variety comes
	# from the serial (ScattergunnerPixelArt.shard_shape), never from an RNG.
	var sliver := MeshInstance3D.new()
	_serial += 1
	sliver.name = "Shrapnel_%d" % _serial
	sliver.set_meta(VISUAL_META, VISUAL_KIND)
	sliver.mesh = shared_shard_mesh()
	sliver.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	effect_root.add_child(sliver)
	sliver.global_position = at + Vector3.UP * SHADOW_LIFT
	return sliver


static func shared_shard_mesh() -> Mesh:
	# The one shared, immutable shard shadow plane (prewarmed by the renderer).
	return ScatterArt.shard_shadow_mesh()
