extends Node3D

# ---------------------------------------------------------------------------
# WeaponDeathFx: the run-owned, BOUNDED, pooled renderer of the Step 11
# weapon-dependent Walker deaths (docs/ARCHITECTURE.md "Weapon-dependent death
# presentation"). ONE instance per CombatController (its child, like the
# Gunslinger / Scattergunner / Reaper renderers, so the effect-root clean-up
# of an area swap never frees it); Restart and Title free it with the scene.
# Selection and motion: scripts/presentation/weapon_death_profiles.gd; art:
# scripts/presentation/weapon_death_art.gd. PRESENTATION ONLY: it never
# decides contact, damage, death, procs, rewards, loot, timing or audio, has
# no physics body / area / collision, casts no ray, plays no sound, queries no
# target selector and never draws from a gameplay RNG.
#
# ADMISSION (admit, synchronous, never queued or deferred)
#   Called ONLY by Enemy inside its own lethal hit transaction (take_hit ->
#   _resolve_hit), after is_dead / collisions-off / the frozen DeathContext and
#   BEFORE `defeated`, with the VALUE-only request WeaponDeathProfiles built
#   from that frozen context. So fake `defeated` notices, despawns, distance
#   cleanup, cap replacement, travel clean-up and the secured retirement can
#   never start an effect. A `defeated` listener that clears / closes this
#   renderer (travel, result, secured) runs AFTER the admission and removes it
#   at once: nothing can revive after the epoch changed. Refused (counted)
#   while closed, when the run flow does not accept same-frame deaths, during
#   AREA_TRAVEL, after secure(), and for an invalid request.
#   The request is copied into a pooled Record of plain values (profile,
#   frozen ground point, frozen flat direction, cosmetic seed, ids): no node,
#   no actor reference, no provenance object. The killed actor is freed on
#   its own schedule (unchanged); the admitted effect keeps its lifetime.
#
# BOUNDS (WeaponDeathProfiles): at most MAX_RECORDS (32) live records and
# MAX_PIECES (256) reserved pieces (each record reserves its profile's fixed
# piece count, <= 12). Only when saturated is the OLDEST record evicted
# (counted in `evicted`); decoration degrades, gameplay never does. No queue,
# no backlog, no catch-up.
#
# CLOCK: advance(delta) is the ONLY clock (CombatController.advance_effects,
# once per PLAYING physics step). Pause, level-up and every modal, travel, the
# secured finale and the result freeze it: the logical death already happened,
# only its decoration waits. A record retires once its age reaches the
# profile's lifetime (<= 1.0 active second). _process() (PROCESS_MODE_ALWAYS)
# only writes the instance buffer from the frozen ages, so a paused capture or
# a clear() is shown at once and never advances anything.
#
# CLEARING: clear() (travel entry and area swap, secured finale, result) drops
# every record at once and moves the epoch; close() (secured finale, result)
# additionally refuses every later admission of this run.
#
# DRAWING: ONE MultiMeshInstance3D over the shared atlas (one draw call), 256
# preallocated instances, the Gunslinger's nearest / alpha-scissor atlas shader
# (depth-tested, so the player and nearer bodies keep their normal depth over
# a corpse; no priority or opacity change). Upright pieces face the camera;
# body pieces keep the body's screen footprint while their depth follows the
# collapse down to the ground; pools and streaks lie flat on the frozen ground
# point. CULLING: the written quads' exact local box + BOUNDS_MARGIN becomes
# custom_aabb (the ReaperPixelFx rule).
# ---------------------------------------------------------------------------

const Profiles := preload("res://scripts/presentation/weapon_death_profiles.gd")
const Art := preload("res://scripts/presentation/weapon_death_art.gd")

const BOUNDS_MARGIN := 0.5


# One admitted death: plain values only (see ADMISSION).
class Record:
	var active := false
	var profile: int = 0
	var age: float = 0.0
	var point := Vector3.ZERO
	var direction := Vector3.RIGHT
	var seed_value: int = 0
	var victim_id: int = 0
	var attack_id: int = 0
	var order: int = 0
	var pieces: int = 0


var flow: RunFlow = null
var _records: Array[Record] = []
var _view: MultiMeshInstance3D = null
# The ONE reusable piece out-parameter (no allocation per piece or frame).
var _piece := Profiles.Piece.new()
var _clock: float = 0.0
var _order: int = 0
var _epoch: int = 0
var _closed := false
var _live: int = 0
var _reserved: int = 0

# Diagnostics (tests / probes; gameplay never reads them).
var offers: int = 0
var admitted: int = 0
var admitted_by_profile := {Profiles.PISTOL: 0, Profiles.SHOTGUN: 0, Profiles.SCYTHE: 0}
var refused_closed: int = 0
var refused_flow: int = 0
var refused_invalid: int = 0
var evicted: int = 0
var evicted_pieces: int = 0
var retired: int = 0
var cleared_records: int = 0
var clears: int = 0
var closes: int = 0
var peak_records: int = 0
var peak_reserved: int = 0
var peak_drawn: int = 0
var drawn_pieces: int = 0
var syncs: int = 0
var sync_usec: int = 0
var advances: int = 0
var advance_usec: int = 0
var bounds_updates: int = 0

var _box_min := Vector3.ZERO
var _box_max := Vector3.ZERO
var _box_empty := true


func setup(run_flow: RunFlow) -> void:
	# Call once after add_child (CombatController.setup). Atlas, material, quad,
	# every record and every instance slot are made here (prewarmed).
	flow = run_flow
	process_mode = Node.PROCESS_MODE_ALWAYS
	Art.prewarm()
	_records.clear()
	for index in range(Profiles.MAX_RECORDS):
		_records.append(Record.new())
	var multimesh := MultiMesh.new()
	multimesh.transform_format = MultiMesh.TRANSFORM_3D
	multimesh.use_custom_data = true
	multimesh.mesh = Art.quad()
	multimesh.instance_count = Profiles.MAX_PIECES
	multimesh.visible_instance_count = 0
	_view = MultiMeshInstance3D.new()
	_view.name = "WeaponDeathView"
	_view.multimesh = multimesh
	_view.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_view.custom_aabb = AABB(-Vector3.ONE * BOUNDS_MARGIN, Vector3.ONE * BOUNDS_MARGIN * 2.0)
	add_child(_view)


# --------------------------------------------------------------- admission --

func accepts() -> bool:
	# The live-run gate (see ADMISSION). Pure read of the run flow.
	if _closed or flow == null or flow.secured or flow.state == RunFlow.State.AREA_TRAVEL:
		return false
	return flow.accepts_same_frame_events()


func admit(request: Dictionary) -> bool:
	# ONE genuine selected death (see ADMISSION); true when it is drawn.
	offers += 1
	if _closed:
		refused_closed += 1
		return false
	if not accepts():
		refused_flow += 1
		return false
	if _records.is_empty():
		refused_invalid += 1
		return false
	var clean := Profiles.sanitize_request(request)
	if clean.is_empty():
		refused_invalid += 1
		return false
	var profile := int(clean["profile"])
	var need := Profiles.piece_count(profile)
	# Saturated: evict the OLDEST decoration until the new one fits.
	while _live >= Profiles.MAX_RECORDS or _reserved + need > Profiles.MAX_PIECES:
		var oldest := _oldest()
		if oldest == null:
			break
		evicted += 1
		evicted_pieces += oldest.pieces
		_release(oldest)
	var slot: Record = null
	for record in _records:
		if not record.active:
			slot = record
			break
	if slot == null:
		refused_invalid += 1
		return false
	_order += 1
	slot.active = true
	slot.profile = profile
	slot.age = 0.0
	slot.point = clean["point"]
	slot.direction = clean["direction"]
	slot.seed_value = int(clean["seed"])
	slot.victim_id = int(clean["victim_id"])
	slot.attack_id = int(clean["attack_id"])
	slot.order = _order
	slot.pieces = need
	_live += 1
	_reserved += need
	admitted += 1
	admitted_by_profile[profile] = int(admitted_by_profile.get(profile, 0)) + 1
	peak_records = maxi(peak_records, _live)
	peak_reserved = maxi(peak_reserved, _reserved)
	return true


func _oldest() -> Record:
	var best: Record = null
	for record in _records:
		if record.active and (best == null or record.order < best.order):
			best = record
	return best


func _release(record: Record) -> void:
	if not record.active:
		return
	record.active = false
	_live -= 1
	_reserved -= record.pieces
	record.pieces = 0


# ------------------------------------------------------------------- clock --

func advance(delta: float) -> void:
	# One PLAYING physics step (see CLOCK).
	var started := Time.get_ticks_usec()
	var step_seconds := delta if is_finite(delta) and delta > 0.0 else 0.0
	_clock += step_seconds
	advances += 1
	for record in _records:
		if not record.active:
			continue
		record.age += step_seconds
		if record.age >= Profiles.lifetime(record.profile):
			retired += 1
			_release(record)
	advance_usec += Time.get_ticks_usec() - started


func clear() -> void:
	# Travel, area swap, secured finale, result (see CLEARING). Idempotent.
	for record in _records:
		if record.active:
			cleared_records += 1
			_release(record)
	_epoch += 1
	clears += 1
	_sync()


func close() -> void:
	# Secured finale / result: no admission for the rest of this run.
	_closed = true
	closes += 1
	clear()


# -------------------------------------------------------------------- draw --

func _process(_delta: float) -> void:
	_sync()


func refresh() -> void:
	# Tests / fixtures: copy the current state into the instance buffer now.
	_sync()


func _sync() -> void:
	if _view == null:
		return
	var started := Time.get_ticks_usec()
	syncs += 1
	var multimesh := _view.multimesh
	var camera: Camera3D = get_viewport().get_camera_3d() if is_inside_tree() else null
	if camera == null or _live == 0:
		multimesh.visible_instance_count = 0
		drawn_pieces = 0
		sync_usec += Time.get_ticks_usec() - started
		return
	var facing := camera.global_basis.orthonormalized()
	var right := facing.x
	var up := facing.y
	var back := facing.z
	var world_to_view := _view.global_transform.affine_inverse()
	var index := 0
	_box_empty = true
	for record in _records:
		if not record.active:
			continue
		for piece_index in range(record.pieces):
			if index >= Profiles.MAX_PIECES:
				break
			if not Profiles.piece(record.profile, piece_index, record.age, record.seed_value, record.direction, right, up,
					_piece):
				continue
			var entry := Art.cell(_piece.kind, _piece.variant, _piece.frame)
			if entry.size() < 3:
				continue
			var anchor := record.point + _piece.offset
			if not _piece.natural:
				anchor += Vector3.UP * _piece.depth_y + up * (_piece.screen - _piece.depth_y * up.y)
			index = _write(multimesh, index, entry, anchor, _piece.flat, _piece.axis, right, up, back, world_to_view)
	multimesh.visible_instance_count = index
	drawn_pieces = index
	peak_drawn = maxi(peak_drawn, index)
	_apply_bounds()
	sync_usec += Time.get_ticks_usec() - started


func _write(multimesh: MultiMesh, index: int, entry: Array, anchor: Vector3, flat: bool, axis: Vector3, right: Vector3,
		up: Vector3, back: Vector3, world_to_view: Transform3D) -> int:
	# entry = [Rect2i atlas rect, Vector2 pivot, Rect2 uv] (Art.cell). The quad
	# is the cell at PIXEL_SIZE metres per texel with its pivot texel on
	# `anchor`; flat pieces lie on the floor with their +x along `axis`.
	var rect: Rect2i = entry[0]
	var pivot: Vector2 = entry[1]
	var uv: Rect2 = entry[2]
	var width := float(rect.size.x) * Art.PIXEL_SIZE
	var height := float(rect.size.y) * Art.PIXEL_SIZE
	var along := right
	var across := up
	var normal := back
	if flat:
		along = axis
		across = Vector3.UP.cross(axis)
		normal = Vector3.UP
	var center := anchor + along * ((float(rect.size.x) * 0.5 - pivot.x) * Art.PIXEL_SIZE) \
		+ across * ((pivot.y - float(rect.size.y) * 0.5) * Art.PIXEL_SIZE)
	var local := world_to_view * Transform3D(Basis(along * width, across * height, normal), center)
	multimesh.set_instance_transform(index, local)
	multimesh.set_instance_custom_data(index, Color(uv.position.x, uv.position.y, uv.size.x, uv.size.y))
	_grow_box(local.origin, (local.basis.x * 0.5).abs() + (local.basis.y * 0.5).abs())
	return index + 1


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

func live_count() -> int:
	return _live


func reserved_pieces() -> int:
	return _reserved


func clock() -> float:
	return _clock


func epoch() -> int:
	return _epoch


func is_closed() -> bool:
	return _closed


func view_node() -> MultiMeshInstance3D:
	return _view


func records() -> Array[Dictionary]:
	# Plain value copies of the live records, oldest first (tests).
	var result: Array[Dictionary] = []
	for record in _records:
		if record.active:
			result.append({"profile": record.profile, "age": record.age, "point": record.point,
				"direction": record.direction, "seed": record.seed_value, "victim_id": record.victim_id,
				"attack_id": record.attack_id, "order": record.order, "pieces": record.pieces})
	result.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return int(a["order"]) < int(b["order"]))
	return result


func snapshot() -> Dictionary:
	return {"live": _live, "reserved": _reserved, "offers": offers, "admitted": admitted,
		"admitted_by_profile": admitted_by_profile.duplicate(), "refused_closed": refused_closed,
		"refused_flow": refused_flow, "refused_invalid": refused_invalid, "evicted": evicted,
		"evicted_pieces": evicted_pieces, "retired": retired, "cleared_records": cleared_records, "clears": clears,
		"closes": closes, "closed": _closed, "epoch": _epoch, "peak_records": peak_records,
		"peak_reserved": peak_reserved, "peak_drawn": peak_drawn, "drawn": drawn_pieces, "syncs": syncs,
		"sync_usec": sync_usec, "advances": advances, "advance_usec": advance_usec, "clock": _clock}
