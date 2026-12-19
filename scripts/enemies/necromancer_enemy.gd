extends "res://scripts/enemies/enemy.gd"

# ---------------------------------------------------------------------------
# NecromancerEnemy: the Necropolis caster's BODY (docs/ARCHITECTURE.md
# "Necromancer"). Everything an ordinary enemy has stays in enemy.gd: damage,
# death, the ONE `defeated` signal, regular kill rewards, bleed, knockback,
# body collisions, terrain steering, distance cleanup and hit flash. This file
# only adds the caster's locomotion, casting poses and glow. It has no attack of
# its own, no timer and no RNG: raising Walkers (clock, graves, caps,
# reservations, spawning) belongs to the run's NecromancerController, which
# drives the warning and signals a successful release.
#
# LOCOMOTION (EnemyDefinition.range_band -> RangeIntent, as the Bloated)
#   APPROACH  the ordinary chase (pursuit_speed, KIND_PURSUIT steering): a
#             caster that drifted too far walks back, so it stays reachable
#   RETREAT   away from the player, bent towards the nearest outer wall while
#             it is farther than edge_preferred_distance and away from it
#             inside edge_min_distance, so it slides along the edge instead of
#             pinning itself in a corner; steered as KIND_AUTHORED (its own
#             goal). RangeIntent's CORNERED fallback bounds every stall.
#   HOLD      drifts towards the edge lane at half speed while that does not
#             bring it closer to the player; otherwise stands still
#   Off screen it closes in (PRESSURE_CLOSE_IN), so it never hides unseen.
# bind_room() hands in the current room (an empty rect = unbounded: no edge
# bias) before the body enters the tree; the controller re-binds it on an
# area change.
#
# FACING: the body turns towards the player even while retreating. The atlas
# samples that turn for its direction row. The hitbox never turns.
# ---------------------------------------------------------------------------

const RangeIntent := preload("res://scripts/enemies/ai/range_intent.gd")
# Jade casting glow while a grave warning of this caster is pending.
const CAST_GLOW := Color(0.3, 0.95, 0.62)
const CAST_GLOW_ENERGY := 0.8
const FACE_TURN_RATE := 6.0
const HOLD_DRIFT_FACTOR := 0.5
# A drift is allowed while it does not move towards the player faster than this
# fraction of its own speed (dot of the drift with the player direction).
const HOLD_DRIFT_MAX_CLOSING := 0.2
const EDGE_HYSTERESIS := 0.5
const SCREEN_MARGIN := 48.0

var range_intent: RangeIntent = RangeIntent.new()
var room: Rect2 = Rect2()
var edge_preferred_distance: float = 5.0
var edge_min_distance: float = 2.5
var casting := false
var _cast_progress := 0.0
# Test hook: -1 uses the real camera, 0 forces "off screen", 1 "on screen".
var screen_check_override: int = -1
# Diagnostics (tests / inspector; gameplay never reads them).
var intent_changes: int = 0
var edge_drift_steps: int = 0
var _step_origin := Vector3.ZERO
var _step_request: float = 0.0
var _drifting := false


func _ready() -> void:
	super()
	range_intent.configure(definition.range_band if definition != null else null)


func bind_room(bounds: Rect2, preferred: float, minimum: float) -> void:
	# NecromancerController: before add_child and on every area change.
	room = bounds if AreaBounds.is_bounded(bounds) else Rect2()
	edge_min_distance = maxf(0.5, minimum) if is_finite(minimum) else 2.5
	edge_preferred_distance = maxf(edge_min_distance, preferred) if is_finite(preferred) else 5.0


func set_casting(value: bool) -> void:
	# The controller's grave warning of THIS caster started / ended.
	if casting == value or is_dead:
		return
	casting = value
	_cast_progress = 0.0
	if _heavy_motion != null:
		_update_heavy_motion(0.0, Vector3.ZERO)
	else:
		_present_action(&"special" if value else &"")
	refresh_base_emission()


func set_cast_progress(progress: float) -> void:
	# The grave countdown owns the warning, including pauses and cancellation.
	if not casting or is_dead or _heavy_motion == null:
		return
	_cast_progress = progress
	_update_heavy_motion(0.0, Vector3.ZERO)


func release_cast() -> void:
	# Only a successful raise gets the shared ranged release and follow-through.
	if is_dead or casting or _heavy_motion == null:
		return
	_heavy_motion.begin_spit(-visual_root.basis.z)
	_update_heavy_motion(0.0, Vector3.ZERO)


func _update_heavy_motion(delta: float, _facing: Vector3) -> void:
	var action := _heavy_motion.advance_spit(delta, velocity, -visual_root.basis.z, casting, _cast_progress)
	_present_action(&"special" if casting else action)


func _base_glow() -> Dictionary:
	if casting and not is_dead:
		return {"color": CAST_GLOW, "energy": CAST_GLOW_ENERGY}
	return super()


func _on_death() -> void:
	super()
	casting = false


func _allows_crowd_rest() -> bool:
	# A caster always resolves its motion (it is never part of a jammed chase).
	return false


func _custom_visual_faces_itself() -> bool:
	return true


# ------------------------------------------------------------- locomotion --

func _behavior_velocity(delta: float, to_player: Vector3) -> Vector3:
	_step_origin = global_position
	_step_request = 0.0
	_drifting = false
	var distance := Vector2(to_player.x, to_player.z).length()
	var pressure := RangeIntent.PRESSURE_NONE if _is_on_screen() else RangeIntent.PRESSURE_CLOSE_IN
	var intent := range_intent.update(distance, pressure, delta)
	if range_intent.changed:
		intent_changes += 1
		notify_locomotion_intent_changed()
	_face(to_player, delta)
	var desired := Vector3.ZERO
	var toward := Vector3(to_player.x, 0.0, to_player.z).normalized() if distance > 0.001 else Vector3.ZERO
	if intent == RangeIntent.APPROACH:
		desired = toward * pursuit_speed()
	elif intent == RangeIntent.RETREAT:
		var away := -toward if toward != Vector3.ZERO else Vector3.ZERO
		desired = (away + edge_bias()).normalized() * pursuit_speed()
	else:
		var drift := _outward()
		if drift != Vector3.ZERO and _wall_distance() > edge_preferred_distance + EDGE_HYSTERESIS \
				and drift.dot(toward) <= HOLD_DRIFT_MAX_CLOSING:
			desired = drift * pursuit_speed() * HOLD_DRIFT_FACTOR
			_drifting = true
			edge_drift_steps += 1
	_step_request = Vector2(desired.x, desired.z).length() * delta
	return desired


func edge_bias() -> Vector3:
	# Towards the nearest wall while far from it, away from it when too close,
	# nothing inside the lane (or in an unbounded area).
	var outward := _outward()
	if outward == Vector3.ZERO:
		return Vector3.ZERO
	var wall := _wall_distance()
	if wall < edge_min_distance:
		return -outward
	if wall > edge_preferred_distance + EDGE_HYSTERESIS:
		return outward * 0.6
	return Vector3.ZERO


func _wall_distance() -> float:
	if not AreaBounds.is_bounded(room):
		return INF
	var at := global_position
	return minf(minf(at.x - room.position.x, room.end.x - at.x), minf(at.z - room.position.y, room.end.y - at.z))


func _outward() -> Vector3:
	# Unit direction to the nearest wall (zero when unbounded).
	if not AreaBounds.is_bounded(room):
		return Vector3.ZERO
	var at := global_position
	var best := at.x - room.position.x
	var direction := Vector3.LEFT
	if room.end.x - at.x < best:
		best = room.end.x - at.x
		direction = Vector3.RIGHT
	if at.z - room.position.y < best:
		best = at.z - room.position.y
		direction = Vector3.FORWARD
	if room.end.y - at.z < best:
		direction = Vector3.BACK
	return direction


func _after_move(delta: float) -> void:
	# RangeIntent CORNERED FALLBACK input: requested vs real planar motion.
	if not is_dead:
		var moved := Vector2(global_position.x - _step_origin.x, global_position.z - _step_origin.z).length()
		range_intent.note_motion(_step_request, moved, delta)
	_step_request = 0.0


func _terrain_steering_kind() -> int:
	# A retreat or edge drift follows its OWN goal (KIND_AUTHORED); the
	# approach is the ordinary pursuit.
	if range_intent.intent == RangeIntent.RETREAT or _drifting:
		return TerrainSteering.KIND_AUTHORED
	return super()


func _terrain_observes_near_player(kind: int) -> bool:
	# As the Bloated: a wall behind a retreating caster is navigation, not combat.
	return kind == TerrainSteering.KIND_AUTHORED and range_intent.intent == RangeIntent.RETREAT


func _face(to_player: Vector3, delta: float) -> void:
	var body: Node3D = visual_root if visual_root != null else mesh
	if body == null or Vector2(to_player.x, to_player.z).length_squared() < 0.0001:
		return
	var goal := atan2(-to_player.x, -to_player.z)
	body.rotation.y = lerp_angle(body.rotation.y, goal, clampf(FACE_TURN_RATE * delta, 0.0, 1.0))


func _is_on_screen() -> bool:
	if screen_check_override >= 0:
		return screen_check_override == 1
	if not is_inside_tree():
		return false
	var camera := get_viewport().get_camera_3d()
	if camera == null or not camera.is_inside_tree():
		return false
	var point := global_position + Vector3.UP * 1.2
	if camera.is_position_behind(point):
		return false
	return get_viewport().get_visible_rect().grow(-SCREEN_MARGIN).has_point(camera.unproject_position(point))


func necromancer_snapshot() -> Dictionary:
	# Plain data for tests and the debug inspector.
	return {"intent": RangeIntent.intent_name(range_intent.intent), "casting": casting, "room": room,
		"wall_distance": _wall_distance(), "intent_changes": intent_changes, "edge_drift_steps": edge_drift_steps,
		"health": health, "dead": is_dead}
