extends "res://scripts/ultimates/effects/ultimate_effect.gd"

# ---------------------------------------------------------------------------
# CROSSFIRE (first Scattergunner Ultimate). A 10 s weapon modifier: every
# ACCEPTED REGULAR trigger launches ONE advancing LATTICE (playtest rework
# 2026-12-07; replaces the former four isolated muzzle side arms).
#
# TRIGGERS (unchanged contract)
#   Exactly one lattice per Player trigger_fired (a valid trigger pull after
#   the normal salvo left): never per pellet, never for the Double Blast
#   follow-up (payload.is_follow_up: ignored and counted), never on a
#   blocked, paused or disabled attempt. The normal salvo is untouched.
#
# GEOMETRY (all numbers in UltimateCatalog TUNING[CROSSFIRE])
#   CARRIER  one record flying along the aim at carrier_speed for
#            carrier_range metres. While it lives it EMITS `emissions` times,
#            every emit_interval seconds (the first at its first step): ONE
#            left and ONE right BRANCH from its current position.
#   BRANCH   moves perpendicular to the aim at branch_speed for branch_range
#            lateral metres while keeping branch_forward_keep of the carrier's
#            forward speed, so consecutive emissions form a wide chevron WALL
#            that ADVANCES with the carrier (never a stationary cross around
#            the player, never just a wider fan). Branches NEVER emit: one
#            generation, no recursion, no ordinary skill proc.
#   Per trigger: 1 carrier + 2 x emissions branches (17 records).
#
# DAMAGE AND LEDGERS
#   hit_d x D per damaging hit (D = the shotgun's TOTAL trigger budget frozen
#   at activation, never per pellet), kind ULTIMATE (no crit, knockback,
#   Heavy Impact, Powder Mark, Shrapnel, bleed or charge). A LATTICE LEDGER
#   per trigger lets every enemy take at most ONE hit from that trigger's
#   whole lattice (a repeat contact passes through without damage) and at
#   most max_hits_per_trigger distinct targets: the per-trigger budget is
#   max_hits_per_trigger x hit_d x D (12 x 0.3 D = 3.6 D). Further contacts
#   are refused and counted (cap_refusals). Pierce: a carrier damages up to
#   carrier_pierce targets, a branch up to branch_pierce, then it is spent.
#
# COLLISION AND BUDGETS
#   Every record sweeps its own movement with ONE reused ray query (world +
#   enemy hit layers, the bullets' own approach), at most max_sweeps sweeps
#   per record and physics step (a pierced or excluded target re-sweeps the
#   rest). The FIRST WALL stops that lane (a stopped carrier emits no more).
#   Caps: max_live_records simultaneous records, max_spawns_per_step new
#   records per physics step; anything beyond is refused and counted. No
#   global enemy scan, no per-projectile node: every live record is ONE quad
#   of a single batched ImmediateMesh node (UltimateVisuals.KIND_LATTICE).
#
# LIFECYCLE
#   Records in flight end with the window (no damage). Pause/choices freeze
#   (advance is not called); travel, secured finale, result and
#   Restart/Title cancel everything without damage.
# ---------------------------------------------------------------------------

const BODY := preload("res://scripts/physics/body_contacts.gd")
const CARRIER := 0
const BRANCH := 1
const CARRIER_SIZE := Vector2(0.42, 1.0)
const BRANCH_SIZE := Vector2(0.95, 0.34)

var hit_damage: float = 0.0
var _records: Array[Dictionary] = []
var _groups: Dictionary = {}
var _group_serial: int = 0
var _spawned_this_step: int = 0
var _ray := PhysicsRayQueryParameters3D.new()
var _batch: MeshInstance3D = null
# Diagnostics.
var triggers_seen: int = 0
var follow_ups_ignored: int = 0
var carriers_spawned: int = 0
var branches_spawned: int = 0
var emissions_done: int = 0
var records_refused: int = 0
var lattice_hits: int = 0
var lattice_damage: float = 0.0
var ledger_repeats: int = 0
var cap_refusals: int = 0
var lane_walls: int = 0
var records_expired: int = 0
var records_spent: int = 0
var max_live_seen: int = 0
var max_spawned_step: int = 0
var max_rays_step: int = 0
var max_group_hits: int = 0


func _init() -> void:
	super(Catalog.CROSSFIRE)
	_ray.collision_mask = BODY.WORLD | BODY.ENEMY_HIT
	_ray.collide_with_areas = false
	_ray.collide_with_bodies = true
	_ray.hit_from_inside = true


func begin(ctx: UltimateContext) -> void:
	super.begin(ctx)
	hit_damage = float(tuning["hit_d"]) * reference_damage
	_spawned_this_step = 0
	_records.clear()
	_groups.clear()
	Visuals.release(_batch)
	_batch = Visuals.make_batch(ctx.effects, Visuals.KIND_LATTICE, _next_order())
	ctx.play(Catalog.sfx(id))


func trigger_budget() -> float:
	# The documented maximum extra damage of ONE trigger (targets x hit).
	return float(int(tuning["max_hits_per_trigger"])) * hit_damage


func on_trigger(origin: Vector3, aim: Vector3, payload: AttackPayload, ctx: UltimateContext) -> void:
	if not active or payload == null or not ctx.is_live():
		return
	if payload.is_follow_up:
		follow_ups_ignored += 1
		return
	var flat := Vector3(aim.x, 0.0, aim.z)
	if flat.length_squared() < 0.0001:
		return
	triggers_seen += 1
	flat = flat.normalized()
	_group_serial += 1
	var group := _group_serial
	var hits: Dictionary = {}
	_groups[group] = {"hits": hits, "records": 0}
	var speed := float(tuning["carrier_speed"])
	if _admit():
		var carrier := _record(CARRIER, group, origin, flat * speed, float(tuning["carrier_range"]) / speed,
			int(tuning["carrier_pierce"]), flat)
		carrier["emit_left"] = int(tuning["emissions"])
		carrier["emit_timer"] = 0.0
		_records.append(carrier)
		carriers_spawned += 1
	_drop_empty_group(group)
	_note_live()
	_update_visuals(ctx)


func _admit() -> bool:
	# The spawn caps of ONE new record (refused records are counted).
	if _records.size() >= int(tuning["max_live_records"]) or _spawned_this_step >= int(tuning["max_spawns_per_step"]):
		records_refused += 1
		return false
	_spawned_this_step += 1
	max_spawned_step = maxi(max_spawned_step, _spawned_this_step)
	return true


func _record(kind: int, group: int, position: Vector3, velocity: Vector3, life: float, pierce: int,
		heading: Vector3) -> Dictionary:
	var excluded: Array[RID] = []
	var group_data: Dictionary = _groups[group]
	group_data["records"] = int(group_data["records"]) + 1
	return {"kind": kind, "group": group, "position": position, "velocity": velocity, "life": life,
		"pierce": pierce, "heading": heading, "excluded": excluded, "emit_left": 0, "emit_timer": 0.0}


func advance(delta: float, ctx: UltimateContext) -> void:
	_spawned_this_step = 0
	if not active:
		return
	remaining -= delta
	if remaining <= 0.000001:
		# Records in flight end with the window, without damage.
		finish(ctx)
		return
	var space := ctx.space()
	var rays_before := queries_issued
	# Emissions first (from the carriers' current positions), then movement.
	# Only records alive at the start of the step emit; new branches move from
	# this step on. Bounded: one emission per carrier and step.
	var count := _records.size()
	for index in range(count):
		var record: Dictionary = _records[index]
		if int(record["kind"]) != CARRIER or int(record["emit_left"]) <= 0:
			continue
		record["emit_timer"] = float(record["emit_timer"]) - delta
		if float(record["emit_timer"]) > 0.000001:
			continue
		record["emit_timer"] = float(record["emit_timer"]) + float(tuning["emit_interval"])
		record["emit_left"] = int(record["emit_left"]) - 1
		_emit(record)
	for index in range(_records.size() - 1, -1, -1):
		if not ctx.is_live():
			break
		if index >= _records.size():
			continue
		var record: Dictionary = _records[index]
		var gone := _step_record(record, delta, space, ctx)
		if not active:
			# A kill inside this step secured the finale / opened a result: the
			# controller already cancelled and cleared everything.
			return
		if gone:
			_remove_at(index)
	max_rays_step = maxi(max_rays_step, queries_issued - rays_before)
	_note_live()
	_update_visuals(ctx)


func _emit(carrier: Dictionary) -> void:
	var heading: Vector3 = carrier["heading"]
	var side := heading.cross(Vector3.UP).normalized()
	var forward := heading * float(tuning["carrier_speed"]) * float(tuning["branch_forward_keep"])
	var lateral := float(tuning["branch_speed"])
	var life := float(tuning["branch_range"]) / maxf(lateral, 0.01)
	emissions_done += 1
	var start: Vector3 = carrier["position"]
	for side_sign: float in [-1.0, 1.0]:
		if not _admit():
			continue
		var branch := _record(BRANCH, int(carrier["group"]), start, side * lateral * side_sign + forward,
			life, int(tuning["branch_pierce"]), heading)
		_records.append(branch)
		branches_spawned += 1


func _step_record(record: Dictionary, delta: float, space: PhysicsDirectSpaceState3D, ctx: UltimateContext) -> bool:
	# Returns true when the record is gone (wall, pierce spent, life over).
	var from: Vector3 = record["position"]
	var step_time := minf(delta, float(record["life"]))
	var to: Vector3 = from + (record["velocity"] as Vector3) * step_time
	if space != null:
		var excluded: Array[RID] = record["excluded"]
		var group: Dictionary = _groups.get(int(record["group"]), {})
		var hits: Dictionary = group.get("hits", {})
		var sweep_from := from
		for sweep in range(int(tuning["max_sweeps"])):
			_ray.from = sweep_from
			_ray.to = to
			_ray.exclude = excluded
			queries_issued += 1
			var hit := space.intersect_ray(_ray)
			if hit.is_empty():
				break
			var collider := hit.get("collider") as Node3D
			var impact: Vector3 = hit.get("position", to)
			if collider == null or not collider.has_method("take_attributed_hit"):
				lane_walls += 1
				record["position"] = impact
				return true
			excluded.append(hit["rid"])
			sweep_from = impact
			if not usable(collider, from.y - float(tuning["shot_height"])):
				continue
			var key := collider.get_instance_id()
			if hits.has(key):
				ledger_repeats += 1
				continue
			if hits.size() >= int(tuning["max_hits_per_trigger"]):
				cap_refusals += 1
				continue
			hits[key] = true
			max_group_hits = maxi(max_group_hits, hits.size())
			lattice_hits += 1
			lattice_damage += hit_damage
			ctx.strike(collider, hit_damage, DamageSource.ULTIMATE)
			record["pierce"] = int(record["pierce"]) - 1
			if int(record["pierce"]) <= 0:
				records_spent += 1
				record["position"] = impact
				return true
			if not ctx.is_live():
				return false
	record["position"] = to
	record["life"] = float(record["life"]) - step_time
	if float(record["life"]) <= 0.000001:
		records_expired += 1
		return true
	return false


func _remove_at(index: int) -> void:
	var group_id := int(_records[index]["group"])
	_records.remove_at(index)
	if _groups.has(group_id):
		var group: Dictionary = _groups[group_id]
		group["records"] = int(group["records"]) - 1
		_drop_empty_group(group_id)


func _drop_empty_group(group_id: int) -> void:
	# A trigger's ledger lives exactly as long as one of its records.
	if _groups.has(group_id) and int((_groups[group_id] as Dictionary)["records"]) <= 0:
		_groups.erase(group_id)


func _note_live() -> void:
	max_live_seen = maxi(max_live_seen, _records.size())


func _update_visuals(ctx: UltimateContext) -> void:
	if not Visuals.alive(_batch):
		return
	var mesh := _batch.mesh as ImmediateMesh
	if mesh == null:
		return
	mesh.clear_surfaces()
	if _records.is_empty():
		_batch.visible = false
		return
	# The node sits at the player's feet (a readable anchor for tests and
	# culling); the quads are written relative to it.
	var anchor := ctx.feet()
	_batch.global_transform = Transform3D(Basis.IDENTITY, anchor)
	_batch.visible = true
	mesh.surface_begin(Mesh.PRIMITIVE_TRIANGLES)
	for record in _records:
		var carrier := int(record["kind"]) == CARRIER
		var heading: Vector3 = record["heading"]
		var across := heading.cross(Vector3.UP).normalized()
		var size := CARRIER_SIZE if carrier else BRANCH_SIZE
		var center: Vector3 = (record["position"] as Vector3) - anchor
		var half_along := heading * size.y * 0.5
		var half_across := across * size.x * 0.5
		var color := Visuals.CARRIER_COLOR if carrier else Visuals.BRANCH_COLOR
		var corners: Array[Vector3] = [center - half_along - half_across, center - half_along + half_across,
			center + half_along + half_across, center + half_along - half_across]
		for vertex_index: int in [0, 1, 2, 0, 2, 3]:
			mesh.surface_set_color(color)
			mesh.surface_set_normal(Vector3.UP)
			mesh.surface_add_vertex(corners[vertex_index])
		if not carrier:
			# Short swept trails and perpendicular bars make each travelling
			# branch read as a crossing strand rather than a solid chevron.
			var velocity: Vector3 = record["velocity"]
			var travel := velocity.normalized()
			var transverse := travel.cross(Vector3.UP).normalized()
			var trail_length := minf(velocity.length() * 0.1, 2.0)
			_draw_strand(mesh, center - travel * trail_length * 0.5, travel, transverse,
				trail_length, 0.1, color)
			_draw_strand(mesh, center, transverse, travel, 1.4, 0.1, Visuals.CARRIER_COLOR)
	mesh.surface_end()


func _draw_strand(mesh: ImmediateMesh, center: Vector3, along: Vector3, across: Vector3,
		length: float, width: float, color: Color) -> void:
	var forward := along * length * 0.5
	var side := across * width * 0.5
	var corners: Array[Vector3] = [center - forward - side, center - forward + side,
		center + forward + side, center + forward - side]
	for index: int in [0, 1, 2, 0, 2, 3]:
		mesh.surface_set_color(color)
		mesh.surface_set_normal(Vector3.UP)
		mesh.surface_add_vertex(corners[index])


func live_record_count() -> int:
	return _records.size()


func live_arm_count() -> int:
	# Former name, kept for older diagnostics: every live lattice record.
	return _records.size()


func carrier_count() -> int:
	var count := 0
	for record in _records:
		if int(record["kind"]) == CARRIER:
			count += 1
	return count


func record_positions(kind: int = -1) -> Array[Vector3]:
	# Tests and the visual fixture: world positions of the live records.
	var result: Array[Vector3] = []
	for record in _records:
		if kind < 0 or int(record["kind"]) == kind:
			result.append(record["position"] as Vector3)
	return result


func group_count() -> int:
	return _groups.size()


func batch_node() -> MeshInstance3D:
	return _batch if Visuals.alive(_batch) else null


func finish(ctx: UltimateContext) -> void:
	super.finish(ctx)
	_clear_visuals()


func _clear_visuals() -> void:
	_records.clear()
	_groups.clear()
	Visuals.release(_batch)
	_batch = null


func owned_visuals() -> Array[MeshInstance3D]:
	return collect_visuals([_batch])


func snapshot() -> Dictionary:
	var data := super.snapshot()
	data.merge({"hit_damage": hit_damage, "trigger_budget": trigger_budget(), "live_records": _records.size(),
		"groups": _groups.size(), "triggers_seen": triggers_seen, "follow_ups_ignored": follow_ups_ignored,
		"carriers_spawned": carriers_spawned, "branches_spawned": branches_spawned, "emissions_done": emissions_done,
		"records_refused": records_refused, "lattice_hits": lattice_hits, "lattice_damage": lattice_damage,
		"ledger_repeats": ledger_repeats, "cap_refusals": cap_refusals, "lane_walls": lane_walls,
		"records_expired": records_expired, "records_spent": records_spent, "max_live_seen": max_live_seen,
		"max_spawned_step": max_spawned_step, "max_rays_step": max_rays_step, "max_group_hits": max_group_hits})
	return data
