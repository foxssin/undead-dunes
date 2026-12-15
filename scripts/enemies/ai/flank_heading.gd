extends RefCounted

# ---------------------------------------------------------------------------
# FlankHeading: the RUN-OWNED shared context of the CISTERN SCARAB FLANKER
# role (charge tracking, docs/ARCHITECTURE.md "Charge tracking", Cistern Scarab flanker). Pure
# model: no node type, no physics query, no RNG, no autoload; preloaded by
# path. ONE instance per CisternChallenge (the run's encounter), updated ONCE
# per active arena step (CisternChallenge.advance, PLAYING frames in the
# Cistern only), read by every role-bound Scarab (cheap per-actor steering,
# no all-pairs or pathfinding work).
#
# PLAYER MOVEMENT HEADING (never the displacement)
#   update(delta, intent, look) reads the player's DELIBERATE movement intent
#   (Player.movement_intent(): this step's move input x walk speed, or the
#   Sand Step direction while dashing) and look direction
#   (Player.look_direction()). Knockback, collision displacement, travel and
#   teleports are never inputs, so they can never become a heading.
#     |intent| >= min_heading_speed  the heading ROTATES towards the intent
#                 by 1 - exp(-dt / smoothing) of the signed angle (a slight
#                 jitter moves it slightly; an abrupt 180 deg turn rotates
#                 through the side in ~smoothing seconds, never a jump)
#     slower     the last heading is RETAINED for retain seconds of still
#                 time, then rotates towards the look direction the same way
#     nothing usable (no intent, no look): unchanged (safe finite fallback).
#
# SIDE COORDINATION (user-authorized extension; tuning in FlankRole)
#   Instead of a blind bind-order alternation it keeps a shared, bounded
#   picture of where the role-bound Scarabs REALLY are, so a crowd does not
#   pile onto one flank.
#   REGISTRY  register(actor, actor_position, player_position) is called by a
#             role-bound Scarab ONCE, in its _ready (the SpawnDirector has
#             already placed it, so its real bearing is known). It returns a
#             stable serial (the source identity for the actor's whole life;
#             entries are never rebuilt per snapshot) and the chosen side.
#             Weak references only; at most MAX_ROLES (240, the shipped live
#             cap) entries. A full registry prunes stale entries once and
#             otherwise REFUSES (the actor keeps a tie-break side, serial 0,
#             counted in registry_refusals): never an unbounded list.
#             release(serial) on death / tree exit; reset() on area exit, run
#             result and teardown; dead / freed / queued / exited actors are
#             also pruned by the pass (their flank_sample() is empty).
#   LOADS     every registered body counts ONCE per side (+1 / -1):
#               OCCUPANT     within occupancy_radius (8 m) of the player and
#                            |bearing| >= occupancy_min_bearing_degrees (45):
#                            counted on the side it ACTUALLY stands on
#                            (sign of its bearing). Grounded bodies count
#                            even when stationary (crowd rest, physics off).
#               RESERVATION  everything else (incoming, far, front cone):
#                            counted on its CHOSEN side.
#   CHOICE    a new body (register) that is not already an occupant takes
#             the LESS loaded side when the loads differ by at least
#             imbalance_threshold (2) bodies; otherwise the stable tie-break
#             alternation next_side() (+1, -1, ... ; a counter, no RNG). The
#             choice is added to the loads IMMEDIATELY, so a whole new batch
#             spawned in one frame balances instead of all taking the side
#             that was empty when the batch began. A new body that already
#             is an occupant simply keeps the side it stands on.
#   PASS      coordinate(delta, player_position): ONE bounded pass per active
#             Cistern frame over <= MAX_ROLES entries (each entry asked once
#             through its own flank_sample(): position + committed flag);
#             the loads are rebuilt from scratch, then FRONT approaches
#             (|bearing| < 90 deg, not an occupant, not committed to a bite)
#             whose side is at least side_hold_seconds (1 active s) old are
#             re-evaluated at most every side_reevaluate_seconds (0.5 active
#             s): with their OWN contribution excluded, they switch only on a
#             clear imbalance (own side >= other side + imbalance_threshold);
#             a near balance KEEPS the side (no re-roll). Each switch updates
#             the loads at once, so a re-evaluated group splits instead of
#             turning together, and the hysteresis band (a switch back would
#             need the loads to move by twice the threshold) prevents
#             frame-by-frame or hold-by-hold oscillation. Committed bites and
#             bodies already beside / behind the player NEVER change side
#             here (no mass U-turn). O(1) per actor; no actor scans the
#             others, no terrain ray, no all-pairs, no pathfinding.
#   CLOCKS    hold / re-evaluation clocks advance ONLY inside the pass, i.e.
#             only on active PLAYING Cistern frames: pause, travel, result
#             and the secured finale never age a side or admit a decision.
#   Actors read their side with side_of(serial, fallback) (O(1)) and report
#   their own deliberate heading-turn re-decision with override_side().
#
# ROUTE (static, per actor; see FlankRole for the numbers)
#   bearing  = signed flat angle from the heading to (actor - player) in the
#              ChargeTracking.signed_turn sense (0 = in front, +-PI = behind).
#   REAR     |bearing| >= PI - rear_sector: close DIRECTLY towards the player
#            (the real bite starts at its own range; nothing parks 2.5 m away).
#   BEHIND   |bearing| >= PI / 2: the rear point (rear_distance behind).
#   FRONT    otherwise: a waypoint that walks around the player on `side`:
#            bearing advanced by at most lateral_step towards
#            side x lateral_bearing, at radius max(lateral_radius,
#            distance - lateral_radius) (outside bite range while flanking).
# ---------------------------------------------------------------------------

const EPSILON := 0.000001
const MODE_DIRECT := 0
const MODE_LATERAL := 1
const MODE_REAR_POINT := 2
const MODE_REAR_CLOSE := 3
# SIDE COORDINATION hard bound: the shipped live cap
# (DirectorRules.SHIPPED_MAX_LIVE_ENEMIES, mirrored here to keep this model free
# of global classes). Normal role-bound actors can never exceed it.
const MAX_ROLES := 240


# One registered role-bound actor (SIDE COORDINATION). Plain data.
class Entry extends RefCounted:
	var serial: int = 0
	var ref: WeakRef = null
	var instance_id: int = 0
	# The chosen side (+1 / -1): the route side the actor follows.
	var side: float = 1.0
	# Active seconds since the side was chosen / since the last evaluation.
	var hold: float = 0.0
	var since_eval: float = 0.0
	# Where the entry is counted in the current loads (0 = not counted) and
	# whether as an occupant (actual side) or as a reservation (chosen side).
	var counted: float = 0.0
	var counted_occupant: bool = false
	# Last classification (register or the latest pass).
	var occupant: bool = false
	var committed: bool = false
	var bearing: float = 0.0
	var distance: float = INF
	var switches: int = 0


var heading := Vector3.FORWARD
var still_time: float = 0.0
var updates: int = 0
var moving_updates: int = 0
var look_blends: int = 0
var _sides_given: int = 0
var tuning: Resource = null
# SIDE COORDINATION state (see the header).
var _entries: Dictionary = {}
var _next_serial: int = 0
# Index 0 = the +1 side, index 1 = the -1 side.
var _occupants := PackedInt32Array([0, 0])
var _reserved := PackedInt32Array([0, 0])
# Diagnostics (tests, inspector; gameplay never reads them).
var registrations: int = 0
var registry_refusals: int = 0
var releases: int = 0
var pruned: int = 0
var resets: int = 0
var passes: int = 0
var evaluations: int = 0
var coordinated_switches: int = 0
var imbalance_choices: int = 0
var tie_choices: int = 0
var occupant_claims: int = 0
var overrides: int = 0
var max_registered: int = 0
var last_pass_entries: int = 0


func _init(role_tuning: Resource = null) -> void:
	tuning = role_tuning


static func flat_unit(direction: Vector3, fallback: Vector3) -> Vector3:
	var flat := Vector3(direction.x, 0.0, direction.z)
	if not flat.is_finite() or flat.length_squared() <= EPSILON:
		var safe := Vector3(fallback.x, 0.0, fallback.z)
		return safe.normalized() if safe.is_finite() and safe.length_squared() > EPSILON else Vector3.FORWARD
	return flat.normalized()


static func signed_angle(from: Vector3, to: Vector3) -> float:
	# The ChargeTracking.signed_turn sense: rotating `from` by the result around
	# +Y (Vector3.rotated) gives `to`.
	var a := Vector3(from.x, 0.0, from.z)
	var b := Vector3(to.x, 0.0, to.z)
	if not a.is_finite() or not b.is_finite() or a.length_squared() <= EPSILON or b.length_squared() <= EPSILON:
		return 0.0
	return atan2(a.z * b.x - a.x * b.z, a.dot(b))


func _number(property: StringName, fallback: float) -> float:
	if tuning == null:
		return fallback
	var value: Variant = tuning.get(property)
	return float(value) if (value is float or value is int) else fallback


func update(delta: float, intent: Vector3, look: Vector3) -> void:
	# See PLAYER MOVEMENT HEADING. Once per active arena step.
	if not is_finite(delta) or delta <= 0.0:
		return
	updates += 1
	var smoothing := maxf(_number(&"heading_smoothing_seconds", 0.25), 0.01)
	var alpha := 1.0 - exp(-delta / smoothing)
	var flat_intent := Vector3(intent.x, 0.0, intent.z)
	if flat_intent.is_finite() and flat_intent.length() >= _number(&"min_heading_speed", 0.2):
		still_time = 0.0
		moving_updates += 1
		heading = _rotate_towards(heading, flat_intent, alpha)
		return
	still_time += delta
	if still_time < _number(&"heading_retain_seconds", 1.0):
		return
	var flat_look := Vector3(look.x, 0.0, look.z)
	if flat_look.is_finite() and flat_look.length_squared() > EPSILON:
		look_blends += 1
		heading = _rotate_towards(heading, flat_look, alpha)


static func _rotate_towards(current: Vector3, wanted: Vector3, alpha: float) -> Vector3:
	var base := flat_unit(current, Vector3.FORWARD)
	var angle := signed_angle(base, wanted)
	return flat_unit(base.rotated(Vector3.UP, angle * clampf(alpha, 0.0, 1.0)), base)


func next_side() -> float:
	# The stable TIE-BREAK alternation of SIDE COORDINATION: +1, -1, +1, ...
	# (a counter, never an RNG stream). Only a choice without a clear
	# imbalance consumes it.
	_sides_given += 1
	return 1.0 if _sides_given % 2 == 1 else -1.0


# ------------------------------------------------------ side coordination --

static func _side_index(side: float) -> int:
	return 0 if side >= 0.0 else 1


func load_of(side: float) -> int:
	# Occupants + reservations currently counted on `side` (+1 / -1).
	var index := _side_index(side)
	return _occupants[index] + _reserved[index]


func occupants_of(side: float) -> int:
	return _occupants[_side_index(side)]


func reserved_of(side: float) -> int:
	return _reserved[_side_index(side)]


func registered_count() -> int:
	return _entries.size()


func is_registered(serial: int) -> bool:
	return _entries.has(serial)


func _threshold() -> int:
	return maxi(1, roundi(_number(&"imbalance_threshold", 2.0)))


func _classify(entry: Entry, actor_position: Vector3, player_position: Vector3, radius: float,
		min_bearing: float) -> void:
	# OCCUPANT or not (see LOADS), from the body's REAL position this pass.
	if not actor_position.is_finite() or not player_position.is_finite():
		entry.occupant = false
		entry.bearing = 0.0
		entry.distance = INF
		return
	var offset := Vector3(actor_position.x - player_position.x, 0.0, actor_position.z - player_position.z)
	entry.distance = offset.length()
	entry.bearing = signed_angle(heading, offset) if entry.distance > EPSILON else PI
	entry.occupant = entry.distance <= radius and absf(entry.bearing) >= min_bearing


func _count(entry: Entry) -> void:
	# Adds the entry ONCE to the loads (actual side or chosen side).
	_uncount(entry)
	if entry.occupant:
		entry.counted = 1.0 if entry.bearing >= 0.0 else -1.0
		entry.counted_occupant = true
		_occupants[_side_index(entry.counted)] += 1
	else:
		entry.counted = entry.side
		entry.counted_occupant = false
		_reserved[_side_index(entry.counted)] += 1


func _uncount(entry: Entry) -> void:
	if entry.counted == 0.0:
		return
	var index := _side_index(entry.counted)
	if entry.counted_occupant:
		_occupants[index] = maxi(0, _occupants[index] - 1)
	else:
		_reserved[index] = maxi(0, _reserved[index] - 1)
	entry.counted = 0.0
	entry.counted_occupant = false


func _choose_side() -> float:
	# CHOICE (see the header) against the CURRENT loads.
	var plus := load_of(1.0)
	var minus := load_of(-1.0)
	var threshold := _threshold()
	if plus - minus >= threshold:
		imbalance_choices += 1
		return -1.0
	if minus - plus >= threshold:
		imbalance_choices += 1
		return 1.0
	tie_choices += 1
	return next_side()


static func _sample(entry: Entry) -> Array:
	# The actor's own report [position, committed] through its weak reference;
	# empty when the actor is gone, dead, queued for deletion or out of the
	# tree (then the entry is pruned).
	var actor: Object = entry.ref.get_ref() if entry.ref != null else null
	if actor == null or not is_instance_valid(actor) or actor.get_instance_id() != entry.instance_id \
			or not actor.has_method(&"flank_sample"):
		return []
	var sample: Variant = actor.call(&"flank_sample")
	if not (sample is Array) or (sample as Array).size() < 2 or not ((sample as Array)[0] is Vector3):
		return []
	return sample as Array


func register(actor: Object, actor_position: Vector3, player_position: Vector3) -> Dictionary:
	# REGISTRY + CHOICE (see the header). {"serial": int (0 = refused), "side"}.
	if actor == null or not is_instance_valid(actor):
		registry_refusals += 1
		return {"serial": 0, "side": next_side()}
	if _entries.size() >= MAX_ROLES:
		_prune_stale()
	if _entries.size() >= MAX_ROLES:
		registry_refusals += 1
		return {"serial": 0, "side": next_side()}
	_next_serial += 1
	var entry := Entry.new()
	entry.serial = _next_serial
	entry.ref = weakref(actor)
	entry.instance_id = actor.get_instance_id()
	_classify(entry, actor_position, player_position, _number(&"occupancy_radius", 8.0),
		deg_to_rad(_number(&"occupancy_min_bearing_degrees", 45.0)))
	if entry.occupant:
		# Already beside / behind the player: it keeps the side it stands on.
		entry.side = 1.0 if entry.bearing >= 0.0 else -1.0
		occupant_claims += 1
	else:
		entry.side = _choose_side()
	# Counted at once: the next registration of the same frame sees it.
	_count(entry)
	_entries[entry.serial] = entry
	registrations += 1
	max_registered = maxi(max_registered, _entries.size())
	return {"serial": entry.serial, "side": entry.side}


func side_of(serial: int, fallback: float) -> float:
	# O(1) read of an actor's coordinated side (fallback when not registered).
	var entry: Entry = _entries.get(serial, null)
	return entry.side if entry != null else fallback


func override_side(serial: int, side: float) -> bool:
	# The actor's OWN deliberate re-decision (the heading-turn rule in
	# ScarabEnemy._update_flank_side): the registry follows it, the hold
	# restarts and the loads are corrected at once.
	var entry: Entry = _entries.get(serial, null)
	if entry == null or not is_finite(side) or side == 0.0:
		return false
	var wanted := 1.0 if side > 0.0 else -1.0
	if wanted == entry.side:
		return false
	entry.side = wanted
	entry.hold = 0.0
	entry.since_eval = 0.0
	if entry.counted != 0.0 and not entry.counted_occupant:
		_count(entry)
	overrides += 1
	return true


func release(serial: int) -> bool:
	# Death / tree exit: the entry and its contribution leave at once.
	var entry: Entry = _entries.get(serial, null)
	if entry == null:
		return false
	_uncount(entry)
	_entries.erase(serial)
	releases += 1
	return true


func reset() -> void:
	# Area exit, run result, teardown: no registration survives. The heading
	# and the tie-break counter are run state and stay.
	_entries.clear()
	_occupants = PackedInt32Array([0, 0])
	_reserved = PackedInt32Array([0, 0])
	resets += 1


func _prune_stale() -> void:
	# Bounded (<= MAX_ROLES samples): drops entries whose actor is gone.
	var stale: Array[int] = []
	for serial: int in _entries:
		if _sample(_entries[serial]).is_empty():
			stale.append(serial)
	for serial in stale:
		_uncount(_entries[serial])
		_entries.erase(serial)
		pruned += 1


func coordinate(delta: float, player_position: Vector3) -> void:
	# PASS (see the header): ONE call per active Cistern frame.
	if not is_finite(delta) or delta <= 0.0 or not player_position.is_finite():
		return
	passes += 1
	var radius := _number(&"occupancy_radius", 8.0)
	var min_bearing := deg_to_rad(_number(&"occupancy_min_bearing_degrees", 45.0))
	var hold := _number(&"side_hold_seconds", 1.0)
	var period := _number(&"side_reevaluate_seconds", 0.5)
	var threshold := _threshold()
	_occupants = PackedInt32Array([0, 0])
	_reserved = PackedInt32Array([0, 0])
	var stale: Array[int] = []
	var visited := 0
	# 1. Sample and count every live entry once (rebuilt from scratch).
	for serial: int in _entries:
		var entry: Entry = _entries[serial]
		entry.counted = 0.0
		entry.counted_occupant = false
		if visited >= MAX_ROLES:
			# Unreachable (register refuses beyond MAX_ROLES); a hard bound.
			continue
		visited += 1
		var sample := _sample(entry)
		if sample.is_empty():
			stale.append(serial)
			continue
		var at: Vector3 = sample[0]
		_classify(entry, at, player_position, radius, min_bearing)
		entry.committed = bool(sample[1])
		entry.hold += delta
		entry.since_eval += delta
		_count(entry)
	for serial in stale:
		_entries.erase(serial)
		pruned += 1
	last_pass_entries = visited
	# 2. Re-evaluate due FRONT approaches, one by one with immediate loads.
	for serial: int in _entries:
		var entry: Entry = _entries[serial]
		if entry.counted == 0.0 or entry.occupant or entry.committed:
			continue
		if absf(entry.bearing) >= PI * 0.5:
			continue
		if entry.hold < hold or entry.since_eval < period:
			continue
		entry.since_eval = 0.0
		evaluations += 1
		_uncount(entry)
		if load_of(entry.side) - load_of(-entry.side) >= threshold:
			entry.side = -entry.side
			entry.hold = 0.0
			entry.switches += 1
			coordinated_switches += 1
		_count(entry)


func coordination_snapshot() -> Dictionary:
	# Diagnostics (tests, inspector; a new dictionary per call).
	return {"registered": _entries.size(), "occupants_plus": _occupants[0], "occupants_minus": _occupants[1],
		"reserved_plus": _reserved[0], "reserved_minus": _reserved[1], "load_plus": load_of(1.0),
		"load_minus": load_of(-1.0), "registrations": registrations, "registry_refusals": registry_refusals,
		"releases": releases, "pruned": pruned, "resets": resets, "passes": passes, "evaluations": evaluations,
		"coordinated_switches": coordinated_switches, "imbalance_choices": imbalance_choices,
		"tie_choices": tie_choices, "occupant_claims": occupant_claims, "overrides": overrides,
		"max_registered": max_registered, "last_pass_entries": last_pass_entries, "max_roles": MAX_ROLES}


static func bearing_of(player_position: Vector3, actor_position: Vector3, player_heading: Vector3) -> float:
	return signed_angle(player_heading, actor_position - player_position)


static func route_mode(bearing: float, rear_sector: float) -> int:
	# See ROUTE.
	var magnitude := absf(bearing)
	if magnitude >= PI - rear_sector:
		return MODE_REAR_CLOSE
	if magnitude >= PI * 0.5:
		return MODE_REAR_POINT
	return MODE_LATERAL


static func route_target(player_position: Vector3, actor_position: Vector3, player_heading: Vector3, side: float,
		role: Resource) -> Dictionary:
	# The waypoint of ONE actor this step (see ROUTE). {"mode", "target", "bearing"}.
	var h := flat_unit(player_heading, Vector3.FORWARD)
	var offset := Vector3(actor_position.x - player_position.x, 0.0, actor_position.z - player_position.z)
	var distance := offset.length()
	var bearing := signed_angle(h, offset) if distance > EPSILON else PI
	var rear_sector := deg_to_rad(float(role.get(&"rear_sector_degrees"))) if role != null else deg_to_rad(60.0)
	var mode := route_mode(bearing, rear_sector)
	var flat_player := Vector3(player_position.x, actor_position.y, player_position.z)
	if mode == MODE_REAR_CLOSE:
		return {"mode": mode, "target": flat_player, "bearing": bearing}
	if mode == MODE_REAR_POINT:
		var rear := float(role.get(&"rear_distance")) if role != null else 2.5
		return {"mode": mode, "target": flat_player - h * rear, "bearing": bearing}
	var s := 1.0 if side >= 0.0 else -1.0
	var goal := s * deg_to_rad(float(role.get(&"lateral_bearing_degrees")) if role != null else 110.0)
	var step := deg_to_rad(float(role.get(&"lateral_step_degrees")) if role != null else 60.0)
	# Remaining angle travelling in the side's sense (always the side's way round).
	var remaining := fposmod(s * (goal - bearing), TAU)
	var target_bearing := bearing + s * minf(step, remaining)
	var lateral := float(role.get(&"lateral_radius")) if role != null else 2.5
	var radius := maxf(lateral, distance - lateral)
	return {"mode": mode, "target": flat_player + h.rotated(Vector3.UP, target_bearing) * radius, "bearing": bearing}


func snapshot() -> Dictionary:
	return {"heading": heading, "still_time": still_time, "updates": updates, "moving_updates": moving_updates,
		"look_blends": look_blends, "sides_given": _sides_given}
