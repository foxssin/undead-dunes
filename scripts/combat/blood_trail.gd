extends RefCounted

# ---------------------------------------------------------------------------
# BloodTrail: the Desert Reaper's BLOOD PATH (stable id blood_path; requires
# Bleeding Edge rank 1), run-owned and bounded. One instance per
# CombatController; Restart frees it, travel and the secured finale call
# clear().
#
# SAND STEP COLLISION (checked before this feature was written)
# Sand Step (player.gd MOVEMENT PHASE / BODY COLLISIONS) drops the enemy
# presence bit 16 from the player's mask while dashing and during its grace:
# the dash PHASES THROUGH enemy bodies and is stopped only by walls (layer 1).
# move_and_slide therefore reports NO enemy contact during a dash. Blood Path
# adds no new movement ability and changes no collision bit: it only LOOKS.
# Player emits dash_step(dash_id, from, to) after every physics step whose
# phase was DASHING, with the positions before and after that step's
# move_and_slide, i.e. the movement the body ACTUALLY performed (wall slides
# included; a wall-blocked step is short). on_dash_step() sweeps a capsule of
# the player's body radius + CONTACT_MARGIN along exactly that segment (ONE
# shape query, MAX_CONTACTS results, enemy hit layer) and accepts a contact
# only with a clear world ray from the player to it, so nothing is touched
# through a wall.
#
# ACTIVATION (never retroactive)
# The first contact of a dash with an enemy that is ALREADY bleeding
# (Enemy.has_active_bleed: its own PRIMARY stacks from the scythe, or
# INHERITED bleed a dying neighbour spread to it) activates the trail for the
# REST of that dash: the trail starts at the point of the step's segment
# closest to that enemy, never earlier, and grows with every later DASHING
# step. Order inside one Player physics step: dash movement -> dash_step (this
# contact check) -> the swing at the end of the step. A swing therefore never
# makes a target "already bleeding" for a dash step that came before it, and
# Sand Step itself applies no bleed in this build (its three ranks only change
# cooldown and distance), so there is no simultaneous Sand Step bleed to order
# against.
#
# BLEED EXTENSION (Enemy.extend_primary_bleed / extend_inherited_bleed)
# Every bleeding enemy the dash contacts is extended ONCE per dash by the
# rank's seconds: whole bleed ticks are appended at the SAME tick damage
# (normal tick strength kept, no restart). PRIMARY stacks stay primary;
# INHERITED entries stay inherited (they keep dealing proc-free
# INHERITED_BLEED, never become a primary stack, never gain a spread
# allowance, never add an entry). The remaining bleed of every stack/entry
# never exceeds the normal bleed duration + MAX_EXTRA_SECONDS (2 s), so
# repeated dashes cannot add bleed without end.
#
# TRAIL DAMAGE
# The dash's damage per enemy is decided at activation: blood_path_fraction x
# the reference scythe hit (WeaponStats.reference_volley(): noncritical,
# ordinary upgrades, never Harvest Swing). Each enemy takes it at most ONCE
# per dash across ALL of that dash's segments (flat, DamageSource.BLOOD_TRAIL:
# no bleed, no new Blood Path, no proc). The trail lives TRAIL_SECONDS of
# active time and is TRAIL_WIDTH wide.
# BROADPHASE: per PLAYING physics step every live segment of an active dash
# gets ONE box query of its own (the segment + TRAIL_WIDTH/2 + QUERY_MARGIN
# to each side, MAX_TRAIL_CANDIDATES results), so the union of the queries
# encloses the REAL polyline (a wall slide or a bend included), never a
# straight first-to-last chord. Each candidate then gets the exact distance
# test against every segment of the dash and a world ray from its nearest
# trail point, so nothing is hit through a wall. At most MAX_SEGMENTS (24)
# trail queries per step in total.
#
# SEGMENTS
# A dash step that continues the dash's last segment in a straight line
# (contiguous, within MERGE_MAX_ANGLE_DEG of the segment's own heading and
# within MERGE_MAX_OFFSET of its line) extends that segment instead of adding
# one: a straight dash is one exact segment. A bend (a wall slide) starts a
# new segment. A merged run lives TRAIL_SECONDS after its newest part.
#
# LIMITS
#   MAX_SEGMENTS_PER_DASH (12): a 13th segment of the same dash drops that
#   dash's OLDEST segment (rolling, without any damage); a segment is never
#   stretched into a chord across a bend or a wall.
#   MAX_SEGMENTS (24) alive in total: the OLDEST segment is dropped without
#   any further damage. MAX_HITS_PER_DASH ids per hit list; a dash's lists die
#   with its last segment.
#
# VISUALS: one flat strip per segment (shared immutable mesh), scaled to the
# segment's REAL length and oriented along it (a near-zero activation stub
# uses the dash step's heading). Every strip has a unique name
# ("BloodTrail_<order>") and the metadata VISUAL_META = VISUAL_KIND;
# visual_nodes() lists the strips this model owns. Paket D pixel look
# (scripts/presentation/reaper_pixel_art.gd BLOOD PATH BAND): the shared mesh
# wears the dark-red 0.1 m cell-band material, and each strip's
# material_override is one of the THREE shared stage materials chosen from
# its segment's remaining ACTIVE seconds (ReaperArt.band_stage: FRESH just
# after its newest part, FADING in its last 0.5 s). Presentation only: the
# stage never feeds contact, damage, lifetime or the queries above, and no
# material, mesh or texture is made per segment or per step.
#
# AUDIO EVENT (Character Skill Audio; this model names no autoload)
#   trail_activated(dash_id, inherited_only)  emitted exactly where
#   `activations` counts: the FIRST bleeding contact of a dash, so at most once
#   per dash. Later segments, merged steps, extensions (primary or inherited),
#   trail hits, a healthy contact and a blocked/contact-less dash emit nothing.
#   A Blood Path extension never adds the general Bleeding Edge application
#   cue either (it is not Enemy.apply_bleed).
# ---------------------------------------------------------------------------

signal trail_activated(dash_id: int, inherited_only: bool)

const DamageSource := preload("res://scripts/combat/damage_source.gd")
const EffectQueries := preload("res://scripts/combat/effect_queries.gd")
const ReaperArt := preload("res://scripts/presentation/reaper_pixel_art.gd")

const TRAIL_SECONDS := 2.0
const TRAIL_WIDTH := 0.9
const CONTACT_MARGIN := 0.15
const QUERY_MARGIN := 0.6
const MAX_CONTACTS := 16
const MAX_TRAIL_CANDIDATES := 32
const MAX_SEGMENTS_PER_DASH := 12
const MAX_SEGMENTS := 24
const MAX_HITS_PER_DASH := 64
const MAX_EXTRA_SECONDS := 2.0
const MAX_VERTICAL_GAP := 1.5
const MERGE_MAX_ANGLE_DEG := 2.0
const MERGE_MAX_OFFSET := 0.02
const MIN_VISUAL_LENGTH := 0.05
const TRAIL_COLOR := Color(0.55, 0.02, 0.04, 0.78)
const VISUAL_META := &"skill_effect"
const VISUAL_KIND := &"blood_trail"

static var _segment_mesh: BoxMesh

var queries := EffectQueries.new()
# dash id -> {"active": bool, "damage": float, "extended": Array[int],
# "damaged": Array[int], "segments": Array[Dictionary]}; a segment is
# {"from": Vector3, "to": Vector3, "dir": Vector2 (flat heading, ZERO for a
# stub), "remaining": float, "order": int, "visual": MeshInstance3D or null}.
var _dashes: Dictionary = {}
var _order: int = 0
# The dash id of the latest dash_step: an inactive entry (extensions only)
# lives exactly as long as its dash is the current one.
var _current_dash: int = 0

# Diagnostics (tests and the load fixture).
var dash_steps_seen: int = 0
var contact_queries: int = 0
var activations: int = 0
var inherited_activations: int = 0
var extensions: int = 0
var inherited_extensions: int = 0
var extension_refused: int = 0
var trail_hits: int = 0
var trail_damage: float = 0.0
var segments_dropped: int = 0
var segments_merged: int = 0
var segments_rolled: int = 0
var cleared: int = 0
var max_segments_seen: int = 0
var trail_queries_last_step: int = 0
var max_trail_queries_seen: int = 0


func segment_count() -> int:
	var total := 0
	for id: int in _dashes.keys():
		total += ((_dashes[id] as Dictionary)["segments"] as Array).size()
	return total


func dash_count() -> int:
	return _dashes.size()


func is_active(dash_id: int) -> bool:
	return _dashes.has(dash_id) and bool((_dashes[dash_id] as Dictionary)["active"])


func remaining_lifetimes() -> PackedFloat64Array:
	# Active seconds every live segment has left (tests: pause freezes them).
	var result := PackedFloat64Array()
	for id: int in _dashes.keys():
		for segment: Dictionary in (_dashes[id] as Dictionary)["segments"]:
			result.append(float(segment["remaining"]))
	return result


func segments_of(dash_id: int) -> Array:
	if not _dashes.has(dash_id):
		return []
	var result: Array = []
	for segment: Dictionary in (_dashes[dash_id] as Dictionary)["segments"]:
		result.append([segment["from"], segment["to"]])
	return result


func all_segments() -> Array:
	# [from, to] of every live segment (visual fixtures).
	var result: Array = []
	for id: int in _dashes.keys():
		for segment: Dictionary in (_dashes[id] as Dictionary)["segments"]:
			result.append([segment["from"], segment["to"]])
	return result


func visual_nodes() -> Array[MeshInstance3D]:
	# The strips this model OWNS for its live segments (tests and fixtures
	# compare them with the effect root; Godot may rename duplicate names, so
	# ownership is never inferred from a name).
	var result: Array[MeshInstance3D] = []
	for id: int in _dashes.keys():
		for segment: Dictionary in (_dashes[id] as Dictionary)["segments"]:
			var visual: Variant = segment.get("visual", null)
			if is_instance_valid(visual):
				result.append(visual as MeshInstance3D)
	return result


func clear() -> void:
	cleared += segment_count()
	for id: int in _dashes.keys():
		for segment: Dictionary in (_dashes[id] as Dictionary)["segments"]:
			_free_visual(segment.get("visual", null))
	_dashes.clear()
	_current_dash = 0


# -------------------------------------------------------------- dash step --

func on_dash_step(dash_id: int, from: Vector3, to: Vector3, player: Node3D, stats: WeaponStats,
		effect_root: Node) -> void:
	# See SAND STEP COLLISION and ACTIVATION. Called inside the player's own
	# physics step (CombatController gates it on PLAYING).
	if stats == null or stats.blood_path_seconds <= 0.0 or dash_id <= 0 or player == null:
		return
	var spatial := effect_root as Node3D
	if spatial == null or not spatial.is_inside_tree():
		return
	dash_steps_seen += 1
	_current_dash = dash_id
	var space := spatial.get_world_3d().direct_space_state
	var dash: Dictionary = _dashes.get(dash_id, {})
	var is_new := dash.is_empty()
	if is_new:
		var fresh_extended: Array[int] = []
		var fresh_damaged: Array[int] = []
		var fresh_segments: Array[Dictionary] = []
		dash = {"active": false, "damage": 0.0, "extended": fresh_extended, "damaged": fresh_damaged,
			"segments": fresh_segments}
	var extended: Array[int] = dash["extended"]
	var radius := (float(player.call("get_body_radius")) if player.has_method("get_body_radius") else 0.45) + CONTACT_MARGIN
	contact_queries += 1
	var trail_start := Vector3.INF
	var start_inherited_only := false
	var eye_height := 0.9
	var max_remaining := maxf(stats.bleed_duration, 0.5) + MAX_EXTRA_SECONDS
	for enemy in queries.enemies_along(space, from, to, radius, eye_height, MAX_CONTACTS):
		if not EffectQueries.usable_target(enemy, from.y, MAX_VERTICAL_GAP):
			continue
		var primary := enemy.has_method("has_primary_bleed") and bool(enemy.call("has_primary_bleed"))
		var bleeding := primary
		if enemy.has_method("has_active_bleed"):
			bleeding = bool(enemy.call("has_active_bleed"))
		if not bleeding:
			continue
		var touch := EffectQueries.closest_on_segment(enemy.global_position, from, to)
		if not queries.line_clear(space, touch + Vector3.UP * eye_height, enemy.global_position + Vector3.UP * eye_height):
			continue
		var id := enemy.get_instance_id()
		if not extended.has(id) and extended.size() < MAX_HITS_PER_DASH:
			extended.append(id)
			var grew := false
			if primary and bool(enemy.call("extend_primary_bleed", stats.blood_path_seconds, max_remaining)):
				grew = true
			if enemy.has_method("extend_inherited_bleed") \
					and bool(enemy.call("extend_inherited_bleed", stats.blood_path_seconds, max_remaining)):
				inherited_extensions += 1
				grew = true
			if grew:
				extensions += 1
			else:
				extension_refused += 1
		if not bool(dash["active"]):
			if not trail_start.is_finite() or touch.distance_squared_to(from) < trail_start.distance_squared_to(from):
				trail_start = touch
				start_inherited_only = not primary
	var heading := Vector2(to.x - from.x, to.z - from.z)
	if not bool(dash["active"]) and trail_start.is_finite():
		# Activation: the trail starts HERE, never over the earlier path.
		dash["active"] = true
		dash["damage"] = maxf(0.0, stats.blood_path_fraction * stats.reference_volley())
		activations += 1
		if start_inherited_only:
			inherited_activations += 1
		_add_segment(dash_id, dash, trail_start, to, heading, effect_root)
		trail_activated.emit(dash_id, start_inherited_only)
	elif bool(dash["active"]):
		_add_segment(dash_id, dash, from, to, heading, effect_root)
	# Remember the dash only when it has something to keep: an active trail,
	# or extensions that must not repeat during the rest of this dash.
	if is_new and (bool(dash["active"]) or not extended.is_empty()):
		_dashes[dash_id] = dash


func _add_segment(dash_id: int, dash: Dictionary, from: Vector3, to: Vector3, heading: Vector2,
		effect_root: Node) -> void:
	var segments: Array[Dictionary] = dash["segments"]
	var step := Vector2(to.x - from.x, to.z - from.z)
	if step.length_squared() < 0.0001 and not segments.is_empty():
		return
	if not segments.is_empty():
		var last: Dictionary = segments[segments.size() - 1]
		if _continues(last, from, to):
			# A straight continuation: the merged segment IS the real path.
			last["to"] = to
			last["remaining"] = TRAIL_SECONDS
			var last_dir: Vector2 = last["dir"]
			var last_from: Vector3 = last["from"]
			if last_dir == Vector2.ZERO:
				var span := Vector2(to.x - last_from.x, to.z - last_from.z)
				if span.length() >= MIN_VISUAL_LENGTH:
					last["dir"] = span.normalized()
			_place_visual(last.get("visual", null), last["from"], to, heading)
			_stage_visual(last)
			segments_merged += 1
			return
	if segments.size() >= MAX_SEGMENTS_PER_DASH:
		# Rolling per-dash cap: the dash's OLDEST segment goes (no damage).
		_free_visual(segments[0].get("visual", null))
		segments.remove_at(0)
		segments_rolled += 1
	while segment_count() >= MAX_SEGMENTS:
		if not _drop_oldest_segment(dash_id):
			break
	_order += 1
	var direction := step.normalized() if step.length() >= MIN_VISUAL_LENGTH else Vector2.ZERO
	segments.append({"from": from, "to": to, "dir": direction, "remaining": TRAIL_SECONDS, "order": _order,
		"visual": _make_visual(effect_root, from, to, heading, _order)})
	# A dash is registered after its first segment, so count it explicitly.
	var alive := segment_count()
	if not _dashes.has(dash_id):
		alive += segments.size()
	max_segments_seen = maxi(max_segments_seen, alive)


func _continues(last: Dictionary, from: Vector3, to: Vector3) -> bool:
	# True when the step from -> to extends `last` along its own straight line
	# (see SEGMENTS). Never true across a bend, so no chord can form.
	var end: Vector3 = last["to"]
	if Vector2(from.x - end.x, from.z - end.z).length() > MERGE_MAX_OFFSET:
		return false
	var step := Vector2(to.x - from.x, to.z - from.z)
	if step.length_squared() < 0.000001:
		return true
	var direction: Vector2 = last["dir"]
	if direction == Vector2.ZERO:
		# A near-zero activation stub at `from`: any step continues it.
		return true
	if step.normalized().dot(direction) < cos(deg_to_rad(MERGE_MAX_ANGLE_DEG)):
		return false
	var origin: Vector3 = last["from"]
	return absf(direction.cross(Vector2(to.x - origin.x, to.z - origin.z))) <= MERGE_MAX_OFFSET


# ---------------------------------------------------------------- advance --

func advance(delta: float, effect_root: Node, flow: RunFlow) -> void:
	# One PLAYING physics step: age segments, then the per-segment queries of
	# every live active dash (see TRAIL DAMAGE).
	trail_queries_last_step = 0
	var step := maxf(delta, 0.0)
	for dash_id: int in _dashes.keys():
		var dash: Dictionary = _dashes[dash_id]
		var segments: Array[Dictionary] = dash["segments"]
		for index in range(segments.size() - 1, -1, -1):
			var segment: Dictionary = segments[index]
			segment["remaining"] = float(segment["remaining"]) - step
			if float(segment["remaining"]) <= 0.0:
				_free_visual(segment.get("visual", null))
				segments.remove_at(index)
			else:
				_stage_visual(segment)
		if segments.is_empty() and bool(dash["active"]):
			# The trail is gone: its hit lists die with it.
			_dashes.erase(dash_id)
	var spatial := effect_root as Node3D
	if spatial == null or not spatial.is_inside_tree():
		return
	var space := spatial.get_world_3d().direct_space_state
	for dash_id: int in _dashes.keys():
		if flow != null and not flow.is_playing():
			break
		if not _dashes.has(dash_id):
			continue
		var dash: Dictionary = _dashes[dash_id]
		if bool(dash["active"]) and not (dash["segments"] as Array).is_empty():
			_damage_along(dash, space, flow)
		elif not bool(dash["active"]) and dash_id != _current_dash:
			# A finished dash that never activated keeps nothing.
			_dashes.erase(dash_id)
	max_trail_queries_seen = maxi(max_trail_queries_seen, trail_queries_last_step)


func _damage_along(dash: Dictionary, space: PhysicsDirectSpaceState3D, flow: RunFlow) -> void:
	var segments: Array[Dictionary] = dash["segments"]
	var damaged: Array[int] = dash["damaged"]
	var damage := float(dash["damage"])
	if damage <= 0.0 or damaged.size() >= MAX_HITS_PER_DASH:
		return
	var half := TRAIL_WIDTH * 0.5
	var judged := {}
	for query_segment: Dictionary in segments:
		if flow != null and not flow.is_playing():
			return
		var query_from: Vector3 = query_segment["from"]
		var query_to: Vector3 = query_segment["to"]
		trail_queries_last_step += 1
		for enemy in queries.enemies_in_box(space, query_from + Vector3.DOWN * 0.3, query_to + Vector3.DOWN * 0.3,
				half + QUERY_MARGIN, 2.6, MAX_TRAIL_CANDIDATES):
			var id := enemy.get_instance_id()
			if damaged.has(id) or judged.has(id):
				continue
			judged[id] = true
			if not EffectQueries.usable_target(enemy, query_from.y, MAX_VERTICAL_GAP):
				continue
			var body_radius := float(enemy.call("get_body_radius")) if enemy.has_method("get_body_radius") else 0.4
			var nearest := INF
			var nearest_point := Vector3.ZERO
			for segment: Dictionary in segments:
				var a: Vector3 = segment["from"]
				var b: Vector3 = segment["to"]
				var distance := EffectQueries.flat_distance_to_segment(enemy.global_position, a, b)
				if distance < nearest:
					nearest = distance
					nearest_point = EffectQueries.closest_on_segment(enemy.global_position, a, b)
			if nearest > half + body_radius:
				continue
			if not queries.line_clear(space, nearest_point + Vector3.UP * 0.5, enemy.global_position + Vector3.UP * 0.5):
				continue
			damaged.append(id)
			trail_hits += 1
			trail_damage += damage
			enemy.call("take_attributed_hit", damage, DamageSource.BLOOD_TRAIL)
			if damaged.size() >= MAX_HITS_PER_DASH:
				return


func _drop_oldest_segment(keep_dash: int) -> bool:
	# The OLDEST live segment of any dash goes, without damage. The entry of
	# `keep_dash` (the dash being extended right now) is never erased here.
	var oldest_dash := -1
	var oldest_index := -1
	var oldest_order := 0
	for dash_id: int in _dashes.keys():
		var segments: Array[Dictionary] = (_dashes[dash_id] as Dictionary)["segments"]
		for index in range(segments.size()):
			var order := int(segments[index]["order"])
			if oldest_dash < 0 or order < oldest_order:
				oldest_dash = dash_id
				oldest_index = index
				oldest_order = order
	if oldest_dash < 0:
		return false
	var owner: Dictionary = _dashes[oldest_dash]
	var list: Array[Dictionary] = owner["segments"]
	_free_visual(list[oldest_index].get("visual", null))
	list.remove_at(oldest_index)
	segments_dropped += 1
	if list.is_empty() and oldest_dash != keep_dash:
		_dashes.erase(oldest_dash)
	return true


# ---------------------------------------------------------------- visuals --

func _free_visual(visual: Variant) -> void:
	if is_instance_valid(visual):
		(visual as Node).queue_free()


func _make_visual(effect_root: Node, from: Vector3, to: Vector3, heading: Vector2, order: int) -> MeshInstance3D:
	if effect_root == null or not effect_root.is_inside_tree():
		return null
	var strip := MeshInstance3D.new()
	strip.name = "BloodTrail_%d" % order
	strip.set_meta(VISUAL_META, VISUAL_KIND)
	strip.mesh = shared_segment_mesh()
	strip.material_override = ReaperArt.band_material(ReaperArt.band_stage(TRAIL_SECONDS, TRAIL_SECONDS))
	strip.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	effect_root.add_child(strip)
	_place_visual(strip, from, to, heading)
	return strip


func _stage_visual(segment: Dictionary) -> void:
	# Presentation only (see VISUALS): one of three SHARED stage materials from
	# the segment's remaining active seconds; assigned only when it changes.
	var visual: Variant = segment.get("visual", null)
	if not is_instance_valid(visual):
		return
	var strip := visual as MeshInstance3D
	var wanted := ReaperArt.band_material(ReaperArt.band_stage(float(segment["remaining"]), TRAIL_SECONDS))
	if strip.material_override != wanted:
		strip.material_override = wanted


func _place_visual(visual: Variant, from: Vector3, to: Vector3, heading: Vector2 = Vector2.ZERO) -> void:
	if not is_instance_valid(visual):
		return
	var strip := visual as MeshInstance3D
	var flat := Vector3(to.x - from.x, 0.0, to.z - from.z)
	var length := maxf(flat.length(), MIN_VISUAL_LENGTH)
	var forward := Vector3.FORWARD
	if flat.length() >= MIN_VISUAL_LENGTH:
		forward = flat.normalized()
	elif heading.length_squared() > 0.000001:
		# A near-zero stub follows the dash step, never a fixed world axis
		# (that would draw a crosswise bar).
		forward = Vector3(heading.x, 0.0, heading.y).normalized()
	var middle := (from + to) * 0.5
	middle.y = minf(from.y, to.y) + 0.03
	# Unit strip (TRAIL_WIDTH x 1 m) scaled to the REAL segment length.
	strip.global_transform = Transform3D(Basis.looking_at(forward, Vector3.UP) * Basis.from_scale(Vector3(1.0, 1.0, length)),
		middle)


static func shared_segment_mesh() -> BoxMesh:
	if _segment_mesh == null:
		_segment_mesh = BoxMesh.new()
		_segment_mesh.size = Vector3(TRAIL_WIDTH, 0.02, 1.0)
		# The shared ACTIVE cell-band material (TRAIL_COLOR stays the documented
		# body tone; strips override it with their stage, see VISUALS).
		for stage in range(ReaperArt.BAND_STAGES):
			ReaperArt.band_material(stage).set_shader_parameter(&"half_width", TRAIL_WIDTH * 0.5)
		_segment_mesh.material = ReaperArt.band_material(ReaperArt.BAND_ACTIVE)
	return _segment_mesh
