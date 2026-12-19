extends Node3D

# ---------------------------------------------------------------------------
# ReaperPixelFx: the run-owned, bounded presentation of the Desert Reaper's
# normal attacks and skills (Reaper pixel effects). ONE instance per CombatController (its
# child, like GunslingerPixelFx / ScattergunnerPixelFx, so the effect-root
# clean-up of an area swap never frees it); Restart and Title free it with the
# scene. Art: scripts/presentation/reaper_pixel_art.gd. Presentation only: it
# never decides contact, damage, bleed, timing, caps or audio, plays no sound
# and never draws from any gameplay RNG.
#
# INPUTS (all fed AFTER the real event, never speculative)
#   spawn_swing     CombatController.perform_melee of an OWNED (ReaperArt.owns)
#                   non-Titan swing, in the same call that resolves its damage:
#                   the real centre (the Player position MeleeArc measures
#                   from), aim, reach and arc (360 = Whirlwind) and whether a
#                   Harvest charge was CONSUMED (payload.harvest_bonus > 0)
#   spawn_bleed     one ACCEPTED primary application (Enemy.apply_bleed true)
#   spawn_transfer  one ACCEPTED inherited transfer (BleedSpread observer: the
#                   recipient's receive_inherited_bleed returned true), from
#                   the queued source position to the recipient
#   note_dash_step  every Player.dash_step of an ordinary Sand Step (never the
#                   Ultimate dash: Last Harvest emits ultimate_dash_step) with
#                   the body's ACTUAL from / to (walls applied)
#   polled (advance, PLAYING only)  Player.soul_procs growth (a REAL Soul
#                   Harvest activation), is_harvest_swing_ready() (a TRUE stored
#                   charge) and is_dashing() (the end of the open dash)
#
# WHAT IS DRAWN
#   sectors   SECTOR_SLOTS prewarmed MeshInstance3D slots (shared unit plane,
#             one ShaderMaterial each, made once in setup): a swing takes one
#             slot, a consumed Harvest swing a second one for its inset
#             afterimage. A new swing on a full pool evicts the OLDEST slot
#             (counted in sector_overflowed). Each slot node sits at the swing
#             centre with the plane scaled to 2 x extent, so its AABB is the
#             real drawn square at any world position.
#   upright   ONE MultiMeshInstance3D (one draw call) over the Reaper atlas:
#               DROPS     12  accepted primary bleeds, <= BLEEDS_PER_FRAME new
#                             per physics frame (rest counted in throttled_bleeds)
#               TRANSFER   6  accepted transfers (2 sprites each), <=
#                             TRANSFERS_PER_FRAME new per frame
#               DUST       4  Sand Step start / end puffs
#               MOTE       6  path marks, <= MOTES_PER_DASH per dash, spaced
#                             MOTE_SPACING along the ACTUAL travelled segments
#               SOUL       2  real Soul Harvest activations (follows the Player)
#               CHARGE     1  while a Harvest charge is truly stored
#             A full kind evicts its OLDEST record (counted in overflowed):
#             only decoration is ever dropped, never a hit, bleed, transfer,
#             trail or dash.
#
# CLOCK
# advance(delta) is the ONLY clock (CombatController.advance_effects, once per
# PLAYING physics step): pause, level-up and every modal, the result, travel
# and the secured finale freeze every frame. A long step shows the correct
# later frame or ends the effect (no catch-up). Sector frames are written to
# their slot material only when they change. No tween, timer or shader TIME.
# _process() only copies live positions and the camera basis into the
# instance buffer (it runs while paused so a paused capture or a clear() is
# shown at once).
#
# CLEARING
# clear() (area travel, secured finale, run result) hides every slot, drops
# every record, closes the open dash and forgets the Soul baseline; the charge
# glyph stays hidden until the next PLAYING step re-reads the real charge.
#
# CULLING BOUNDS (the MultiMesh surface is unbounded)
# Same rule as the Gunslinger / Scattergunner renderers: every sync writes the
# quads in the view's LOCAL space and accumulates the exact local box of every
# written quad's four corners; that box + BOUNDS_MARGIN becomes custom_aabb.
# ---------------------------------------------------------------------------

const Art := preload("res://scripts/presentation/reaper_pixel_art.gd")

const SECTOR_SLOTS := 4
const DROP_BUDGET := 12
const TRANSFER_BUDGET := 6
const DUST_BUDGET := 4
const MOTE_BUDGET := 6
const SOUL_BUDGET := 2
const TRANSFER_SPRITES := 2
const MAX_UPRIGHT := DROP_BUDGET + TRANSFER_BUDGET * TRANSFER_SPRITES + DUST_BUDGET + MOTE_BUDGET + SOUL_BUDGET + 1
const MAX_RECORDS := DROP_BUDGET + TRANSFER_BUDGET + DUST_BUDGET + MOTE_BUDGET + SOUL_BUDGET
const BLEEDS_PER_FRAME := 4
# BleedSpread.MAX_TRANSFERS_PER_STEP (the model's own cap; mirrored here).
const TRANSFERS_PER_FRAME := 6
const MOTES_PER_DASH := 3
const MOTE_SPACING := 1.4
const EFFECTS: Array[int] = [Art.Effect.DROPS, Art.Effect.TRANSFER, Art.Effect.DUST, Art.Effect.MOTE, Art.Effect.SOUL]
# Body height of the bleed accents and the transfer beads (enemy chest).
const BODY_HEIGHT := 0.9
const TRANSFER_ARC := 0.25
# Shifts toward the camera so depth-tested accents are not swallowed by the
# struck body; they never move a gameplay position.
const DROP_NUDGE := 0.35
const BEAD_NUDGE := 0.2
const DUST_NUDGE := 0.1
const SOUL_NUDGE := 0.15
const CHARGE_NUDGE := 0.2
const FOOT_LIFT := 0.04
# BODY CLEARANCE: drops (struck enemy's chest), Soul (the player's feet) and
# Sand Step dust (the player's feet) are anchored ON a standing capsule's
# axis, so a fixed small nudge leaves them INSIDE / BEHIND that body (depth
# test) and they were unreadable. Each such record keeps its body's REAL
# capsule (radius, height from its CollisionShape3D: an enemy's visible
# capsule mesh is sized from the same values; the player's billboard sprite
# plane through its 0.9 m centre lies inside that capsule's front support)
# and the quad is pushed along the camera back vector just past that
# capsule's front support plane (body_clearance + FRONT_MARGIN). The camera is
# orthographic, so the push never moves the accent on screen; depth test,
# world anchor, budgets and quotas are unchanged. The lethal hit squash
# (1.35 wide, 0.5 tall) has a SMALLER front support, so it is covered too.
const FRONT_MARGIN := 0.08
# The charge glyph floats beside the player's shoulder (camera right / up).
const CHARGE_SIDE := 0.7
const CHARGE_HEIGHT := 1.6
const BOUNDS_MARGIN := 0.25
# Bead positions (fraction of source -> recipient) per transfer frame.
const BEAD_STEPS := [[0.2, 0.4], [0.45, 0.65], [0.7, 0.9]]


class Sector:
	var node: MeshInstance3D
	var material: ShaderMaterial
	var active := false
	var variant: int = 0
	var whirl := false
	var age: float = 0.0
	var frame: int = -1
	var order: int = 0
	var center := Vector3.ZERO
	var direction := Vector3.RIGHT
	var reach: float = 0.0
	var arc: float = 0.0
	var inner: float = 0.0
	var attack_id: int = 0


class Record:
	var effect: int = 0
	var variant: int = 0
	var age: float = 0.0
	var point := Vector3.ZERO
	var target := Vector3.ZERO
	var direction := Vector3.RIGHT
	var follow_id: int = 0
	var order: int = 0
	# BODY CLEARANCE: the anchoring body's capsule (radius, height; ZERO = none)
	# and the anchor's height above that body's feet.
	var body := Vector2.ZERO
	var above_feet: float = 0.0


var _player_id: int = 0
var _sectors: Array[Sector] = []
var _records: Array[Record] = []
var _clock: float = 0.0
var _order: int = 0
var _view: MultiMeshInstance3D
var _seen_soul: int = -1
var _charge_visible := false
var _bleed_frame: int = -1
var _bleeds_in_frame: int = 0
var _transfer_frame: int = -1
var _transfers_in_frame: int = 0
# The open ordinary dash (Sand Step).
var _dash_id: int = 0
var _dash_open := false
var _dash_travel: float = 0.0
var _dash_motes: int = 0
var _dash_last := Vector3.ZERO
var _dash_heading := Vector3.RIGHT

# Diagnostics (tests / the load fixture; gameplay never reads them).
var spawned := {}
var overflowed := {}
var swings_by_variant := {}
var whirlwinds: int = 0
var afterimages: int = 0
var sector_overflowed: int = 0
var throttled_bleeds: int = 0
var throttled_transfers: int = 0
var dashes_seen: int = 0
var dash_steps_seen: int = 0
var dashes_closed: int = 0
var charge_frames_shown: int = 0
var peak_records: int = 0
var peak_sectors: int = 0
var drawn_instances: int = 0
var clears: int = 0
var bounds_updates: int = 0

var _box_min := Vector3.ZERO
var _box_max := Vector3.ZERO
var _box_empty := true


func setup(player: Node3D) -> void:
	# Call once after add_child (CombatController.setup). Atlas, shaders,
	# the shared plane and every slot material are built here (prewarmed).
	_player_id = player.get_instance_id() if player != null else 0
	process_mode = Node.PROCESS_MODE_ALWAYS
	Art.prewarm()
	for effect in EFFECTS:
		spawned[effect] = 0
		overflowed[effect] = 0
	swings_by_variant = {Art.SWING_NORMAL: 0, Art.SWING_HARVEST: 0}
	# Each slot owns its material. Tint only the metal bands at setup,
	# preserving the dark silhouette and the red Harvest Swing cue.
	var accent := Color.WHITE
	if player != null and player.has_method(&"ultimate_accent"):
		accent = player.call(&"ultimate_accent", &"titan_scythe")
	for index in range(SECTOR_SLOTS):
		var slot := Sector.new()
		slot.material = Art.new_sector_material()
		if accent != Color.WHITE:
			slot.material.set_shader_parameter(&"c_body", accent.darkened(0.34))
			slot.material.set_shader_parameter(&"c_light", accent)
			slot.material.set_shader_parameter(&"c_rim", accent.lightened(0.62))
		slot.node = MeshInstance3D.new()
		slot.node.name = "ReaperSector%d" % index
		slot.node.mesh = Art.sector_plane()
		slot.node.material_override = slot.material
		slot.node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		slot.node.visible = false
		add_child(slot.node)
		_sectors.append(slot)
	var multimesh := MultiMesh.new()
	multimesh.transform_format = MultiMesh.TRANSFORM_3D
	multimesh.use_custom_data = true
	multimesh.mesh = Art.upright_quad()
	multimesh.instance_count = MAX_UPRIGHT
	multimesh.visible_instance_count = 0
	_view = MultiMeshInstance3D.new()
	_view.name = "ReaperAtlasView"
	_view.multimesh = multimesh
	_view.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_view.custom_aabb = AABB(-Vector3.ONE * BOUNDS_MARGIN, Vector3.ONE * BOUNDS_MARGIN * 2.0)
	add_child(_view)


static func budget_for(effect: int) -> int:
	match effect:
		Art.Effect.DROPS:
			return DROP_BUDGET
		Art.Effect.TRANSFER:
			return TRANSFER_BUDGET
		Art.Effect.DUST:
			return DUST_BUDGET
		Art.Effect.MOTE:
			return MOTE_BUDGET
		Art.Effect.SOUL:
			return SOUL_BUDGET
	return 0


# ------------------------------------------------------------------ swings --

func spawn_swing(center: Vector3, direction: Vector3, reach: float, arc: float, whirlwind: bool, harvest: bool,
		attack_id: int = 0) -> void:
	# ONE resolved owned swing (see INPUTS): its exact MeleeArc shape.
	var aim := _flat(direction)
	var variant := Art.SWING_HARVEST if harvest else Art.SWING_NORMAL
	var inner := Art.inner_radius(reach)
	_start_sector(center, aim, reach, inner, arc, whirlwind, variant, attack_id)
	swings_by_variant[variant] = int(swings_by_variant.get(variant, 0)) + 1
	if whirlwind:
		whirlwinds += 1
	if harvest:
		afterimages += 1
		_start_sector(center, aim, Art.after_reach(reach), inner, arc, whirlwind, Art.SWING_AFTER, attack_id)


func _start_sector(center: Vector3, aim: Vector3, reach: float, inner: float, arc: float, whirlwind: bool, variant: int,
		attack_id: int) -> void:
	var slot: Sector = null
	for candidate in _sectors:
		if not candidate.active:
			slot = candidate
			break
	if slot == null:
		for candidate in _sectors:
			if slot == null or candidate.order < slot.order:
				slot = candidate
		sector_overflowed += 1
	if slot == null:
		return
	_order += 1
	slot.active = true
	slot.variant = variant
	slot.whirl = whirlwind or arc >= 360.0
	slot.age = 0.0
	slot.frame = 0
	slot.order = _order
	slot.center = center
	slot.direction = aim
	slot.reach = maxf(reach, 0.0)
	slot.arc = 360.0 if slot.whirl else clampf(arc, 0.0, 360.0)
	slot.inner = clampf(inner, 0.0, slot.reach)
	slot.attack_id = attack_id
	var extent := Art.sector_extent(slot.reach)
	var material := slot.material
	material.set_shader_parameter(&"extent", extent)
	material.set_shader_parameter(&"reach", slot.reach)
	material.set_shader_parameter(&"inner", slot.inner)
	material.set_shader_parameter(&"aim", Vector2(aim.x, aim.z))
	material.set_shader_parameter(&"half_angle", deg_to_rad(slot.arc * 0.5))
	material.set_shader_parameter(&"whirl", slot.whirl)
	material.set_shader_parameter(&"variant", variant)
	material.set_shader_parameter(&"accent", Art.sickle_angle(aim, 0))
	material.set_shader_parameter(&"frame", 0)
	slot.node.global_transform = Transform3D(Basis.from_scale(Vector3(extent * 2.0, 1.0, extent * 2.0)),
		center + Vector3.UP * Art.SECTOR_LIFT)
	slot.node.visible = true
	var live := 0
	for candidate in _sectors:
		if candidate.active:
			live += 1
	peak_sectors = maxi(peak_sectors, live)


func _set_sector_frame(slot: Sector, frame: int) -> void:
	if frame == slot.frame:
		return
	slot.frame = frame
	if frame < 0:
		slot.active = false
		slot.node.visible = false
		slot.material.set_shader_parameter(&"frame", -1)
		return
	slot.material.set_shader_parameter(&"frame", frame)
	if slot.whirl:
		slot.material.set_shader_parameter(&"accent", Art.sickle_angle(slot.direction, frame))


# ------------------------------------------------------------ short effects --

func spawn_bleed(point: Vector3, struck: Node3D = null) -> bool:
	# One ACCEPTED primary application; false when this frame's quota is used.
	# `struck` (the bleeding body) only sets the BODY CLEARANCE.
	var frame := Engine.get_physics_frames()
	if frame != _bleed_frame:
		_bleed_frame = frame
		_bleeds_in_frame = 0
	if _bleeds_in_frame >= BLEEDS_PER_FRAME:
		throttled_bleeds += 1
		return false
	_bleeds_in_frame += 1
	var record := Record.new()
	record.effect = Art.Effect.DROPS
	record.point = point + Vector3.UP * BODY_HEIGHT
	record.body = body_of(struck)
	record.above_feet = BODY_HEIGHT
	_push(record)
	return true


func spawn_transfer(from: Vector3, to: Vector3) -> bool:
	# One ACCEPTED inherited transfer (source position -> recipient).
	var frame := Engine.get_physics_frames()
	if frame != _transfer_frame:
		_transfer_frame = frame
		_transfers_in_frame = 0
	if _transfers_in_frame >= TRANSFERS_PER_FRAME:
		throttled_transfers += 1
		return false
	_transfers_in_frame += 1
	var record := Record.new()
	record.effect = Art.Effect.TRANSFER
	record.point = from
	record.target = to
	_push(record)
	return true


func note_dash_step(dash_id: int, from: Vector3, to: Vector3) -> void:
	# One Player.dash_step of an ordinary Sand Step (see INPUTS).
	var player := instance_from_id(_player_id) as Node3D
	if player == null or not Art.owns_weapon(player.get("weapon") as Resource) or dash_id <= 0:
		return
	dash_steps_seen += 1
	var step := Vector3(to.x - from.x, 0.0, to.z - from.z)
	if dash_id != _dash_id:
		if _dash_open:
			_close_dash()
		_dash_id = dash_id
		_dash_open = true
		_dash_travel = 0.0
		_dash_motes = 0
		var requested: Vector3 = player.get("dash_direction")
		_dash_heading = _flat(step) if step.length_squared() > 0.000001 else _flat(requested)
		dashes_seen += 1
		_spawn_dust(from, -_dash_heading)
	var length := step.length()
	if length > 0.000001:
		_dash_heading = step / length
		# Marks at every MOTE_SPACING of ACTUAL travel, on the real segment.
		while _dash_motes < MOTES_PER_DASH and _dash_travel + length >= MOTE_SPACING * float(_dash_motes + 1):
			var along := MOTE_SPACING * float(_dash_motes + 1) - _dash_travel
			var record := Record.new()
			record.effect = Art.Effect.MOTE
			record.point = from.lerp(to, clampf(along / length, 0.0, 1.0))
			record.direction = _dash_heading
			_push(record)
			_dash_motes += 1
		_dash_travel += length
	_dash_last = to


func _close_dash() -> void:
	_dash_open = false
	dashes_closed += 1
	_spawn_dust(_dash_last, _dash_heading)


func _spawn_dust(point: Vector3, direction: Vector3) -> void:
	var record := Record.new()
	record.effect = Art.Effect.DUST
	record.point = point
	record.direction = _flat(direction)
	# The puff sits at the player's feet (dash start / end).
	record.body = body_of(instance_from_id(_player_id) as Node3D)
	record.above_feet = FOOT_LIFT
	_push(record)


func _spawn_soul(player: Node3D) -> void:
	var record := Record.new()
	record.effect = Art.Effect.SOUL
	record.point = player.global_position
	record.follow_id = player.get_instance_id()
	record.body = body_of(player)
	record.above_feet = FOOT_LIFT
	_push(record)


static func body_of(node: Node3D) -> Vector2:
	# (radius, height) of a standing body's REAL capsule; ZERO when unknown.
	if node == null or not is_instance_valid(node):
		return Vector2.ZERO
	var shape_node := node.get_node_or_null("CollisionShape3D") as CollisionShape3D
	if shape_node == null or not (shape_node.shape is CapsuleShape3D):
		return Vector2.ZERO
	var capsule := shape_node.shape as CapsuleShape3D
	return Vector2(capsule.radius, capsule.height)


static func body_clearance(body: Vector2, above_feet: float, back: Vector3) -> float:
	# Distance along the camera back vector from an anchor ON the capsule axis,
	# `above_feet` over its feet, to the capsule's front support plane (see
	# BODY CLEARANCE): every point of a camera-facing quad pushed this far lies
	# in front of the whole body. 0 when there is no body.
	if body.x <= 0.0 or body.y <= 0.0:
		return 0.0
	var radius := minf(body.x, body.y * 0.5)
	var low := (radius - above_feet) * back.y
	var high := (body.y - radius - above_feet) * back.y
	return maxf(low, high) + radius * back.length()


func _nudge(record: Record, base: float, back: Vector3) -> float:
	if record.body.x <= 0.0:
		return base
	return maxf(base, body_clearance(record.body, record.above_feet, back) + FRONT_MARGIN)


func _push(record: Record) -> void:
	var same := 0
	var oldest := -1
	for index in range(_records.size()):
		if _records[index].effect != record.effect:
			continue
		same += 1
		if oldest < 0 or _records[index].order < _records[oldest].order:
			oldest = index
	if same >= budget_for(record.effect) and oldest >= 0:
		_records.remove_at(oldest)
		overflowed[record.effect] = int(overflowed.get(record.effect, 0)) + 1
	_order += 1
	record.order = _order
	_records.append(record)
	spawned[record.effect] = int(spawned.get(record.effect, 0)) + 1
	peak_records = maxi(peak_records, _records.size())


static func _flat(direction: Vector3) -> Vector3:
	var flat := Vector3(direction.x, 0.0, direction.z)
	return flat.normalized() if flat.length_squared() > 0.000001 else Vector3.RIGHT


# ------------------------------------------------------------------ clock --

func advance(delta: float) -> void:
	# One PLAYING physics step (see CLOCK).
	var step_seconds := delta if is_finite(delta) and delta > 0.0 else 0.0
	_clock += step_seconds
	for slot in _sectors:
		if not slot.active:
			continue
		slot.age += step_seconds
		_set_sector_frame(slot, Art.frame_at(Art.sector_timeline(slot.variant, slot.whirl), slot.age))
	for index in range(_records.size() - 1, -1, -1):
		var record := _records[index]
		record.age += step_seconds
		if Art.frame_at(Art.effect_timeline(record.effect), record.age) < 0:
			_records.remove_at(index)
	_watch_player()


func _watch_player() -> void:
	var player := instance_from_id(_player_id) as Node3D
	if player == null or not player.is_inside_tree():
		_charge_visible = false
		return
	# The open dash ends when the body is no longer DASHING.
	if _dash_open and player.has_method("is_dashing") and not bool(player.call("is_dashing")):
		_close_dash()
	# A REAL Soul Harvest activation (Player.register_scythe_kill counted it).
	if "soul_procs" in player:
		var procs := int(player.get("soul_procs"))
		if _seen_soul < 0:
			_seen_soul = procs
		elif procs > _seen_soul:
			_seen_soul = procs
			_spawn_soul(player)
	_charge_visible = player.has_method("is_harvest_swing_ready") and bool(player.call("is_harvest_swing_ready"))


func clear() -> void:
	# Travel, secured finale, run result (see CLEARING).
	for slot in _sectors:
		slot.active = false
		slot.frame = -1
		slot.node.visible = false
		slot.material.set_shader_parameter(&"frame", -1)
	_records.clear()
	_seen_soul = -1
	_charge_visible = false
	_dash_open = false
	_dash_id = 0
	_bleed_frame = -1
	_bleeds_in_frame = 0
	_transfer_frame = -1
	_transfers_in_frame = 0
	clears += 1
	_sync()


# ------------------------------------------------------------------- draw --

func _process(_delta: float) -> void:
	_sync()


func refresh() -> void:
	# Tests / fixtures: copy the current state into the instance buffer now.
	_sync()


func _sync() -> void:
	if _view == null:
		return
	var multimesh := _view.multimesh
	var camera: Camera3D = get_viewport().get_camera_3d() if is_inside_tree() else null
	if camera == null:
		multimesh.visible_instance_count = 0
		drawn_instances = 0
		return
	var facing := camera.global_basis.orthonormalized()
	var right := facing.x
	var up := facing.y
	var back := facing.z
	var index := 0
	var world_to_view := _view.global_transform.affine_inverse()
	_box_empty = true
	for record in _records:
		var frame := Art.frame_at(Art.effect_timeline(record.effect), record.age)
		if frame < 0:
			continue
		match record.effect:
			Art.Effect.DROPS:
				index = _write(multimesh, index, Art.cell(Art.Kind.DROPS, 0, frame), record.point, right, up, back,
					_nudge(record, DROP_NUDGE, back), world_to_view)
			Art.Effect.TRANSFER:
				if frame < BEAD_STEPS.size():
					var steps: Array = BEAD_STEPS[frame]
					for fraction: float in steps:
						index = _write(multimesh, index, Art.cell(Art.Kind.BEAD, 0, 0), _bead_point(record, fraction), right,
							up, back, BEAD_NUDGE, world_to_view)
				else:
					index = _write(multimesh, index, Art.cell(Art.Kind.SPLASH, 0, frame - BEAD_STEPS.size()),
						record.target + Vector3.UP * BODY_HEIGHT, right, up, back, DROP_NUDGE, world_to_view)
			Art.Effect.DUST:
				var side := Art.SIDE_RIGHT if record.direction.dot(right) >= 0.0 else Art.SIDE_LEFT
				index = _write(multimesh, index, Art.cell(Art.Kind.DUST, side, frame), record.point + Vector3.UP * FOOT_LIFT,
					right, up, back, _nudge(record, DUST_NUDGE, back), world_to_view)
			Art.Effect.MOTE:
				index = _write(multimesh, index, Art.cell(Art.Kind.MOTE, 0, frame), record.point + Vector3.UP * FOOT_LIFT,
					right, up, back, DUST_NUDGE, world_to_view)
			Art.Effect.SOUL:
				var point := record.point
				var owner_node: Node3D = instance_from_id(record.follow_id) as Node3D if record.follow_id != 0 else null
				if owner_node != null and owner_node.is_inside_tree():
					point = owner_node.global_position
				index = _write(multimesh, index, Art.cell(Art.Kind.SOUL, 0, frame), point + Vector3.UP * FOOT_LIFT, right,
					up, back, _nudge(record, SOUL_NUDGE, back), world_to_view)
	if _charge_visible:
		var player := instance_from_id(_player_id) as Node3D
		if player != null and player.is_inside_tree():
			var at := player.global_position + right * CHARGE_SIDE + Vector3.UP * CHARGE_HEIGHT
			index = _write(multimesh, index, Art.cell(Art.Kind.CHARGE, 0, Art.charge_frame(_clock)), at, right, up, back,
				CHARGE_NUDGE, world_to_view)
			charge_frames_shown += 1
	multimesh.visible_instance_count = index
	drawn_instances = index
	_apply_bounds()


func _bead_point(record: Record, fraction: float) -> Vector3:
	var point := record.point.lerp(record.target, fraction)
	return point + Vector3.UP * (BODY_HEIGHT + TRANSFER_ARC * sin(PI * fraction))


func _write(multimesh: MultiMesh, index: int, entry: Array, point: Vector3, right: Vector3, up: Vector3, back: Vector3,
		nudge: float, world_to_view: Transform3D) -> int:
	# entry = [Rect2i atlas rect, Vector2 pivot, Rect2 uv] (Art.cell). The quad
	# is the cell at 0.055 m per texel with its pivot texel on `point`; the
	# instance transform is stored in the view's local space. Returns the next
	# free instance index (never beyond MAX_UPRIGHT).
	if index >= MAX_UPRIGHT or entry.size() < 3:
		return index
	var rect: Rect2i = entry[0]
	var pivot: Vector2 = entry[1]
	var uv: Rect2 = entry[2]
	var width := float(rect.size.x) * Art.PIXEL_SIZE
	var height := float(rect.size.y) * Art.PIXEL_SIZE
	var center := point + right * ((float(rect.size.x) * 0.5 - pivot.x) * Art.PIXEL_SIZE) \
		+ up * ((pivot.y - float(rect.size.y) * 0.5) * Art.PIXEL_SIZE) + back * nudge
	var local := world_to_view * Transform3D(Basis(right * width, up * height, back), center)
	multimesh.set_instance_transform(index, local)
	multimesh.set_instance_custom_data(index, Color(uv.position.x, uv.position.y, uv.size.x, uv.size.y))
	var half_x := local.basis.x * 0.5
	var half_y := local.basis.y * 0.5
	_grow_box(local.origin, half_x.abs() + half_y.abs())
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

func live_count(effect: int = -1) -> int:
	if effect < 0:
		return _records.size()
	var count := 0
	for record in _records:
		if record.effect == effect:
			count += 1
	return count


func live_sectors() -> int:
	var count := 0
	for slot in _sectors:
		if slot.active:
			count += 1
	return count


func sectors() -> Array[Dictionary]:
	# Plain copies of the live sector slots (tests): the model values the slot
	# was given and the uniforms its material really holds.
	var result: Array[Dictionary] = []
	for slot in _sectors:
		if not slot.active:
			continue
		var material := slot.material
		result.append({"variant": slot.variant, "whirl": slot.whirl, "age": slot.age, "frame": slot.frame,
			"order": slot.order, "center": slot.center, "direction": slot.direction, "reach": slot.reach, "arc": slot.arc,
			"attack_id": slot.attack_id, "node": slot.node,
			"u_reach": float(material.get_shader_parameter(&"reach")),
			"u_inner": float(material.get_shader_parameter(&"inner")),
			"u_extent": float(material.get_shader_parameter(&"extent")),
			"u_half_angle": float(material.get_shader_parameter(&"half_angle")),
			"u_aim": material.get_shader_parameter(&"aim"),
			"u_whirl": bool(material.get_shader_parameter(&"whirl")),
			"u_variant": int(material.get_shader_parameter(&"variant")),
			"u_frame": int(material.get_shader_parameter(&"frame")),
			"u_accent": float(material.get_shader_parameter(&"accent"))})
	return result


func sector_nodes() -> Array[MeshInstance3D]:
	var result: Array[MeshInstance3D] = []
	for slot in _sectors:
		result.append(slot.node)
	return result


func records() -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	for record in _records:
		result.append({"effect": record.effect, "age": record.age, "point": record.point, "target": record.target,
			"direction": record.direction, "order": record.order,
			"frame": Art.frame_at(Art.effect_timeline(record.effect), record.age)})
	return result


func charge_shown() -> bool:
	return _charge_visible


func dash_open() -> bool:
	return _dash_open


func clock() -> float:
	return _clock


func view_node() -> MultiMeshInstance3D:
	return _view


func snapshot() -> Dictionary:
	return {"records": _records.size(), "sectors": live_sectors(), "spawned": spawned.duplicate(),
		"overflowed": overflowed.duplicate(), "swings_by_variant": swings_by_variant.duplicate(), "whirlwinds": whirlwinds,
		"afterimages": afterimages, "sector_overflowed": sector_overflowed, "throttled_bleeds": throttled_bleeds,
		"throttled_transfers": throttled_transfers, "dashes": dashes_seen, "dashes_closed": dashes_closed,
		"charge": _charge_visible, "peak_records": peak_records, "peak_sectors": peak_sectors, "drawn": drawn_instances,
		"clears": clears}
