extends RefCounted

# ---------------------------------------------------------------------------
# MedkitDropModel: the PURE run-owned ledger of the physical bandage kits
# (Step 7, docs/ARCHITECTURE.md "Medkits"). No node, no RNG, no audio, no
# RunState: the controller (medkit_drop_controller.gd) rolls, heals and
# draws; this model only decides WHERE a kit lies, WHETHER a drop fits and
# WHICH kit a player standing somewhere may take. Preloaded by path.
#
# BOUNDS (technical start limits, user-approved)
#   MAX_RECORDS_PER_AREA (8) ground kits per area and at most MAX_AREAS (8)
#   areas with kits. A drop beyond either cap creates NO record (no overflow
#   list, no auto-payout, no replacement of an older kit); the refusal is
#   only counted (cap_refused / area_cap_refused). Kits never expire: no
#   wall-clock or play-time timer; they lie until they are taken or the run
#   (or, through the arena scene, its areas) ends.
# ROLL ADMISSION (admit_roll)
#   One roll per accepted kill TOKEN (the victim's instance id, a value): a
#   replayed / re-entrant death notice with the same token is refused before
#   any random number is drawn. The memory is a bounded ring of the last
#   TOKEN_MEMORY tokens (the Arena's own kill dedupe stays the first gate);
#   nothing grows with the run's length.
# COLLECTION (take_near)
#   Only in the CURRENT area, within the horizontal radius (sanitized like the
#   Coin / Shard radius: base 1.75 m, the Resonance radius when active, bounded
#   by MutationShardModel.MAX_PICKUP_RADIUS) and MAX_PICKUP_HEIGHT vertically
#   (never through floors). The NEAREST kit is ERASED FIRST and returned; the
#   controller heals afterwards. At most ONE kit per call; the controller
#   calls it only while the player really needs healing, so a kit is never
#   consumed at full health and nothing is ever swept or taken from afar.
# ---------------------------------------------------------------------------

const PICKUP_RADIUS := MutationShardModel.PICKUP_RADIUS
const MAX_PICKUP_RADIUS := MutationShardModel.MAX_PICKUP_RADIUS
# Vertical tolerance between the feet and a ground kit (one floor step, the
# same tolerance as the Coin pickups).
const MAX_PICKUP_HEIGHT := 1.25
const MAX_RECORDS_PER_AREA := 8
const MAX_AREAS := 8
const TOKEN_MEMORY := 64

var closed := false
# Statistics (validation and the debug inspector; never read by gameplay).
var drops_added: int = 0
var cap_refused: int = 0
var area_cap_refused: int = 0
var invalid_refused: int = 0
var duplicate_tokens: int = 0
var taken: int = 0

# id -> {"id": int, "area": StringName, "pos": Vector3, "heal": float}
var _records := {}
# area -> Array of ids in creation order.
var _order := {}
var _next_id := 1
var _tokens: Array[int] = []


static func sanitized_radius(radius: float) -> float:
	# Invalid values fall back to the base radius; valid ones are bounded.
	if not is_finite(radius) or radius <= 0.0:
		return PICKUP_RADIUS
	return minf(radius, MAX_PICKUP_RADIUS)


func admit_roll(token: int) -> bool:
	# See ROLL ADMISSION. false = no roll may happen for this token.
	if closed or token == 0:
		return false
	if _tokens.has(token):
		duplicate_tokens += 1
		return false
	_tokens.append(token)
	if _tokens.size() > TOKEN_MEMORY:
		_tokens.remove_at(0)
	return true


func add_drop(area: StringName, point: Vector3, heal: float) -> int:
	# A rolled kit at `point` in `area`; returns its id, or 0 when refused
	# (closed, invalid values, or a cap: see BOUNDS).
	if closed:
		return 0
	if not point.is_finite() or not is_finite(heal) or heal <= 0.0:
		invalid_refused += 1
		return 0
	if not _order.has(area) and _order.size() >= MAX_AREAS:
		area_cap_refused += 1
		return 0
	if area_count(area) >= MAX_RECORDS_PER_AREA:
		cap_refused += 1
		return 0
	var id := _next_id
	_next_id += 1
	_records[id] = {"id": id, "area": area, "pos": point, "heal": heal}
	if not _order.has(area):
		_order[area] = []
	(_order[area] as Array).append(id)
	drops_added += 1
	return id


func take_near(feet: Vector3, area: StringName, radius: float = PICKUP_RADIUS) -> Dictionary:
	# See COLLECTION. Returns the ERASED record (a copy) or {}.
	if closed or not feet.is_finite():
		return {}
	var reach := sanitized_radius(radius)
	var best := 0
	var best_distance := INF
	for id: int in area_ids(area):
		var record: Dictionary = _records.get(id, {})
		if record.is_empty():
			continue
		var point: Vector3 = record.pos
		if absf(point.y - feet.y) > MAX_PICKUP_HEIGHT:
			continue
		var distance := Vector2(point.x - feet.x, point.z - feet.z).length()
		if distance <= reach and distance < best_distance:
			best = id
			best_distance = distance
	if best == 0:
		return {}
	var claimed: Dictionary = (_records[best] as Dictionary).duplicate()
	_erase(best)
	taken += 1
	return claimed


func close() -> void:
	# RESULT: no further drop or collection.
	closed = true


func live_count() -> int:
	return _records.size()


func area_count(area: StringName) -> int:
	return (_order.get(area, []) as Array).size()


func area_ids(area: StringName) -> Array:
	# Creation order; read-only use (the controller draws from it).
	return _order.get(area, []) as Array


func area_total() -> int:
	return _order.size()


func get_record(id: int) -> Dictionary:
	return _records.get(id, {}) as Dictionary


func snapshot() -> Dictionary:
	var by_area := {}
	for area: StringName in _order.keys():
		by_area[area] = area_count(area)
	return {"live": live_count(), "areas": by_area, "drops": drops_added, "taken": taken,
		"cap_refused": cap_refused, "area_cap_refused": area_cap_refused, "invalid_refused": invalid_refused,
		"duplicate_tokens": duplicate_tokens, "token_memory": _tokens.size(), "closed": closed}


func _erase(id: int) -> void:
	var record: Dictionary = _records.get(id, {})
	if record.is_empty():
		return
	_records.erase(id)
	var area: StringName = record.area
	var ids: Array = _order.get(area, [])
	ids.erase(id)
	# An emptied area keeps its slot in _order (bounded by MAX_AREAS); it is
	# the same area the player can return to.
