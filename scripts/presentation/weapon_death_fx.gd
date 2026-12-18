extends Node3D

# ---------------------------------------------------------------------------
# WeaponDeathFx: the run-owned, BOUNDED, pooled renderer of the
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
#
# DEATH ART (WeaponDeathProfiles DEATH ART; docs/ARCHITECTURE.md "Actor
# presentation"): admit(request, art, sheet_key) freezes the victim's art mode
# into the record. ART_BLOOD_ONLY draws no body or fragment piece; ART_AUTHORED
# draws them from a sheet registered BEFORE any death
# (register_death_art, called by the Walker when its appearance is bound):
# at most MAX_SHEETS sheets per renderer, each with ONE MultiMeshInstance3D,
# one ShaderMaterial and one quad created at registration, and a FROZEN copy
# of the sheet texture reference and regions, so a later resource edit never
# changes a running effect. Nothing is created per death; a renderer without
# authored art keeps exactly one view node. Default Walkers keep the one-
# argument admit(request) and ART_BUILT_IN.
#
# ZOMBIE VARIANT ROWS (opt-in; scripts/presentation/actors/zombie_variant.gd):
# a sheet registered from EXACTLY the shared zombie atlas
# (ZombieVariant.DEATH_ATLAS_PATH) is row-capable: its regions name ROW ZERO
# and each variant owns one ZombieVariant.ROW_HEIGHT row below. admit() reads
# the request's optional int `variant_row` (0..7) ONLY for an ART_AUTHORED
# record on such a sheet and freezes it into the record; anything else
# (missing key, invalid value, another sheet, another art mode) keeps row 0,
# i.e. the unchanged behaviour. _sheet_cell offsets the row-zero region by
# row * ROW_HEIGHT and skips the piece when the row is outside the sheet or
# the region leaves the row-zero band. One sheet, one MultiMesh, no image is
# ever created; every bound above is unchanged.
# ---------------------------------------------------------------------------

const Profiles := preload("res://scripts/presentation/weapon_death_profiles.gd")
const Art := preload("res://scripts/presentation/weapon_death_art.gd")
const ZombieVariant := preload("res://scripts/presentation/actors/zombie_variant.gd")

const BOUNDS_MARGIN := 0.5
# Registered authored death-art sheets per renderer (see DEATH ART).
const MAX_SHEETS := 4
# The built-in body canvas centre above its bottom row, in metres: authored
# body pieces put their bottom row where the built-in canvas has its own.
const BODY_CENTRE_HEIGHT := Art.BODY_CANVAS * 0.5 * Art.PIXEL_SIZE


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
	var art: int = 0
	var sheet: int = 0
	# Frozen zombie variant row (see ZOMBIE VARIANT ROWS); 0 = row zero.
	var row: int = 0


# One registered authored death-art sheet (frozen copies; see DEATH ART).
class Sheet:
	var key: int = 0
	var texture: Texture2D = null
	var size := Vector2.ONE
	var pixel: float = 0.055
	var regions: Dictionary = {}
	var view: MultiMeshInstance3D = null
	var drawn: int = 0
	# Whole variant rows of a row-capable sheet (0 = not the zombie atlas).
	var rows: int = 0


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
var admitted_by_art := {Profiles.ART_BUILT_IN: 0, Profiles.ART_BLOOD_ONLY: 0, Profiles.ART_AUTHORED: 0}
var art_downgrades: int = 0
var sheets_refused: int = 0
var sheet_drawn_pieces: int = 0
var variant_rows_admitted: int = 0
var variant_rows_refused: int = 0

var _sheets: Array[Sheet] = []
# ActorDeathArt instance id -> registered key (one registration per resource).
var _sheet_keys: Dictionary = {}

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


func admit(request: Dictionary, art: int = Profiles.ART_BUILT_IN, sheet_key: int = 0) -> bool:
	# ONE genuine selected death (see ADMISSION); true when it is drawn. `art`
	# / `sheet_key`: the victim's frozen death art (see DEATH ART).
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
	if clean.is_empty() or not Profiles.is_art(art) or art == Profiles.ART_REGULAR_POSE:
		refused_invalid += 1
		return false
	var sheet := 0
	if art == Profiles.ART_AUTHORED:
		if sheet_key >= 1 and sheet_key <= _sheets.size():
			sheet = sheet_key
		else:
			# An unknown sheet never falls back to the built-in body pieces.
			art = Profiles.ART_BLOOD_ONLY
			art_downgrades += 1
	var row := _admitted_row(request, art, sheet)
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
	slot.art = art
	slot.sheet = sheet
	slot.row = row
	_live += 1
	_reserved += need
	admitted += 1
	admitted_by_profile[profile] = int(admitted_by_profile.get(profile, 0)) + 1
	admitted_by_art[art] = int(admitted_by_art.get(art, 0)) + 1
	peak_records = maxi(peak_records, _live)
	peak_reserved = maxi(peak_reserved, _reserved)
	if row > 0:
		variant_rows_admitted += 1
	return true


func _admitted_row(request: Dictionary, art: int, sheet: int) -> int:
	# The frozen variant row (see ZOMBIE VARIANT ROWS); 0 unless the request
	# names a valid row for an authored record on a row-capable sheet.
	if not request.has("variant_row"):
		return 0
	if art != Profiles.ART_AUTHORED or sheet < 1 or sheet > _sheets.size():
		variant_rows_refused += 1
		return 0
	var row := ZombieVariant.sanitize_row(request["variant_row"])
	if row < 0 or row >= _sheets[sheet - 1].rows:
		variant_rows_refused += 1
		return 0
	return row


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


# ------------------------------------------------------------------ sheets --

func register_death_art(art: Resource) -> int:
	# Registers an ActorDeathArt ONCE (see DEATH ART); its key (1..MAX_SHEETS)
	# or 0 when it is unusable or every sheet slot is taken (the caller then
	# uses ART_BLOOD_ONLY). Spawn-time only: never called by a death.
	if art == null or not art.has_method(&"is_usable") or not bool(art.call(&"is_usable")):
		sheets_refused += 1
		return 0
	var known: Variant = _sheet_keys.get(art.get_instance_id())
	if known is int:
		return int(known)
	if _sheets.size() >= MAX_SHEETS or _view == null:
		sheets_refused += 1
		return 0
	var texture := art.get(&"atlas") as Texture2D
	var sheet := Sheet.new()
	sheet.key = _sheets.size() + 1
	sheet.texture = texture
	sheet.size = Vector2(maxf(1.0, float(texture.get_width())), maxf(1.0, float(texture.get_height())))
	sheet.pixel = float(art.get(&"pixel_size"))
	sheet.regions = art.call(&"frozen_regions") as Dictionary
	# ZOMBIE VARIANT ROWS: only the registered zombie atlas is row-capable.
	sheet.rows = ZombieVariant.row_count(sheet.size.y) if ZombieVariant.is_variant_texture(texture) else 0
	var material := ShaderMaterial.new()
	material.shader = Art.upright_material().shader
	material.set_shader_parameter(&"atlas", texture)
	var quad := QuadMesh.new()
	quad.size = Vector2.ONE
	quad.material = material
	var multimesh := MultiMesh.new()
	multimesh.transform_format = MultiMesh.TRANSFORM_3D
	multimesh.use_custom_data = true
	multimesh.mesh = quad
	multimesh.instance_count = Profiles.MAX_PIECES
	multimesh.visible_instance_count = 0
	sheet.view = MultiMeshInstance3D.new()
	sheet.view.name = "DeathArtSheet%d" % sheet.key
	sheet.view.multimesh = multimesh
	sheet.view.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	sheet.view.custom_aabb = _view.custom_aabb
	add_child(sheet.view)
	_sheets.append(sheet)
	_sheet_keys[art.get_instance_id()] = sheet.key
	return sheet.key


func sheet_count() -> int:
	return _sheets.size()


static func _region_list(kind: int) -> String:
	match kind:
		Art.Kind.BODY:
			return "body"
		Art.Kind.STUMP:
			return "stump"
		Art.Kind.TOP_HALF:
			return "top_half"
		Art.Kind.BOTTOM_HALF:
			return "bottom_half"
		Art.Kind.FRAGMENT:
			return "fragment"
	return ""


func _sheet_cell(sheet: Sheet, kind: int, variant: int, frame: int, row: int = 0) -> Array:
	# [Rect2i region, Vector2 pivot, Rect2 uv] of an authored piece, or []
	# when the sheet has no region for it (the piece is skipped). `row` > 0:
	# the record's frozen zombie variant row (see ZOMBIE VARIANT ROWS).
	var list: Variant = sheet.regions.get(_region_list(kind))
	if not (list is Array) or (list as Array).is_empty():
		return []
	var regions := list as Array
	var index := (variant & ~Art.FADE) if kind == Art.Kind.FRAGMENT else frame
	if index < 0 or index >= regions.size():
		if kind == Art.Kind.FRAGMENT:
			return []
		index = regions.size() - 1
	var region: Variant = regions[index]
	if not (region is Rect2i) or (region as Rect2i).size.x <= 0 or (region as Rect2i).size.y <= 0:
		return []
	var rect := region as Rect2i
	if row != 0:
		# Validated and bounded: a row-capable sheet, a row it really has, a
		# row-zero region, and the offset cell still inside the sheet.
		if not ZombieVariant.is_index(row) or row >= sheet.rows or rect.position.y < 0 \
				or rect.end.y > ZombieVariant.ROW_HEIGHT:
			return []
		rect = Rect2i(rect.position + Vector2i(0, ZombieVariant.row_offset(row)), rect.size)
		if float(rect.end.y) > sheet.size.y or float(rect.end.x) > sheet.size.x or rect.position.x < 0:
			return []
	var uv := Rect2(Vector2(rect.position) / sheet.size, Vector2(rect.size) / sheet.size)
	var pivot := Vector2(float(rect.size.x) * 0.5, float(rect.size.y) * 0.5)
	if Art.is_body(kind):
		pivot.y = float(rect.size.y) - BODY_CENTRE_HEIGHT / sheet.pixel
		if (variant & Art.SIDE_LEFT) != 0:
			uv = Rect2(uv.position.x + uv.size.x, uv.position.y, -uv.size.x, uv.size.y)
	return [rect, pivot, uv]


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
	for sheet in _sheets:
		sheet.drawn = 0
	if camera == null or _live == 0:
		multimesh.visible_instance_count = 0
		drawn_pieces = 0
		_finish_sheets()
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
			if record.art != Profiles.ART_BUILT_IN and not Profiles.art_draws(record.art, _piece.kind):
				continue
			var anchor := record.point + _piece.offset
			if not _piece.natural:
				anchor += Vector3.UP * _piece.depth_y + up * (_piece.screen - _piece.depth_y * up.y)
			if record.art == Profiles.ART_AUTHORED and Profiles.is_figure_kind(_piece.kind):
				# Authored figure piece: drawn from its registered sheet.
				var target: Sheet = _sheets[record.sheet - 1] if record.sheet >= 1 and record.sheet <= _sheets.size() else null
				if target == null or target.drawn >= Profiles.MAX_PIECES:
					continue
				var authored := _sheet_cell(target, _piece.kind, _piece.variant, _piece.frame, record.row)
				if authored.size() < 3:
					continue
				target.drawn = _write(target.view.multimesh, target.drawn, authored, anchor, _piece.flat, _piece.axis, right,
					up, back, world_to_view, target.pixel)
				continue
			var entry := Art.cell(_piece.kind, _piece.variant, _piece.frame)
			if entry.size() < 3:
				continue
			index = _write(multimesh, index, entry, anchor, _piece.flat, _piece.axis, right, up, back, world_to_view)
	multimesh.visible_instance_count = index
	drawn_pieces = index
	peak_drawn = maxi(peak_drawn, index)
	_finish_sheets()
	_apply_bounds()
	sync_usec += Time.get_ticks_usec() - started


func _finish_sheets() -> void:
	var total := 0
	for sheet in _sheets:
		sheet.view.multimesh.visible_instance_count = sheet.drawn
		total += sheet.drawn
	sheet_drawn_pieces = total


func _write(multimesh: MultiMesh, index: int, entry: Array, anchor: Vector3, flat: bool, axis: Vector3, right: Vector3,
		up: Vector3, back: Vector3, world_to_view: Transform3D, pixel: float = Art.PIXEL_SIZE) -> int:
	# entry = [Rect2i atlas rect, Vector2 pivot, Rect2 uv] (Art.cell). The quad
	# is the cell at `pixel` metres per texel (PIXEL_SIZE for the shared atlas)
	# with its pivot texel on `anchor`; flat pieces lie on the floor with
	# their +x along `axis`.
	var rect: Rect2i = entry[0]
	var pivot: Vector2 = entry[1]
	var uv: Rect2 = entry[2]
	var width := float(rect.size.x) * pixel
	var height := float(rect.size.y) * pixel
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
	for sheet in _sheets:
		sheet.view.custom_aabb = box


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
				"attack_id": record.attack_id, "order": record.order, "pieces": record.pieces, "art": record.art,
				"sheet": record.sheet, "row": record.row})
	result.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return int(a["order"]) < int(b["order"]))
	return result


func snapshot() -> Dictionary:
	return {"live": _live, "reserved": _reserved, "offers": offers, "admitted": admitted,
		"admitted_by_profile": admitted_by_profile.duplicate(), "refused_closed": refused_closed,
		"refused_flow": refused_flow, "refused_invalid": refused_invalid, "evicted": evicted,
		"evicted_pieces": evicted_pieces, "retired": retired, "cleared_records": cleared_records, "clears": clears,
		"closes": closes, "closed": _closed, "epoch": _epoch, "peak_records": peak_records,
		"peak_reserved": peak_reserved, "peak_drawn": peak_drawn, "drawn": drawn_pieces, "syncs": syncs,
		"sync_usec": sync_usec, "advances": advances, "advance_usec": advance_usec, "clock": _clock,
		"admitted_by_art": admitted_by_art.duplicate(), "art_downgrades": art_downgrades, "sheets": _sheets.size(),
		"sheets_refused": sheets_refused, "sheet_drawn": sheet_drawn_pieces,
		"variant_rows_admitted": variant_rows_admitted, "variant_rows_refused": variant_rows_refused}
