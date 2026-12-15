extends RefCounted

# ---------------------------------------------------------------------------
# UnitBlockade: the EVIDENCE that OTHER UNITS keep ONE actor from advancing
# (docs/ARCHITECTURE.md "Walker flesh throw"). Pure model: no node, no
# SceneTree, no physics query, no autoload; preloaded by path. One instance per
# flesh-throwing actor, created with it and never shared.
#
# OWNERSHIP AND DATA
# The ACTOR ADAPTER (enemy.gd WALKER FLESH THROW) reads the real engine facts
# of its OWN resolved move_and_slide (at most BODY.MAX_SLIDE_SCAN existing
# slide contacts, never a new cast) and hands them in as VALUES: the
# voluntary pursuit intent speed, the requested and the real post-move
# progress along it, flags for a direct blocking WORLD contact and a PLAYER
# contact, and up to MAX_BLOCKERS qualifying unit blockers as (instance id,
# position) pairs. This model never sees a node; stored blockers are ids and
# positions in fixed packed arrays (no per-step allocation, no dictionary).
#
# A QUALIFYING SAMPLE (commit) needs ALL of:
#   intent    the voluntary pursuit speed >= min_intent_speed (a near-zero
#             or HOLD intent never counts)
#   stall     real progress along the intent < max_progress_ratio x requested
#   unit      at least one offered blocker (the adapter only offers living,
#             crowd-solid enemy units whose horizontal contact normal presses
#             against the intent; never the player, the floor, scenery, a
#             phasing / dead / queued body)
#   no world  no direct blocking world contact this step (a wall / cactus /
#             terrain-owned stall resets: a unit next to a wall is no unit jam)
#   no player the player in the slide contacts resets (the player is NEVER a
#             unit blocker; pressing the player is combat)
# Any failed condition RESETS the evidence (with a counted reason). The FIRST
# qualifying sample anchors the target id, target point and heading; a later
# sample with another target id, a target jump > TARGET_JUMP, a heading turn
# beyond HEADING_DOT or an own jump > TELEPORT_DISTANCE resets and re-anchors.
# blocked_seconds grows by the sample's delta (ACTIVE time only: the adapter
# never samples outside a LIVE step).
#
# CROWD REST GAPS (bridge)
# The shared crowd rest (enemy.gd CROWD MOTION REST) parks the motion query of
# a jammed, distant body for up to ~0.1 s. Its slide contacts are then STALE
# and are never read as new evidence. A rest step may only BRIDGE existing
# evidence: the adapter revalidates the stored blocker ids cheaply (alive,
# solid, in the tree, not queued, not moved more than the drift bound) and
# its own position / heading; the gap since the last REAL qualifying sample
# must stay <= rest_gap_seconds. A valid bridge adds its delta (a real jam
# that rests still reaches the threshold in bounded ACTIVE time); an invalid
# or too long gap resets. Rest alone (no prior real evidence) never counts.
#
# COST: O(1) per call; MAX_BLOCKERS fixed slots; reason counters in one fixed
# PackedInt32Array. Diagnostics never feed the decision.
# ---------------------------------------------------------------------------

const MAX_BLOCKERS := 2
# A target farther than this from its anchored point is a NEW target (m).
const TARGET_JUMP := 3.0
# The direction to the target may turn by about 25 degrees at most.
const HEADING_DOT := 0.9
# An own displacement larger than this between two samples is a teleport (m).
const TELEPORT_DISTANCE := 1.0
const EPSILON := 0.000001

# RESET reasons (index into reset_reasons).
const REASON_CONTEXT := 0
const REASON_FREE := 1
const REASON_INTENT := 2
const REASON_NO_UNIT := 3
const REASON_WORLD := 4
const REASON_PLAYER := 5
const REASON_TARGET := 6
const REASON_TELEPORT := 7
const REASON_STALE := 8
const REASON_BLOCKER := 9
const REASON_IMPULSE := 10
const REASON_PHASE := 11
const REASON_FIRED := 12
const REASON_RANGE := 13
const REASON_COUNT := 14
const REASON_NAMES := ["context", "free", "intent", "no_unit", "world", "player", "target", "teleport", "stale",
	"blocker", "impulse", "phase", "fired", "range"]

var min_seconds: float = 1.5
var progress_ratio: float = 0.2
var min_intent_speed: float = 0.5
var rest_gap: float = 0.12

# Evidence (see the header). has_evidence false = everything below is unset.
var has_evidence := false
var blocked_seconds: float = 0.0
var gap_seconds: float = 0.0
var target_id: int = 0
var target_point := Vector3.INF
var heading := Vector3.ZERO
var last_position := Vector3.INF
var blocker_count: int = 0
var _ids := PackedInt64Array([0, 0])
var _spots := PackedVector3Array([Vector3.ZERO, Vector3.ZERO])
# Blockers offered for the sample being built (begin_sample .. commit).
var _pending_count: int = 0
var _pending_ids := PackedInt64Array([0, 0])
var _pending_spots := PackedVector3Array([Vector3.ZERO, Vector3.ZERO])
# Diagnostics (tests, inspector; never read by the decision).
var samples: int = 0
var accepted_samples: int = 0
var rejected_samples: int = 0
var bridged_steps: int = 0
var rest_without_evidence: int = 0
var resets: int = 0
var max_blocked_seconds: float = 0.0
var reset_reasons := PackedInt32Array()


func _init() -> void:
	reset_reasons.resize(REASON_COUNT)
	reset_reasons.fill(0)


func configure(blocked_seconds_needed: float, max_progress_ratio: float, intent_speed: float, rest_gap_seconds: float) -> void:
	# Copies the actor's (already sanitized) module values; bounded again here.
	min_seconds = clampf(blocked_seconds_needed, 0.05, 30.0) if is_finite(blocked_seconds_needed) else 1.5
	progress_ratio = clampf(max_progress_ratio, 0.0, 1.0) if is_finite(max_progress_ratio) else 0.2
	min_intent_speed = clampf(intent_speed, 0.0, 20.0) if is_finite(intent_speed) else 0.5
	rest_gap = clampf(rest_gap_seconds, 0.0, 1.0) if is_finite(rest_gap_seconds) else 0.12


func reset(reason: int) -> void:
	# Drops all evidence. Cheap and idempotent: an empty model only counts the
	# reason when it really had evidence (no per-step counter inflation).
	_pending_count = 0
	if not has_evidence:
		return
	has_evidence = false
	blocked_seconds = 0.0
	gap_seconds = 0.0
	target_id = 0
	target_point = Vector3.INF
	heading = Vector3.ZERO
	last_position = Vector3.INF
	blocker_count = 0
	resets += 1
	if reason >= 0 and reason < REASON_COUNT:
		reset_reasons[reason] += 1


func begin_sample() -> void:
	_pending_count = 0


func offer_blocker(id: int, spot: Vector3) -> bool:
	# One qualifying unit blocker of the sample being built (see the header).
	# Duplicates are ignored; beyond MAX_BLOCKERS nothing is stored (the
	# sample still counts as unit-blocked).
	if id == 0 or not spot.is_finite():
		return false
	for index in range(_pending_count):
		if _pending_ids[index] == id:
			return false
	if _pending_count >= MAX_BLOCKERS:
		return false
	_pending_ids[_pending_count] = id
	_pending_spots[_pending_count] = spot
	_pending_count += 1
	return true


func pending_count() -> int:
	return _pending_count


static func flat_unit(vector: Vector3) -> Vector3:
	var flat := Vector3(vector.x, 0.0, vector.z)
	var length := flat.length()
	return flat / length if length > EPSILON and is_finite(length) else Vector3.ZERO


static func pressing(normal: Vector3, intent_direction: Vector3, threshold: float = -0.3) -> bool:
	# A HORIZONTAL contact normal (|y| < 0.5) that opposes the intent: the
	# contact really blocks the requested motion (sliding past does not).
	if not normal.is_finite() or absf(normal.y) >= 0.5:
		return false
	var flat := flat_unit(normal)
	return flat != Vector3.ZERO and flat.dot(intent_direction) < threshold


static func progress_along(displacement: Vector3, intent_direction: Vector3) -> float:
	# Real post-move progress along the intent (flat metres, never negative).
	if not displacement.is_finite():
		return 0.0
	return maxf(0.0, Vector3(displacement.x, 0.0, displacement.z).dot(intent_direction))


func commit(delta: float, intent_speed: float, requested: float, progress: float, world_blocked: bool,
		player_contact: bool, own_position: Vector3, current_target_id: int, current_target: Vector3) -> bool:
	# One REAL resolved step (see A QUALIFYING SAMPLE). Returns true when the
	# step added evidence. The pending blockers are consumed in every case.
	samples += 1
	var offered := _pending_count
	_pending_count = 0
	var reason := -1
	if not is_finite(delta) or delta <= 0.0 or not own_position.is_finite():
		reason = REASON_CONTEXT
	elif world_blocked:
		reason = REASON_WORLD
	elif player_contact:
		reason = REASON_PLAYER
	elif not is_finite(intent_speed) or intent_speed < min_intent_speed or not (requested > EPSILON):
		reason = REASON_INTENT
	elif not is_finite(progress) or progress >= progress_ratio * requested:
		reason = REASON_FREE
	elif offered <= 0:
		reason = REASON_NO_UNIT
	elif current_target_id == 0 or not current_target.is_finite():
		reason = REASON_TARGET
	if reason >= 0:
		rejected_samples += 1
		reset(reason)
		return false
	var direction := flat_unit(current_target - own_position)
	if has_evidence:
		var moved_target := Vector2(current_target.x - target_point.x, current_target.z - target_point.z).length()
		if current_target_id != target_id or moved_target > TARGET_JUMP \
				or (direction != Vector3.ZERO and heading != Vector3.ZERO and direction.dot(heading) < HEADING_DOT):
			reset(REASON_TARGET)
		elif last_position.is_finite() and own_position.distance_to(last_position) > TELEPORT_DISTANCE:
			reset(REASON_TELEPORT)
	if not has_evidence:
		# The first qualifying sample anchors the evidence.
		has_evidence = true
		blocked_seconds = 0.0
		target_id = current_target_id
		target_point = current_target
		heading = direction
	blocked_seconds += delta
	gap_seconds = 0.0
	last_position = own_position
	blocker_count = offered
	for index in range(offered):
		_ids[index] = _pending_ids[index]
		_spots[index] = _pending_spots[index]
	accepted_samples += 1
	max_blocked_seconds = maxf(max_blocked_seconds, blocked_seconds)
	return true


func bridge(delta: float, still_valid: bool) -> bool:
	# One CROWD REST step (see CROWD REST GAPS). `still_valid` is the actor's
	# cheap revalidation of the stored blockers, its own position and heading.
	if not has_evidence:
		rest_without_evidence += 1
		return false
	if not is_finite(delta) or delta <= 0.0:
		return false
	gap_seconds += delta
	if gap_seconds > rest_gap + EPSILON:
		reset(REASON_STALE)
		return false
	if not still_valid:
		reset(REASON_BLOCKER)
		return false
	blocked_seconds += delta
	bridged_steps += 1
	max_blocked_seconds = maxf(max_blocked_seconds, blocked_seconds)
	return true


func is_jammed() -> bool:
	# Enough continuous, FRESH evidence for a throw.
	return has_evidence and blocked_seconds >= min_seconds - EPSILON and gap_seconds <= rest_gap + EPSILON


func stored_blocker_id(index: int) -> int:
	return _ids[index] if index >= 0 and index < blocker_count else 0


func stored_blocker_spot(index: int) -> Vector3:
	return _spots[index] if index >= 0 and index < blocker_count else Vector3.INF


func reason_count(reason: int) -> int:
	return reset_reasons[reason] if reason >= 0 and reason < REASON_COUNT else 0


func snapshot() -> Dictionary:
	# Diagnostics only (a new dictionary per call; never per physics step).
	var reasons := {}
	for index in range(REASON_COUNT):
		reasons[REASON_NAMES[index]] = reset_reasons[index]
	return {"has_evidence": has_evidence, "blocked_seconds": blocked_seconds, "gap_seconds": gap_seconds,
		"target_id": target_id, "blockers": blocker_count, "samples": samples, "accepted": accepted_samples,
		"rejected": rejected_samples, "bridged": bridged_steps, "rest_without_evidence": rest_without_evidence,
		"resets": resets, "max_blocked_seconds": max_blocked_seconds, "reasons": reasons, "jammed": is_jammed()}
