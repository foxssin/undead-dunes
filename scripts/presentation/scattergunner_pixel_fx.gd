extends Node3D

# ---------------------------------------------------------------------------
# ScattergunnerPixelFx: the run-owned, bounded presentation of the
# Scattergunner's attacks (Scattergunner pixel effects). ONE instance per CombatController (its
# child, like GunslingerPixelFx, so the effect-root clean-up of an area swap
# never frees it); Restart and Title free it with the scene. Art:
# scripts/presentation/scattergunner_pixel_art.gd. Presentation only: it
# never decides contact, damage, timing, caps or audio, and plays no sound.
#
# WHAT IS DRAWN (all through ONE MultiMeshInstance3D = one draw call)
#   pellets   every live OWNED pellet (CombatController.spawn_bullet calls
#             track_projectile; bullet.gd hides the sphere and particle trail
#             of such a pellet). Direction from the pellet's live direction.
#             At most MAX_PROJECTILES records (the existing 256-bullet cap).
#   shards    one upright 5 x 4 sprite per LIVE ShrapnelField shard, read from
#             the field every sync (position, serial, active age): it follows
#             its real shard and is gone the moment the shard is hit, expires,
#             is replaced or cleared. The field's own per-shard node is the
#             shard's ground shadow (visual ownership stays in the field).
#   bursts    short flipbooks with hard per-kind budgets (sum <= MAX_TRANSIENT):
#               MUZZLE  4   one per ACCEPTED volley: PRIMARY for a trigger,
#                           FOLLOW (own smaller drawing) for the real delayed
#                           Double Blast volley; follows the shooter
#               HIT    16   REAL direct pellet contacts, at most HITS_PER_FRAME
#                           new ones per physics frame (the rest are counted
#                           in throttled_hits); pierce-through = reduced fleck
#               IMPACT  6   CONFIRMED Heavy Impact body collisions
#               STING   8   REAL shard strikes
#               DUST    2   real Backpedal activations (Player.backpedal_procs
#                           grew), at the feet
#             A full kind evicts its OLDEST burst (counted in overflowed):
#             only decoration is ever dropped, never a pellet, hit or event.
#
# CLOCK
# advance(delta) is the ONLY clock: CombatController.advance_effects calls it
# once per PLAYING physics step, so pause, level-up and every modal, the
# result, travel and the secured finale freeze every frame. A long step shows
# the correct later frame or ends the burst (no catch-up). Shard frames use the
# field's own active age. No tween, timer or shader TIME. _process() only
# copies live positions and the camera basis into the instance buffer (it runs
# while paused so a paused capture or a clear() is shown at once).
#
# CLEARING
# clear() (area travel, secured finale, run result) drops every burst and
# forgets the Backpedal baseline. Pellet records belong to live bullets and are
# pruned as they disappear; shard sprites exist only while the field has them.
#
# IMPACT DEPTH
# A Heavy Impact puff stands on the floor point of the REAL contact, i.e.
# BETWEEN two touching upright bodies, so its upright quad covers both bodies'
# lower silhouettes on screen. The arena camera looks down ~55 degrees: a body
# of radius R reaches (R + u * sin) / cos metres toward the camera at screen
# height u above the floor anchor, far more than a small fixed nudge (with
# 0.3 m the whole 15 x 12 puff lay inside both bodies and was depth-hidden).
# The puff is therefore lifted along the camera BACK vector by impact_lift():
# exactly enough for the full cell to clear a standard body
# (IMPACT_BODY_CLEARANCE; ~1.73 m with the arena camera), never less than
# IMPACT_NUDGE, never more than IMPACT_MAX_LIFT. With the orthographic arena
# camera a shift along its back vector does not move the projected anchor
# (screen position, floor contact and pivot are unchanged). Depth testing
# stays on: any surface standing more than R + cell height * sin (~1 m) in
# front of the contact toward the camera (a third body, a wall) still hides
# the whole puff, and a larger body (tank) still covers it near its own axis.
# Only IMPACT uses it; every other accent keeps its fixed nudge.
#
# CULLING BOUNDS
# Same rule as GunslingerPixelFx (the surface is unbounded): every sync writes
# the quads in the view's LOCAL space and accumulates the exact local box of
# every written quad's four corners; that box + BOUNDS_MARGIN becomes the
# view's custom_aabb. Never a fixed range around the world origin, never a
# huge always-visible box. With nothing drawn the previous box stays
# (visible_instance_count = 0).
# ---------------------------------------------------------------------------

const Shotguns := preload("res://scripts/presentation/actors/shotgun_art.gd")
const LookView := preload("res://scripts/presentation/actors/weapon_look_view.gd")
const Art := preload("res://scripts/presentation/scattergunner_pixel_art.gd")

const MAX_PROJECTILES := 256
# ShrapnelField.MAX_SHARDS (the source of truth; mirrored for the buffer size).
const MAX_SHARDS := 32
const MUZZLE_BUDGET := 4
const HIT_BUDGET := 16
const IMPACT_BUDGET := 6
const STING_BUDGET := 8
const DUST_BUDGET := 2
const MAX_TRANSIENT := MUZZLE_BUDGET + HIT_BUDGET + IMPACT_BUDGET + STING_BUDGET + DUST_BUDGET
const HITS_PER_FRAME := 6
const BURST_KINDS: Array[int] = [Art.Kind.MUZZLE, Art.Kind.HIT, Art.Kind.IMPACT, Art.Kind.STING, Art.Kind.DUST]
# The visible barrel tip along the real firing ray.
const MUZZLE_FORWARD := 0.5
# Small shifts toward the camera so depth-tested accents are not swallowed by
# the struck body or the floor; they never move a gameplay position.
const MUZZLE_NUDGE := 0.12
const HIT_NUDGE := 0.35
# The Heavy Impact puff's lift is derived from the camera (impact_lift, see
# IMPACT DEPTH); IMPACT_NUDGE is only its floor, IMPACT_MAX_LIFT its bound.
const IMPACT_NUDGE := 0.3
const IMPACT_MAX_LIFT := 2.0
# The radius of the standard enemy body (enemy.tscn capsule, walker.tres) the
# puff must read in front of.
const IMPACT_BODY_CLEARANCE := 0.45
const STING_NUDGE := 0.15
const SHARD_NUDGE := 0.05
const DUST_NUDGE := 0.1
# Foot-pivot sprites stand this far above the floor point (no z-fighting row).
const FOOT_LIFT := 0.04
const BOUNDS_MARGIN := 0.25


class Burst:
	var kind: int = 0
	var variant: int = 0
	var age: float = 0.0
	var point := Vector3.ZERO
	var direction := Vector3.RIGHT
	# Muzzles follow their shooter (instance id; 0 = world-fixed).
	var follow_id: int = 0
	var offset := Vector3.ZERO
	var order: int = 0


var _player_id: int = 0
var _field: RefCounted = null
var _bursts: Array[Burst] = []
var _shots: Array[int] = []
var _launched := PackedFloat64Array()
var _launches: Array[LookView.Launch] = []
var _weapon_cells: Array[Array] = []
var _clock: float = 0.0
var _order: int = 0
var _view: MultiMeshInstance3D
var _seen_backpedal: int = -1
var _hit_frame: int = -1
var _hits_in_frame: int = 0

# Diagnostics (tests / the load fixture; gameplay never reads them).
var spawned := {}
var overflowed := {}
var muzzles_by_variant := {}
var hits_by_variant := {}
var throttled_hits: int = 0
var untracked_projectiles: int = 0
var peak_transient: int = 0
var peak_projectiles: int = 0
var drawn_instances: int = 0
var drawn_shards: int = 0
var clears: int = 0
var bounds_updates: int = 0

var _box_min := Vector3.ZERO
var _box_max := Vector3.ZERO
var _box_empty := true


# The shared atlas shader uses a negative UV width for the equipped sheet.
func _prepare_shotgun(player: Node3D) -> void:
	if player == null or not "weapon_look_view" in player:
		return
	var view := player.get("weapon_look_view") as LookView
	if view == null or not view.is_shotgun or view.sidearm_sprite == null:
		return
	var dimensions := Shotguns.ATLAS.get_size()
	for step in range(3, 9):
		for facing in 8:
			var rect := Shotguns.cell(view.sidearm_index, facing, step)
			var uv := Rect2(rect.position / dimensions, rect.size / dimensions)
			uv.size.x = -uv.size.x
			_weapon_cells.append([Rect2i(rect), rect.size * 0.5, uv])


func setup(player: Node3D, shrapnel_field: RefCounted) -> void:
	# Read the hand and animated barrel after the actor pose has settled.
	process_priority = 10
	# Call once after add_child (CombatController.setup). The atlas, shader
	# and shadow plane are built here, at run start (prewarmed, shared).
	_player_id = player.get_instance_id() if player != null else 0
	_field = shrapnel_field
	_prepare_shotgun(player)
	process_mode = Node.PROCESS_MODE_ALWAYS
	for kind in BURST_KINDS:
		spawned[kind] = 0
		overflowed[kind] = 0
	muzzles_by_variant = {Art.MUZZLE_PRIMARY: 0, Art.MUZZLE_FOLLOW: 0}
	Art.shard_shadow_mesh()
	var multimesh := MultiMesh.new()
	multimesh.transform_format = MultiMesh.TRANSFORM_3D
	multimesh.use_custom_data = true
	multimesh.mesh = Art.upright_quad()
	multimesh.instance_count = MAX_PROJECTILES + MAX_SHARDS + MAX_TRANSIENT
	multimesh.visible_instance_count = 0
	_view = MultiMeshInstance3D.new()
	_view.name = "ScattergunnerAtlasView"
	_view.multimesh = multimesh
	_view.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_view.custom_aabb = AABB(-Vector3.ONE * BOUNDS_MARGIN, Vector3.ONE * BOUNDS_MARGIN * 2.0)
	add_child(_view)


static func budget_for(kind: int) -> int:
	match kind:
		Art.Kind.MUZZLE:
			return MUZZLE_BUDGET
		Art.Kind.HIT:
			return HIT_BUDGET
		Art.Kind.IMPACT:
			return IMPACT_BUDGET
		Art.Kind.STING:
			return STING_BUDGET
		Art.Kind.DUST:
			return DUST_BUDGET
	return 0


# ------------------------------------------------------------------ input --

func track_projectile(bullet: Node3D) -> bool:
	# An owned pellet that entered the tree (CombatController.spawn_bullet).
	if bullet == null:
		return false
	if _shots.size() >= MAX_PROJECTILES:
		_prune_shots()
	if _shots.size() >= MAX_PROJECTILES:
		untracked_projectiles += 1
		return false
	_shots.append(bullet.get_instance_id())
	_launched.append(_clock)
	_launches.append(null)
	peak_projectiles = maxi(peak_projectiles, _shots.size())
	return true


func spawn_muzzle(origin: Vector3, direction: Vector3, variant: int) -> void:
	# ONE accepted volley (CombatController gates it).
	var burst := Burst.new()
	burst.kind = Art.Kind.MUZZLE
	burst.variant = clampi(variant, Art.MUZZLE_PRIMARY, Art.MUZZLE_FOLLOW)
	burst.direction = _flat(direction)
	burst.point = origin # The real volley already starts at the safe muzzle.
	var shooter := instance_from_id(_player_id) as Node3D
	if shooter != null and shooter.is_inside_tree():
		burst.follow_id = _player_id
		burst.offset = burst.point - shooter.global_position
		if not _weapon_cells.is_empty() and shooter.has_method(&"visual_muzzle"):
			# One visual origin per spread. Physics retains the obstruction-safe ray.
			var tip: Vector3 = shooter.call(&"visual_muzzle", burst.direction, origin)
			burst.offset = tip - shooter.global_position
			var view := shooter.get("weapon_look_view") as LookView
			var target := view.sight_target if view != null else Vector3.INF
			var launch := LookView.Launch.new(origin, tip, burst.direction, target)
			for i in range(_shots.size() - 1, -1, -1):
				if _launched[i] != _clock:
					break
				_launches[i] = launch
	muzzles_by_variant[burst.variant] = int(muzzles_by_variant.get(burst.variant, 0)) + 1
	_push(burst)


func spawn_hit(point: Vector3, direction: Vector3, pierces: bool) -> bool:
	# One REAL pellet contact; false when this frame's accent quota is used.
	var frame := Engine.get_physics_frames()
	if frame != _hit_frame:
		_hit_frame = frame
		_hits_in_frame = 0
	if _hits_in_frame >= HITS_PER_FRAME:
		throttled_hits += 1
		return false
	_hits_in_frame += 1
	var burst := Burst.new()
	burst.kind = Art.Kind.HIT
	burst.variant = Art.HIT_PIERCE if pierces else Art.HIT_PLAIN
	burst.point = point
	burst.direction = _flat(direction)
	hits_by_variant[burst.variant] = int(hits_by_variant.get(burst.variant, 0)) + 1
	_push(burst)
	return true


func spawn_impact(point: Vector3, direction: Vector3) -> void:
	# One CONFIRMED Heavy Impact collision (floor point under the contact).
	var burst := Burst.new()
	burst.kind = Art.Kind.IMPACT
	burst.point = point
	burst.direction = _flat(direction)
	_push(burst)


func spawn_sting(point: Vector3) -> void:
	# One REAL shard strike at the shard's floor point.
	var burst := Burst.new()
	burst.kind = Art.Kind.STING
	burst.point = point
	_push(burst)


func _spawn_dust(point: Vector3, direction: Vector3) -> void:
	var burst := Burst.new()
	burst.kind = Art.Kind.DUST
	burst.point = point
	burst.direction = _flat(direction)
	_push(burst)


func _push(burst: Burst) -> void:
	var same := 0
	var oldest := -1
	for index in range(_bursts.size()):
		if _bursts[index].kind != burst.kind:
			continue
		same += 1
		if oldest < 0 or _bursts[index].order < _bursts[oldest].order:
			oldest = index
	if same >= budget_for(burst.kind) and oldest >= 0:
		_bursts.remove_at(oldest)
		overflowed[burst.kind] = int(overflowed.get(burst.kind, 0)) + 1
	_order += 1
	burst.order = _order
	_bursts.append(burst)
	spawned[burst.kind] = int(spawned.get(burst.kind, 0)) + 1
	peak_transient = maxi(peak_transient, _bursts.size())


static func impact_lift(back: Vector3) -> float:
	# IMPACT DEPTH (see the header). Exact for an upright body of radius R:
	# along the camera back vector b (horizontal length c, vertical part b.y)
	# its front surface lies (R + u * b.y) / c in front of the floor anchor at
	# screen height u above it, so this lift keeps the whole IMPACT_SIZE cell
	# in front of a standard body. FOOT_LIFT cancels out of the comparison.
	var level := Vector2(back.x, back.z).length()
	if level < 0.001:
		return IMPACT_MAX_LIFT
	var cell_height := float(Art.IMPACT_SIZE.y) * Art.PIXEL_SIZE
	return clampf((IMPACT_BODY_CLEARANCE + cell_height * absf(back.y)) / level, IMPACT_NUDGE, IMPACT_MAX_LIFT)


static func _flat(direction: Vector3) -> Vector3:
	var flat := Vector3(direction.x, 0.0, direction.z)
	return flat.normalized() if flat.length_squared() > 0.000001 else Vector3.RIGHT


# ------------------------------------------------------------------ clock --

func advance(delta: float) -> void:
	# One PLAYING physics step (see CLOCK).
	var step_seconds := delta if is_finite(delta) and delta > 0.0 else 0.0
	_clock += step_seconds
	for index in range(_bursts.size() - 1, -1, -1):
		var burst := _bursts[index]
		burst.age += step_seconds
		if Art.frame_at(Art.timeline(burst.kind, burst.variant), burst.age) < 0:
			_bursts.remove_at(index)
	_watch_backpedal()


func _watch_backpedal() -> void:
	# A REAL Backpedal activation (Player._try_start_backpedal counted it):
	# one small slip accent at the feet, never per step.
	var player := instance_from_id(_player_id) as Node3D
	if player == null or not ("backpedal_procs" in player):
		return
	var procs := int(player.get("backpedal_procs"))
	if _seen_backpedal < 0:
		_seen_backpedal = procs
		return
	if procs > _seen_backpedal:
		_seen_backpedal = procs
		var aim := Vector3.RIGHT
		if "current_aim_direction" in player:
			aim = player.get("current_aim_direction")
		_spawn_dust(player.global_position, aim)


func clear() -> void:
	# Travel, secured finale, run result (see CLEARING).
	_bursts.clear()
	_seen_backpedal = -1
	_hit_frame = -1
	_hits_in_frame = 0
	clears += 1
	_sync()


# ------------------------------------------------------------------- draw --

func _process(_delta: float) -> void:
	_sync()


func refresh() -> void:
	# Tests / fixtures: copy the current state into the instance buffer now.
	_sync()


func _prune_shots() -> void:
	for index in range(_shots.size() - 1, -1, -1):
		var node := instance_from_id(_shots[index]) as Node3D
		if node == null or not node.is_inside_tree() or node.is_queued_for_deletion():
			_shots.remove_at(index)
			_launched.remove_at(index)
			_launches.remove_at(index)


func _sync() -> void:
	if _view == null:
		return
	var multimesh := _view.multimesh
	var camera: Camera3D = get_viewport().get_camera_3d() if is_inside_tree() else null
	if camera == null:
		multimesh.visible_instance_count = 0
		drawn_instances = 0
		drawn_shards = 0
		return
	var facing := camera.global_basis.orthonormalized()
	var right := facing.x
	var up := facing.y
	var back := facing.z
	var index := 0
	var world_to_view := _view.global_transform.affine_inverse()
	_box_empty = true
	_prune_shots()
	for id in _shots:
		if index >= MAX_PROJECTILES:
			break
		var node := instance_from_id(id) as Node3D
		var heading: Vector3 = node.get("direction")
		var at := node.global_position
		var cell: Array
		var weapon_row := not _weapon_cells.is_empty()
		var age := _clock - _launched[index]
		var launch := _launches[index]
		if launch != null:
			var weight := launch.remaining(at, age)
			if weight <= 0.0:
				_launches[index] = null
			else:
				at += launch.offset * weight
				if launch.progress != Vector3.ZERO:
					heading -= launch.offset * launch.progress.dot(heading)
		var row := Shotguns.sector(heading) if weapon_row else Art.octant_of(heading, right, up)
		if weapon_row:
			var tick := floori(age / Art.FAST) % 3
			cell = _weapon_cells[(3 + tick) * 8 + row]
		else:
			cell = Art.cell(Art.Kind.PELLET, 0, 0, row)
		var shot_axes := LookView.effect_axes(facing, heading, row, weapon_row)
		_write(multimesh, index, cell, at, shot_axes.x, shot_axes.y, back, 0.0, world_to_view)
		index += 1
	drawn_shards = 0
	if _field != null and _field.has_method("shard_point"):
		var shards := mini(int(_field.call("live_count")), MAX_SHARDS)
		for shard in range(shards):
			var serial := int(_field.call("shard_serial", shard))
			var age := float(_field.call("shard_age", shard))
			var floor_point: Vector3 = _field.call("shard_point", shard)
			_write(multimesh, index, Art.cell(Art.Kind.SHARD, Art.shard_shape(serial), Art.shard_frame(age, serial), 0),
				floor_point + Vector3.UP * FOOT_LIFT, right, up, back, SHARD_NUDGE, world_to_view)
			index += 1
			drawn_shards += 1
	for burst in _bursts:
		var frame := Art.frame_at(Art.timeline(burst.kind, burst.variant), burst.age)
		if frame < 0:
			continue
		var point := burst.point
		var draw_direction := burst.direction
		var nudge := 0.0
		var variant := burst.variant
		match burst.kind:
			Art.Kind.MUZZLE:
				nudge = MUZZLE_NUDGE
				var shooter: Node3D = instance_from_id(burst.follow_id) as Node3D if burst.follow_id != 0 else null
				if shooter != null and shooter.is_inside_tree():
					point = shooter.global_position + burst.offset
					if shooter.has_method(&"visual_muzzle"):
						var tip: Vector3 = shooter.call(&"visual_muzzle", burst.direction, Vector3.INF)
						if tip.is_finite():
							point = tip
							var view := shooter.get("weapon_look_view") as LookView
							if view != null and not view.barrel_axis.is_zero_approx():
								draw_direction = view.barrel_axis
								# Keep rear-facing flashes behind the actor, just in front of the barrel.
								nudge = 0.01
			Art.Kind.HIT:
				nudge = HIT_NUDGE
			Art.Kind.IMPACT:
				variant = Art.SIDE_RIGHT if burst.direction.dot(right) >= 0.0 else Art.SIDE_LEFT
				point += Vector3.UP * FOOT_LIFT
				nudge = impact_lift(back)
			Art.Kind.STING:
				point += Vector3.UP * FOOT_LIFT
				nudge = STING_NUDGE
			Art.Kind.DUST:
				variant = Art.SIDE_RIGHT if burst.direction.dot(right) >= 0.0 else Art.SIDE_LEFT
				point += Vector3.UP * FOOT_LIFT
				nudge = DUST_NUDGE
		var entry: Array
		var custom := burst.kind == Art.Kind.MUZZLE and not _weapon_cells.is_empty() and variant == Art.MUZZLE_PRIMARY
		var row := Shotguns.sector(burst.direction) if custom else Art.octant_of(burst.direction, right, up)
		if custom:
			entry = _weapon_cells[frame * 8 + row]
		else:
			entry = Art.cell(burst.kind, variant, frame, row)
		var flash_axes := facing
		if burst.kind == Art.Kind.MUZZLE:
			flash_axes = LookView.effect_axes(facing, draw_direction, row, custom)
		_write(multimesh, index, entry, point, flash_axes.x, flash_axes.y, back, nudge, world_to_view)
		index += 1
	multimesh.visible_instance_count = index
	drawn_instances = index
	_apply_bounds()


func _write(multimesh: MultiMesh, index: int, entry: Array, point: Vector3, right: Vector3, up: Vector3, back: Vector3,
		nudge: float, world_to_view: Transform3D) -> void:
	# entry = [Rect2i atlas rect, Vector2 pivot, Rect2 uv] (Art.cell). The quad
	# is the cell at 0.055 m per texel with its pivot texel on `point`; the
	# instance transform is stored in the view's local space.
	if entry.size() < 3:
		var hidden := world_to_view * Transform3D(Basis.from_scale(Vector3.ZERO), point)
		multimesh.set_instance_transform(index, hidden)
		_grow_box(hidden.origin, Vector3.ZERO)
		return
	var rect: Rect2i = entry[0]
	var pivot: Vector2 = entry[1]
	var uv: Rect2 = entry[2]
	var size := Shotguns.PIXEL_SIZE if uv.size.x < 0.0 else Art.PIXEL_SIZE
	var width := float(rect.size.x) * size
	var height := float(rect.size.y) * size
	var center := point + right * ((float(rect.size.x) * 0.5 - pivot.x) * size) \
		+ up * ((pivot.y - float(rect.size.y) * 0.5) * size) + back * nudge
	var local := world_to_view * Transform3D(Basis(right * width, up * height, back), center)
	multimesh.set_instance_transform(index, local)
	multimesh.set_instance_custom_data(index, Color(uv.position.x, uv.position.y, uv.size.x, uv.size.y))
	var half_x := local.basis.x * 0.5
	var half_y := local.basis.y * 0.5
	_grow_box(local.origin, half_x.abs() + half_y.abs())


func _grow_box(center: Vector3, extent: Vector3) -> void:
	var low := center - extent
	var high := center + extent
	if _box_empty:
		_box_min = low
		_box_max = high
		_box_empty = false
		return
	_box_min = _box_min.min(low)
	_box_max = _box_max.max(high)


func _apply_bounds() -> void:
	if _box_empty or not _box_min.is_finite() or not _box_max.is_finite():
		return
	var box := AABB(_box_min, _box_max - _box_min).grow(BOUNDS_MARGIN)
	if box != _view.custom_aabb:
		_view.custom_aabb = box
		bounds_updates += 1


# ------------------------------------------------------------ diagnostics --

func live_count(kind: int = -1) -> int:
	if kind < 0:
		return _bursts.size()
	var count := 0
	for burst in _bursts:
		if burst.kind == kind:
			count += 1
	return count


func projectile_count() -> int:
	return _shots.size()


func is_tracked(bullet: Node3D) -> bool:
	return bullet != null and _shots.has(bullet.get_instance_id())


func clock() -> float:
	return _clock


func bursts() -> Array[Dictionary]:
	# Plain copies of the live bursts with their current frame (tests).
	var result: Array[Dictionary] = []
	for burst in _bursts:
		result.append({"kind": burst.kind, "variant": burst.variant, "age": burst.age, "point": burst.point,
			"direction": burst.direction, "order": burst.order,
			"frame": Art.frame_at(Art.timeline(burst.kind, burst.variant), burst.age)})
	return result


func view_node() -> MultiMeshInstance3D:
	return _view


func snapshot() -> Dictionary:
	return {"live": _bursts.size(), "projectiles": _shots.size(), "shards": drawn_shards, "spawned": spawned.duplicate(),
		"overflowed": overflowed.duplicate(), "muzzles_by_variant": muzzles_by_variant.duplicate(),
		"hits_by_variant": hits_by_variant.duplicate(),
		"throttled_hits": throttled_hits, "untracked_projectiles": untracked_projectiles, "peak_transient": peak_transient,
		"peak_projectiles": peak_projectiles, "drawn": drawn_instances, "clears": clears}
