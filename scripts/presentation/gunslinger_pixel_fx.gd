extends Node3D

# ---------------------------------------------------------------------------
# GunslingerPixelFx: the run-owned, bounded presentation of the Gunslinger's
# attacks (Gunslinger pixel effects). ONE instance per CombatController (its child, so it is
# never freed by the effect-root clean-up of an area swap); Restart and Title
# free it with the scene. Art: scripts/presentation/gunslinger_pixel_art.gd.
# Presentation only: it never decides contact, damage, timing, caps or audio,
# and it plays no sound.
#
# WHAT IS DRAWN (all through ONE MultiMeshInstance3D = one draw call)
#   projectiles  every live OWNED bullet (CombatController.spawn_bullet calls
#                track_projectile); the bullet's own sphere and particle
#                trail are hidden by bullet.gd. Variant per frame: hot (from
#                the frozen payload), crit (rolled at the trigger), ricochet
#                (bullet.redirected, the REAL first redirect); direction from
#                the bullet's live direction. At most MAX_PROJECTILES records,
#                the existing 256-bullet cap.
#   bursts       short flipbooks with hard per-kind budgets (sum <= MAX_TRANSIENT):
#                  MUZZLE  4   one per ACCEPTED owned trigger (never per pellet),
#                              follows the shooter for its 3 frames
#                  HIT    24   every REAL direct contact of an owned bullet
#                              (pierce-through = reduced variant)
#                  SPARK   8   every REAL ricochet redirect
#                  BLAST   4   every RESOLVED Powder Mark explosion
#                A full kind evicts its OLDEST burst (counted in overflowed):
#                only decoration is ever dropped, never a hit, kill or event.
# The Steady Hand foot ring is one flat plane (shared materials): APPEAR on
# the real false -> true readiness change, READY while stored, RELEASE when
# the stored bonus is really consumed (Player.steady_shots grew), hidden at
# once when movement discards it.
#
# CLOCK
# advance(delta) is the ONLY clock: CombatController.advance_effects calls it
# once per PLAYING physics step. Pause, level-up and every other modal, the
# result, travel and the secured finale therefore freeze every frame; a long
# step shows the correct later frame or ends the burst (no catch-up, no
# deferred event). There is no tween, timer or shader TIME. _process() only
# copies live positions and the camera basis into the instance buffer (it
# runs while paused so a paused capture or a clear() is shown immediately).
#
# CLEARING
# clear() (area travel, secured finale, run result) drops every burst and the
# ring at once. Projectile records belong to live bullets and are pruned as
# the bullets disappear.
#
# CULLING BOUNDS
# The surface is unbounded, so no fixed range around the world origin may be
# assumed. Every _sync() writes the quads in the MultiMeshInstance3D's LOCAL
# space (the inverse of its global transform, identity under the combat
# controller today) and accumulates the exact local box of every written
# quad's four corners (the shared unit quad spans +-0.5 on its X/Y axes; the
# shader never moves a vertex). That box, grown by BOUNDS_MARGIN, becomes the
# instance's custom_aabb, so culling follows the live projectiles and bursts
# wherever the run is, and is never a huge always-visible box. Only a value is
# sent to the RenderingServer (when it changed); no resource or node is made.
# With nothing drawn the previous box stays (visible_instance_count = 0).
# ---------------------------------------------------------------------------

const Pistols := preload("res://scripts/presentation/actors/sidearm_art.gd")
const LookView := preload("res://scripts/presentation/actors/weapon_look_view.gd")
var _sidearm := -1
var _weapon_cells: Array[Array] = []

# Precompute UVs once per run. Gameplay-specific hot, crit, ricochet and
# steady/split cues retain priority over the equipped standard shot.
func _prepare_sidearm(player: Node3D) -> void:
	if player == null or not "weapon_look_view" in player:
		return
	var view := player.get("weapon_look_view") as LookView
	if view == null or view.is_shotgun or view.sidearm_sprite == null:
		return
	_sidearm = view.sidearm_index
	var dimensions := Pistols.ATLAS.get_size()
	for step in range(3, 9):
		for facing in 8:
			var rect := Pistols.cell(_sidearm, facing, step)
			var uv := Rect2(rect.position / dimensions, rect.size / dimensions)
			uv.size.x = -uv.size.x
			_weapon_cells.append([Rect2i(rect), Vector2(16, 16), uv])


const Art := preload("res://scripts/presentation/gunslinger_pixel_art.gd")

const MAX_PROJECTILES := 256
const MAX_TRANSIENT := 48
const MUZZLE_BUDGET := 4
const HIT_BUDGET := 24
const SPARK_BUDGET := 8
const BLAST_BUDGET := 4
const BURST_KINDS: Array[int] = [Art.Kind.MUZZLE, Art.Kind.HIT, Art.Kind.SPARK, Art.Kind.BLAST]
# The visible barrel tip along the real firing ray (the player sprite hides
# the shot origin, which is its body centre).
const MUZZLE_FORWARD := 0.45
# Small shifts toward the camera so depth-tested accents are not swallowed by
# the struck body; they never move a gameplay position.
const MUZZLE_NUDGE := 0.12
const HIT_NUDGE := 0.35
const SPARK_NUDGE := 0.3
const HOT_FPS := 12.0
const RING_STEP := 1.0 / 12.0
const RING_LIFT := 0.04
# Slack around the exact quad box (see CULLING BOUNDS); also keeps a single
# quad's box from ever being degenerate (an empty AABB means "automatic").
const BOUNDS_MARGIN := 0.25

enum Ring { NONE, APPEAR, READY, RELEASE }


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


class Shot:
	var id: int = 0
	var hot := false
	var crit := false
	var phase: int = 0
	var launched := 0.0
	var launch: LookView.Launch


var _player_id: int = 0
var _bursts: Array[Burst] = []
var _shots: Array[Shot] = []
var _clock: float = 0.0
var _order: int = 0
var _view: MultiMeshInstance3D
var _ring: MeshInstance3D
var _was_ready := false
var _seen_shots: int = -1
var ring_phase: int = Ring.NONE
var ring_age: float = 0.0
var ring_frame: int = -1

# Diagnostics (tests / the load fixture; gameplay never reads them).
var spawned := {}
var overflowed := {}
var oversize_skipped: int = 0
var untracked_projectiles: int = 0
var peak_transient: int = 0
var peak_projectiles: int = 0
var drawn_instances: int = 0
var ring_appears: int = 0
var ring_releases: int = 0
var clears: int = 0
var bounds_updates: int = 0

# Per-sync accumulation of the drawn quads' local box (see CULLING BOUNDS).
var _box_min := Vector3.ZERO
var _box_max := Vector3.ZERO
var _box_empty := true


func setup(player: Node3D) -> void:
	# Read the hand and animated barrel after the actor pose has settled.
	process_priority = 10
	# Call once after add_child (CombatController.setup). The atlas, shader
	# and ring materials are built here, at run start (prewarmed, shared).
	_prepare_sidearm(player)
	_player_id = player.get_instance_id() if player != null else 0
	process_mode = Node.PROCESS_MODE_ALWAYS
	for kind in BURST_KINDS:
		spawned[kind] = 0
		overflowed[kind] = 0
	var multimesh := MultiMesh.new()
	multimesh.transform_format = MultiMesh.TRANSFORM_3D
	multimesh.use_custom_data = true
	multimesh.mesh = Art.upright_quad()
	multimesh.instance_count = MAX_PROJECTILES + MAX_TRANSIENT
	multimesh.visible_instance_count = 0
	_view = MultiMeshInstance3D.new()
	_view.name = "GunslingerAtlasView"
	_view.multimesh = multimesh
	_view.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	# A small placeholder until the first drawn quad (nothing is drawn yet);
	# _sync() replaces it with the box of the live quads (CULLING BOUNDS).
	_view.custom_aabb = AABB(-Vector3.ONE * BOUNDS_MARGIN, Vector3.ONE * BOUNDS_MARGIN * 2.0)
	add_child(_view)
	_ring = MeshInstance3D.new()
	_ring.name = "SteadyRing"
	_ring.mesh = Art.ring_mesh()
	_ring.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_ring.visible = false
	_ring.material_override = Art.ring_material(Art.RING_READY)
	add_child(_ring)


static func budget_for(kind: int) -> int:
	match kind:
		Art.Kind.MUZZLE:
			return MUZZLE_BUDGET
		Art.Kind.HIT:
			return HIT_BUDGET
		Art.Kind.SPARK:
			return SPARK_BUDGET
		Art.Kind.BLAST:
			return BLAST_BUDGET
	return 0


# ------------------------------------------------------------------ input --

func track_projectile(bullet: Node3D) -> bool:
	# An owned bullet that entered the tree (CombatController.spawn_bullet).
	if bullet == null:
		return false
	if _shots.size() >= MAX_PROJECTILES:
		_prune_shots()
	if _shots.size() >= MAX_PROJECTILES:
		untracked_projectiles += 1
		return false
	var record := Shot.new()
	record.id = bullet.get_instance_id()
	record.hot = bool(bullet.get("hot"))
	record.crit = bool(bullet.get("critical"))
	record.phase = _shots.size() % 2
	record.launched = _clock
	_shots.append(record)
	peak_projectiles = maxi(peak_projectiles, _shots.size())
	return true


func spawn_muzzle(origin: Vector3, direction: Vector3, payload: AttackPayload) -> void:
	var burst := Burst.new()
	burst.kind = Art.Kind.MUZZLE
	burst.variant = Art.muzzle_variant(payload)
	burst.direction = _flat(direction)
	burst.point = origin # The real volley already starts at the safe muzzle.
	var shooter := instance_from_id(_player_id) as Node3D
	if shooter != null and shooter.is_inside_tree():
		burst.follow_id = _player_id
		burst.offset = burst.point - shooter.global_position
		if _sidearm >= 0 and shooter.has_method(&"visual_muzzle"):
			# One offset for all pellets of this trigger. The real swept ray
			# still starts at the obstruction-safe origin, even at point blank.
			var tip: Vector3 = shooter.call(&"visual_muzzle", burst.direction, origin)
			burst.offset = tip - shooter.global_position
			var view := shooter.get("weapon_look_view") as LookView
			var target := view.sight_target if view != null else Vector3.INF
			var launch := LookView.Launch.new(origin, tip, burst.direction, target)
			for i in range(_shots.size() - 1, -1, -1):
				if _shots[i].launched != _clock:
					break
				_shots[i].launch = launch
	_push(burst)


func spawn_hit(point: Vector3, direction: Vector3, critical: bool, pierces: bool) -> void:
	var burst := Burst.new()
	burst.kind = Art.Kind.HIT
	burst.variant = Art.hit_variant(critical, pierces)
	burst.point = point
	burst.direction = _flat(direction)
	_push(burst)


func spawn_spark(point: Vector3, direction: Vector3) -> void:
	var burst := Burst.new()
	burst.kind = Art.Kind.SPARK
	burst.point = point
	burst.direction = _flat(direction)
	_push(burst)


func spawn_blast(center: Vector3, radius: float) -> void:
	# The upright flipbook must fit INSIDE the real damaging radius; the
	# model's own exact rim still shows a smaller (data-floor) radius.
	if not is_finite(radius) or radius + 0.0001 < Art.BLAST_HALF_WIDTH:
		oversize_skipped += 1
		return
	var burst := Burst.new()
	burst.kind = Art.Kind.BLAST
	burst.point = center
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


static func _flat(direction: Vector3) -> Vector3:
	var flat := Vector3(direction.x, 0.0, direction.z)
	return flat.normalized() if flat.length_squared() > 0.000001 else Vector3.RIGHT


# ------------------------------------------------------------------ clock --

func advance(delta: float) -> void:
	# One PLAYING physics step (see CLOCK).
	var step := delta if is_finite(delta) and delta > 0.0 else 0.0
	_clock += step
	for index in range(_bursts.size() - 1, -1, -1):
		var burst := _bursts[index]
		burst.age += step
		if Art.frame_at(Art.timeline(burst.kind, burst.variant), burst.age) < 0:
			_bursts.remove_at(index)
	_advance_ring(step)


func _advance_ring(step: float) -> void:
	var player := instance_from_id(_player_id) as Node3D
	if player == null:
		ring_phase = Ring.NONE
		return
	var stored := player.has_method("is_steady_hand_ready") and bool(player.call("is_steady_hand_ready"))
	var shots := int(player.get("steady_shots")) if "steady_shots" in player else 0
	if _seen_shots < 0:
		_seen_shots = shots
	if shots > _seen_shots:
		# The stored bonus was really consumed by a trigger.
		_seen_shots = shots
		ring_phase = Ring.RELEASE
		ring_age = 0.0
		ring_releases += 1
	elif stored and not _was_ready:
		ring_phase = Ring.APPEAR
		ring_age = 0.0
		ring_appears += 1
	elif not stored and (ring_phase == Ring.APPEAR or ring_phase == Ring.READY):
		# Discarded by movement / Sand Step / travel: gone at once, no release.
		ring_phase = Ring.NONE
		ring_age = 0.0
	else:
		ring_age += step
		if ring_phase == Ring.APPEAR and ring_age >= RING_STEP * 2.0:
			ring_phase = Ring.READY
		elif ring_phase == Ring.RELEASE and ring_age >= RING_STEP * 2.0:
			ring_phase = Ring.NONE
	_was_ready = stored
	var first := ring_age < RING_STEP
	match ring_phase:
		Ring.APPEAR:
			ring_frame = Art.RING_APPEAR_0 if first else Art.RING_APPEAR_1
		Ring.READY:
			ring_frame = Art.RING_READY
		Ring.RELEASE:
			ring_frame = Art.RING_RELEASE_0 if first else Art.RING_RELEASE_1
		_:
			ring_frame = -1
	if _ring != null and ring_frame >= 0:
		_ring.material_override = Art.ring_material(ring_frame)


func clear() -> void:
	# Travel, secured finale, run result (see CLEARING).
	_bursts.clear()
	ring_phase = Ring.NONE
	ring_age = 0.0
	ring_frame = -1
	_was_ready = false
	_seen_shots = -1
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
		var node := instance_from_id(_shots[index].id) as Node3D
		if node == null or not node.is_inside_tree() or node.is_queued_for_deletion():
			_shots.remove_at(index)


func _sync() -> void:
	if _view == null:
		return
	var multimesh := _view.multimesh
	var camera: Camera3D = get_viewport().get_camera_3d() if is_inside_tree() else null
	if camera == null:
		multimesh.visible_instance_count = 0
		drawn_instances = 0
		_ring.visible = false
		return
	var facing := camera.global_basis.orthonormalized()
	var right := facing.x
	var up := facing.y
	var back := facing.z
	var index := 0
	var hot_step := floori(_clock * HOT_FPS)
	# Instance transforms are local to the view (CULLING BOUNDS).
	var world_to_view := _view.global_transform.affine_inverse()
	_box_empty = true
	_prune_shots()
	for record in _shots:
		if index >= MAX_PROJECTILES:
			break
		var node := instance_from_id(record.id) as Node3D
		var heading: Vector3 = node.get("direction")
		var variant := (Art.SHOT_CRIT if record.crit else 0) | (Art.SHOT_RICOCHET if bool(node.get("redirected")) else 0)
		var kind: int = Art.Kind.HOT_PROJECTILE if record.hot else Art.Kind.PROJECTILE
		var frame := posmod(hot_step + record.phase, 2) if record.hot else 0
		var at := node.global_position
		var cell: Array
		var weapon_row := _sidearm >= 0 and not record.hot and variant == 0
		var age := _clock - record.launched
		var launch := record.launch
		if launch != null:
			var weight := launch.remaining(at, age)
			if weight <= 0.0 or (variant & Art.SHOT_RICOCHET) != 0:
				record.launch = null
			else:
				at += launch.offset * weight
				if launch.progress != Vector3.ZERO:
					heading -= launch.offset * launch.progress.dot(heading)
		var row := Pistols.sector(heading) if weapon_row else Art.octant_of(heading, right, up)
		if weapon_row:
			var tick := posmod(hot_step + record.phase, 3)
			cell = _weapon_cells[(3 + tick) * 8 + row]
		else:
			cell = Art.cell(kind, variant, frame, row)
		var shot_axes := LookView.effect_axes(facing, heading, row, weapon_row)
		_write(multimesh, index, cell, at, shot_axes.x, shot_axes.y, back, 0.0, world_to_view)
		index += 1
	var toward_camera := Vector3(back.x, 0.0, back.z).normalized() * Art.BLAST_TOWARD_CAMERA
	for burst in _bursts:
		var frame := Art.frame_at(Art.timeline(burst.kind, burst.variant), burst.age)
		if frame < 0:
			continue
		var point := burst.point
		var draw_direction := burst.direction
		var nudge := 0.0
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
			Art.Kind.SPARK:
				nudge = SPARK_NUDGE
			Art.Kind.BLAST:
				point += toward_camera
		var entry: Array
		var custom := burst.kind == Art.Kind.MUZZLE and _sidearm >= 0 and burst.variant == Art.MUZZLE_BASE
		var row := Pistols.sector(burst.direction) if custom else Art.octant_of(burst.direction, right, up)
		if custom:
			entry = _weapon_cells[frame * 8 + row]
		else:
			entry = Art.cell(burst.kind, burst.variant, frame, row)
		var flash_axes := facing
		if burst.kind == Art.Kind.MUZZLE:
			flash_axes = LookView.effect_axes(facing, draw_direction, row, custom)
		_write(multimesh, index, entry, point, flash_axes.x, flash_axes.y, back, nudge, world_to_view)
		index += 1
	multimesh.visible_instance_count = index
	drawn_instances = index
	_apply_bounds()
	_sync_ring()


func _write(multimesh: MultiMesh, index: int, entry: Array, point: Vector3, right: Vector3, up: Vector3, back: Vector3,
		nudge: float, world_to_view: Transform3D) -> void:
	# entry = [Rect2i atlas rect, Vector2 pivot, Rect2 uv] (Art.cell). The
	# quad is the cell at 0.055 m per texel, its pivot texel on `point`; the
	# instance transform is stored in the view's local space.
	if entry.size() < 3:
		var hidden := world_to_view * Transform3D(Basis.from_scale(Vector3.ZERO), point)
		multimesh.set_instance_transform(index, hidden)
		_grow_box(hidden.origin, Vector3.ZERO)
		return
	var rect: Rect2i = entry[0]
	var pivot: Vector2 = entry[1]
	var uv: Rect2 = entry[2]
	var size := Pistols.PIXEL_SIZE if uv.size.x < 0.0 else Art.PIXEL_SIZE
	var width := float(rect.size.x) * size
	var height := float(rect.size.y) * size
	var center := point + right * ((float(rect.size.x) * 0.5 - pivot.x) * size) \
		+ up * ((pivot.y - float(rect.size.y) * 0.5) * size) + back * nudge
	var local := world_to_view * Transform3D(Basis(right * width, up * height, back), center)
	multimesh.set_instance_transform(index, local)
	multimesh.set_instance_custom_data(index, Color(uv.position.x, uv.position.y, uv.size.x, uv.size.y))
	# The unit quad's corners are origin +-0.5 basis.x +-0.5 basis.y (local).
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
	# The drawn quads' exact local box + margin (CULLING BOUNDS). Nothing drawn:
	# keep the previous box (nothing is rendered anyway).
	if _box_empty or not _box_min.is_finite() or not _box_max.is_finite():
		return
	var box := AABB(_box_min, _box_max - _box_min).grow(BOUNDS_MARGIN)
	if box != _view.custom_aabb:
		_view.custom_aabb = box
		bounds_updates += 1


func _sync_ring() -> void:
	var player := instance_from_id(_player_id) as Node3D
	var shown := ring_frame >= 0 and player != null and player.is_inside_tree()
	_ring.visible = shown
	if shown:
		_ring.global_position = player.global_position + Vector3(0.0, RING_LIFT, 0.0)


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


func projectile_look(bullet: Node3D) -> Dictionary:
	# The look this renderer gives a tracked bullet right now (tests).
	for record in _shots:
		if record.id == bullet.get_instance_id():
			var variant := (Art.SHOT_CRIT if record.crit else 0) | (Art.SHOT_RICOCHET if bool(bullet.get("redirected")) else 0)
			return {"kind": Art.Kind.HOT_PROJECTILE if record.hot else Art.Kind.PROJECTILE, "variant": variant}
	return {}


func ring_node() -> MeshInstance3D:
	return _ring


func view_node() -> MultiMeshInstance3D:
	return _view


func snapshot() -> Dictionary:
	return {"live": _bursts.size(), "projectiles": _shots.size(), "spawned": spawned.duplicate(),
		"overflowed": overflowed.duplicate(), "oversize_skipped": oversize_skipped,
		"untracked_projectiles": untracked_projectiles, "peak_transient": peak_transient,
		"peak_projectiles": peak_projectiles, "drawn": drawn_instances, "ring_phase": ring_phase,
		"ring_appears": ring_appears, "ring_releases": ring_releases, "clears": clears}
