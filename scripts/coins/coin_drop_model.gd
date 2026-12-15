extends RefCounted

# ---------------------------------------------------------------------------
# CoinDropModel: the pure, run-owned LEDGER of physical Coin pickups on the
# ground (docs/ARCHITECTURE.md "Coin rewards"). No nodes, audio, autoloads or
# random numbers: CoinDropController rolls, asks the run's ProgressRun for an
# entitlement, turns this ledger into pixel coins and advances it only from
# Arena frames that may collect (PLAYING and the SECURED reward walk), so
# pause, every choice / reveal, travel, RESULT and TRANSITION freeze it.
#
# RECORDS (one record = one visible pickup)
#   {id, area, pos, home, coins, drop, state, t, from, drops}
#   coins  the Coins this pickup owes (20 per merged drop; plain mirror of the
#          run's entitlement, which is the authority that pays)
#   drop   the ProgressRun entitlement id that owes them (one per record)
#   GROUND   lies at `home` in its area until the player comes near
#   ATTRACT  proximity pickup: flies from `from` into the player in
#            ATTRACT_SECONDS of MODEL time, then is collected
#   There is NO expiry and no wall clock: an uncollected pickup stays where
#   it fell, in its area, until the run ends (then it is simply never paid).
#
# COLLECTION (advance): only records of the CURRENT area; a GROUND record
#   starts flying when it lies within the explicit horizontal radius of the
#   player's feet AND within MAX_PICKUP_HEIGHT vertically (no pickup from
#   another floor); non-finite input collects nothing. A collected record is
#   ERASED FIRST and then returned to the caller, which claims it once.
#
# MERGING AND THE CAP (bounded records, exact values, never a silent loss)
#   plan_drop() decides where a new drop goes WITHOUT mutating anything:
#     merge      a GROUND record of the same area within MERGE_RADIUS (and
#                MAX_PICKUP_HEIGHT): nearest wins, ties by the lower id
#     new        below MAX_RECORDS_PER_AREA records: a new record
#     aggregate  at the cap: the nearest GROUND record of that area (else
#                the nearest record of any state, i.e. a flight in progress),
#                found by a bounded scan of <= MAX_RECORDS_PER_AREA records.
#                The target keeps its position (no teleport) and still has
#                to be reached / collected: the value is never paid early.
#   merge_into() then adds the exact value to the target. A refused plan
#   (closed ledger, bad point, too many areas) issues nothing, so no value
#   can exist without a record. Records are bounded by
#   MAX_RECORDS_PER_AREA x MAX_AREAS (only areas that really received drops).
#
# EXACT VALUE (invariant checked by tests/regression/coin_rewards_core.gd)
#   dropped_coins == pending_coins() + collected_coins
# ---------------------------------------------------------------------------

enum State { GROUND, ATTRACT }

# Base horizontal pickup radius: the existing Mutation Shard / Resonance
# source (1.75 m); the caller passes the live Resonance radius per step.
const PICKUP_RADIUS := MutationShardModel.PICKUP_RADIUS
const MAX_PICKUP_RADIUS := MutationShardModel.MAX_PICKUP_RADIUS
# Vertical tolerance between the feet and a ground pickup (one floor step).
const MAX_PICKUP_HEIGHT := 1.25
# A flying pickup closer than this to the player is collected at once.
const COLLECT_RADIUS := 0.45
const ATTRACT_SECONDS := 0.28
# Upper bound of one model step; a long hitch never teleports a flight.
const MAX_STEP := 0.25
# Drops closer than this merge into one record.
const MERGE_RADIUS := 1.2
const MAX_RECORDS_PER_AREA := 128
const MAX_AREAS := 8
# Defensive bound of one record's value (every kill of a run merged).
const MAX_RECORD_COINS := 20 * 1000000

var closed := false
# Statistics (validation and the debug inspector; never read by gameplay).
var dropped_coins: int = 0
var collected_coins: int = 0
var drops: int = 0
var merges: int = 0
var aggregations: int = 0
var collections: int = 0
var refused_drops: int = 0
var max_records_seen: int = 0
var last_radius: float = PICKUP_RADIUS

var _next_id: int = 1
var _records: Dictionary = {}
# area -> Array[int] record ids in creation order.
var _order: Dictionary = {}
var _pending: int = 0


# ------------------------------------------------------------------ queries --

static func sanitized_radius(radius: float) -> float:
	# Invalid values fall back to the base radius; valid ones are bounded.
	if not is_finite(radius) or radius <= 0.0:
		return PICKUP_RADIUS
	return minf(radius, MAX_PICKUP_RADIUS)


func live_count() -> int:
	return _records.size()


func area_count(area: StringName) -> int:
	return (_order.get(area, []) as Array).size()


func area_ids(area: StringName) -> Array:
	# Creation order; read-only use (the controller draws from it).
	return _order.get(area, []) as Array


func areas() -> Array:
	return _order.keys()


func get_record(id: int) -> Dictionary:
	return _records.get(id, {}) as Dictionary


func pending_coins() -> int:
	return _pending


func area_coins(area: StringName) -> int:
	var total := 0
	for id: int in area_ids(area):
		total += int((_records[id] as Dictionary).coins)
	return total


func flying_count() -> int:
	var count := 0
	for record: Dictionary in _records.values():
		if int(record.state) == State.ATTRACT:
			count += 1
	return count


func has_drop(drop_id: int) -> bool:
	for record: Dictionary in _records.values():
		if int(record.drop) == drop_id:
			return true
	return false


func is_conserved() -> bool:
	return dropped_coins == _pending + collected_coins


# -------------------------------------------------------------------- drops --

func plan_drop(area: StringName, point: Vector3) -> Dictionary:
	# Pure: {"ok", "target" (record id to merge into, 0 = a new record),
	# "kind" (&"merge" / &"new" / &"aggregate"), "reason"}.
	var plan := {"ok": false, "target": 0, "kind": &"", "reason": &""}
	if closed:
		plan.reason = &"closed"
		return plan
	if area == &"" or not point.is_finite():
		plan.reason = &"invalid"
		return plan
	if not _order.has(area) and _order.size() >= MAX_AREAS:
		plan.reason = &"areas"
		return plan
	var near := _nearest(area, point, MERGE_RADIUS, true, true)
	if near > 0:
		plan.ok = true
		plan.target = near
		plan.kind = &"merge"
		return plan
	if area_count(area) < MAX_RECORDS_PER_AREA:
		plan.ok = true
		plan.kind = &"new"
		return plan
	# At the cap: never refuse a value the player earned; join an existing
	# record of the SAME area at ITS position (see MERGING AND THE CAP):
	# the nearest ground record on this floor, else any ground record, else
	# the nearest record at all (a flight in progress).
	var target := _nearest(area, point, INF, true, true)
	if target <= 0:
		target = _nearest(area, point, INF, true, false)
	if target <= 0:
		target = _nearest(area, point, INF, false, false)
	if target <= 0:
		plan.reason = &"invalid"
		return plan
	plan.ok = true
	plan.target = target
	plan.kind = &"aggregate"
	return plan


func add_drop(area: StringName, point: Vector3, coins: int, drop_id: int) -> int:
	# A NEW record (plan_drop said "new"). Returns its id, 0 when refused.
	if closed or area == &"" or not point.is_finite() or coins <= 0 or coins > MAX_RECORD_COINS or drop_id <= 0 \
			or area_count(area) >= MAX_RECORDS_PER_AREA or (not _order.has(area) and _order.size() >= MAX_AREAS) \
			or has_drop(drop_id):
		refused_drops += 1
		return 0
	var id := _next_id
	_next_id += 1
	_records[id] = {"id": id, "area": area, "pos": point, "home": point, "coins": coins, "drop": drop_id,
		"state": State.GROUND, "t": 0.0, "from": point, "drops": 1}
	if not _order.has(area):
		_order[area] = []
	(_order[area] as Array).append(id)
	drops += 1
	dropped_coins += coins
	_pending += coins
	max_records_seen = maxi(max_records_seen, _records.size())
	return id


func merge_into(record_id: int, coins: int, aggregated: bool = false) -> bool:
	# Adds the exact value of one more drop to an existing record (plan_drop
	# said "merge" / "aggregate"; the run already merged the entitlement).
	var record := get_record(record_id)
	if closed or record.is_empty() or coins <= 0 or int(record.coins) > MAX_RECORD_COINS - coins:
		refused_drops += 1
		return false
	record.coins = int(record.coins) + coins
	record.drops = int(record.drops) + 1
	drops += 1
	dropped_coins += coins
	_pending += coins
	if aggregated:
		aggregations += 1
	else:
		merges += 1
	return true


# ---------------------------------------------------------------- advancing --

func advance(delta: float, player_pos: Vector3, area: StringName, radius: float = PICKUP_RADIUS) -> Array:
	# One collecting frame in `area` (see COLLECTION). Returns the collected
	# records as [{"id", "drop", "coins"}] (already erased from the ledger).
	var collected: Array = []
	if closed or not is_finite(delta) or delta < 0.0 or not player_pos.is_finite():
		return collected
	var step := minf(delta, MAX_STEP)
	var reach := sanitized_radius(radius)
	last_radius = reach
	for id: int in area_ids(area).duplicate():
		var record: Dictionary = _records[id]
		if int(record.state) == State.GROUND:
			var home: Vector3 = record.home
			if _flat_sq(home, player_pos) <= reach * reach and absf(home.y - player_pos.y) <= MAX_PICKUP_HEIGHT:
				record.state = State.ATTRACT
				record.t = 0.0
				record.from = home
			else:
				continue
		record.t = float(record.t) + step
		var progress := clampf(float(record.t) / ATTRACT_SECONDS, 0.0, 1.0)
		var eased := progress * progress
		var from: Vector3 = record.from
		var point := from.lerp(player_pos, eased)
		point.y = from.y + (player_pos.y - from.y) * eased + 0.5 * sin(progress * PI)
		record.pos = point
		if progress >= 1.0 or (progress > 0.0 and sqrt(_flat_sq(point, player_pos)) <= COLLECT_RADIUS):
			collected.append(_collect(id))
	return collected


func settle_area_change(current: StringName) -> int:
	# Travel left an area mid-pickup: its flights drop back to their ground
	# point (nothing is collected, nothing moves to another area).
	var reverted := 0
	for record: Dictionary in _records.values():
		if StringName(record.area) != current and int(record.state) == State.ATTRACT:
			record.state = State.GROUND
			record.pos = record.home
			record.t = 0.0
			reverted += 1
	return reverted


func close() -> void:
	# RESULT: no further drop or collection. Uncollected values stay unpaid.
	closed = true


func snapshot() -> Dictionary:
	var by_area := {}
	for area: StringName in _order.keys():
		by_area[area] = {"records": area_count(area), "coins": area_coins(area)}
	return {"records": _records.size(), "pending": _pending, "dropped": dropped_coins, "collected": collected_coins,
		"drops": drops, "merges": merges, "aggregations": aggregations, "collections": collections,
		"refused": refused_drops, "flying": flying_count(), "closed": closed, "max_records_seen": max_records_seen,
		"areas": by_area, "conserved": is_conserved(), "radius": last_radius}


# ----------------------------------------------------------------- internal --

func _collect(id: int) -> Dictionary:
	# The ONE exit of a record: erased first, so a repeated or reentrant call
	# finds nothing and collects nothing.
	var record: Dictionary = _records[id]
	_records.erase(id)
	var area := StringName(record.area)
	if _order.has(area):
		(_order[area] as Array).erase(id)
		if (_order[area] as Array).is_empty():
			_order.erase(area)
	var coins := int(record.coins)
	_pending -= coins
	collected_coins += coins
	collections += 1
	return {"id": id, "drop": int(record.drop), "coins": coins}


func _nearest(area: StringName, point: Vector3, radius: float, ground_only: bool, same_floor: bool) -> int:
	# Bounded scan of ONE area's records (<= MAX_RECORDS_PER_AREA, creation
	# order = ascending ids, so a tie keeps the lower id). `same_floor`: only
	# records within MAX_PICKUP_HEIGHT of the point.
	var best := 0
	var best_sq := radius * radius if is_finite(radius) else INF
	for id: int in area_ids(area):
		var record: Dictionary = _records[id]
		if ground_only and int(record.state) != State.GROUND:
			continue
		var home: Vector3 = record.home
		if same_floor and absf(home.y - point.y) > MAX_PICKUP_HEIGHT:
			continue
		var flat := _flat_sq(home, point)
		if flat < best_sq or (best == 0 and flat <= best_sq):
			best = id
			best_sq = flat
	return best


static func _flat_sq(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length_squared()
