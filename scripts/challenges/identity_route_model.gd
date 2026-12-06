class_name IdentityRouteModel
extends RefCounted

# ---------------------------------------------------------------------------
# IdentityRouteModel: the pure, per-run state of ONE started identity route
# (the Abandoned Caravan's Human "Last Light" DEFEND route or its Mutated
# "Returning Trail" TRAIL route). IdentityEncounter owns the nodes, physics
# probes, spawns, input and the reward; this model only counts, so every rule
# is testable without a scene.
#
# DEFEND
#   credit(delta, inside) adds ACTIVE seconds while the player stands inside
#   the circle, at most MAX_CREDIT_STEP per call (one long frame can never
#   skip the waves), never above total_seconds. Outside adds nothing and
#   never resets. Each wave starts ONCE when `credited >= at` (unique flags;
#   travel, replays and re-entry never restart a wave).
# TRAIL
#   investigate(index) accepts ONLY the current waypoint (in order); completed
#   waypoints stay completed. The single ambush wave starts once after the
#   last waypoint was investigated.
#
# SPAWN LEDGER (both routes; bounded by the authored wave sizes)
#   pending  entries waiting for a safe telegraphed point and a free live
#            slot: {"wave", "point" (Vector3 or null), "telegraph" seconds}
#   live     instance id -> {"wave", "node" (WeakRef)}
#   note_defeated(id)  a GENUINE death (the enemy's `defeated` signal): the
#                      actor leaves the ledger and counts as killed
#   requeue(id)        a removal WITHOUT death (distance cleanup, cap
#                      replacement, crowd thinning, travel clean-up, a
#                      deleted node): the actor's slot goes back to pending
#                      (a replacement, never a kill and never a second wave)
#   admitted + replacements - killed - live - pending stays consistent:
#   live + pending + killed == total enemies of the started waves.
#
# SUCCESS
#   DEFEND: credited >= total_seconds AND every wave started AND pending and
#   live are empty. TRAIL: every waypoint investigated AND the ambush started
#   AND pending and live are empty. A removal can never make a route succeed
#   (it refills pending).
# ---------------------------------------------------------------------------

const KIND_DEFEND := &"defend"
const KIND_TRAIL := &"trail"
const MAX_CREDIT_STEP := 0.25
const SNAPSHOT_VERSION := 1

var kind: StringName = KIND_DEFEND
var enemy_id: String = ""
# DEFEND
var total_seconds: float = 0.0
var credited: float = 0.0
# Waves: {"at": float, "count": int, "started": bool}. The TRAIL route has one
# ambush wave (at = -1: started by the last waypoint).
var waves: Array[Dictionary] = []
# TRAIL
var waypoints: Array[Vector3] = []
var investigated: int = 0
# SPAWN LEDGER
var pending: Array[Dictionary] = []
var live: Dictionary = {}
var admitted: int = 0
var killed: int = 0
var replacements: int = 0
# Diagnostics (never gameplay).
var cap_waits: int = 0
var placement_retries: int = 0
var rejected_investigations: int = 0
var ignored_deltas: int = 0


static func defend(seconds: float, counts: PackedInt32Array, starts: PackedFloat32Array, enemy: String) -> IdentityRouteModel:
	var route := IdentityRouteModel.new()
	route.kind = KIND_DEFEND
	route.enemy_id = enemy
	route.total_seconds = maxf(0.0, seconds)
	for index in range(counts.size()):
		var at := float(starts[index]) if index < starts.size() else 0.0
		route.waves.append({"at": clampf(at, 0.0, route.total_seconds), "count": maxi(0, counts[index]),
			"started": false})
	return route


static func trail(points: Array[Vector3], ambush: int, enemy: String) -> IdentityRouteModel:
	var route := IdentityRouteModel.new()
	route.kind = KIND_TRAIL
	route.enemy_id = enemy
	route.waypoints = points.duplicate()
	route.waves.append({"at": -1.0, "count": maxi(0, ambush), "started": false})
	return route


# ------------------------------------------------------------------ defend --

func credit(delta: float, inside: bool) -> float:
	# See DEFEND. Returns the seconds actually credited.
	if not is_finite(delta) or delta < 0.0:
		ignored_deltas += 1
		return 0.0
	if kind != KIND_DEFEND or delta <= 0.0:
		return 0.0
	if not inside:
		return 0.0
	var step := minf(minf(delta, MAX_CREDIT_STEP), maxf(0.0, total_seconds - credited))
	credited += step
	return step


func remaining_seconds() -> float:
	return maxf(0.0, total_seconds - credited)


func credit_ratio() -> float:
	return clampf(credited / maxf(total_seconds, 0.001), 0.0, 1.0)


# ------------------------------------------------------------------- trail --

func current_waypoint() -> int:
	# Index of the waypoint to investigate next, or -1 when all are done.
	if kind != KIND_TRAIL or investigated >= waypoints.size():
		return -1
	return investigated


func investigate(index: int) -> bool:
	# Only the CURRENT waypoint, in order (see TRAIL).
	if kind != KIND_TRAIL or index != current_waypoint():
		rejected_investigations += 1
		return false
	investigated += 1
	return true


func last_waypoint() -> Variant:
	if waypoints.is_empty():
		return null
	return waypoints[waypoints.size() - 1]


func replace_waypoint(index: int, point: Vector3) -> bool:
	# A not yet investigated waypoint that became obstructed moves (the
	# encounter validated the new point); investigated ones never move.
	if kind != KIND_TRAIL or index < investigated or index >= waypoints.size() or not point.is_finite():
		return false
	waypoints[index] = point
	return true


# ------------------------------------------------------------------- waves --

func due_waves() -> Array[int]:
	# Waves that must start now and have not started yet.
	var due: Array[int] = []
	for index in range(waves.size()):
		var wave: Dictionary = waves[index]
		if bool(wave.started):
			continue
		if kind == KIND_DEFEND and credited + 0.00001 >= float(wave.at):
			due.append(index)
		elif kind == KIND_TRAIL and not waypoints.is_empty() and investigated >= waypoints.size():
			due.append(index)
	return due


func start_wave(index: int, telegraph: float) -> int:
	# Marks the wave started (once) and queues its enemies. Returns the count.
	if index < 0 or index >= waves.size() or bool(waves[index].started):
		return 0
	waves[index].started = true
	var count := int(waves[index].count)
	for _unit in range(count):
		pending.append({"wave": index, "point": null, "telegraph": maxf(0.0, telegraph)})
	return count


func all_waves_started() -> bool:
	for wave in waves:
		if not bool(wave.started):
			return false
	return true


func total_enemies() -> int:
	var total := 0
	for wave in waves:
		total += int(wave.count)
	return total


func started_enemies() -> int:
	var total := 0
	for wave in waves:
		if bool(wave.started):
			total += int(wave.count)
	return total


func remaining_enemies() -> int:
	# Enemies of started waves that still have to be genuinely defeated.
	return pending.size() + live.size()


# ----------------------------------------------------------- spawn ledger --

func note_spawned(entry: Dictionary, instance_id: int, node: Object) -> void:
	# `entry` was the pending head; the caller removed it from `pending`.
	live[instance_id] = {"wave": int(entry.get("wave", 0)), "node": weakref(node)}
	admitted += 1


func note_defeated(instance_id: int) -> bool:
	# A genuine death of a tracked actor (duplicates/foreign ids: false).
	if not live.has(instance_id):
		return false
	live.erase(instance_id)
	killed += 1
	return true


func requeue(instance_id: int, telegraph: float) -> bool:
	# A removal without death: the slot returns to pending (see SPAWN LEDGER).
	if not live.has(instance_id):
		return false
	var entry: Dictionary = live[instance_id]
	live.erase(instance_id)
	pending.append({"wave": int(entry.wave), "point": null, "telegraph": maxf(0.0, telegraph)})
	replacements += 1
	return true


func is_settled() -> bool:
	return pending.is_empty() and live.is_empty()


func is_success() -> bool:
	if not all_waves_started() or not is_settled():
		return false
	if kind == KIND_DEFEND:
		return credited + 0.00001 >= total_seconds
	return not waypoints.is_empty() and investigated >= waypoints.size()


func clear_transient() -> void:
	# RESULT / teardown: no pending spawn may survive (live actors are owned
	# by the arena and freed with it; their ids are forgotten here).
	pending.clear()
	live.clear()


func snapshot() -> Dictionary:
	var wave_rows: Array = []
	for wave in waves:
		wave_rows.append({"at": wave.at, "count": wave.count, "started": wave.started})
	return {"version": SNAPSHOT_VERSION, "kind": kind, "enemy": enemy_id, "total_seconds": total_seconds,
		"credited": snappedf(credited, 0.0001), "waves": wave_rows, "waypoints": waypoints.duplicate(),
		"investigated": investigated, "pending": pending.size(), "live": live.size(), "admitted": admitted,
		"killed": killed, "replacements": replacements, "cap_waits": cap_waits,
		"placement_retries": placement_retries, "rejected_investigations": rejected_investigations,
		"ignored_deltas": ignored_deltas}
