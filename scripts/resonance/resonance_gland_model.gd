class_name ResonanceGlandModel
extends RefCounted

# ---------------------------------------------------------------------------
# ResonanceGlandModel: the pure, run-owned LEDGER of the Resonance Gland, a
# rare world drop that temporarily widens the Mutation Shard collection
# radius and pulls usable ground Cures and other ground glands to the player
# (see RESONANCE PULL). No nodes, audio, HUD or visuals: ResonanceGlandController turns it
# into pixel quads, a sound, the HUD line and the player tint, and advances it
# only from PLAYING frames (pause, every choice, travel, the SECURED finale
# phase and the result freeze it).
#
# OWN ECONOMY (independent of the Cure economy by construction)
#   rng        its OWN RandomNumberGenerator. Its seed is derived from the
#              run's loot seed (derive_seed: a salted string hash), so a fixed
#              loot seed reproduces every gland roll, while the Cure's
#              loot_rng is never read, advanced or reseeded here: enabling the
#              gland cannot change a single Cure outcome. A loot seed of 0
#              randomizes BOTH streams independently.
#   chance     the SAME unscaled base chance an ordinary Cure roll uses
#              (Enemy.get_cure_drop_chance()), rolled INDEPENDENTLY: never the
#              Cure roll's result, never an XP/difficulty/elite multiplier.
#   gates      own cooldown and own ground cap. Cure pouch fullness, the Cure
#              cooldown and the Cure caps never matter here, and nothing here
#              suppresses or replaces a Cure (separate ledgers, separate nodes)
#
# DECISION FOR ONE ORDINARY KILL (try_drop), in this order
#   closed ledger (result)  -> REFUSED (nothing counted, no roll)
#   chance <= 0 / not finite -> NO_CHANCE (nothing counted, no roll)
#   bad point                -> REFUSED (nothing counted, no roll)
#   otherwise one OPPORTUNITY, then the first closed gate is counted:
#     spawn cooldown running -> COOLDOWN
#     MAX_GROUND on the floor (all areas together) -> CAP
#   all gates open           -> ONE rng.randf() roll (rolls); roll < chance
#                               creates the gland (SUCCESS), else MISSED.
#   Gates are checked BEFORE rolling, so a suppressed kill consumes no random
#   number (like CureEconomyModel). The cooldown (SPAWN_COOLDOWN active
#   seconds, ready at run start) starts only when a gland really exists.
#   Same base chance does NOT mean the same realized count as Cures: each
#   stream has its own gates (Cure: pouch, cooldown, caps; gland: its own
#   cooldown and cap) and its own random sequence.
#
# TIMERS (advance(delta), PLAYING frames only; invalid deltas are ignored)
#   buff_remaining   active Resonance: 0 = inactive. A pickup REFRESHES it to
#                    BUFF_SECONDS (never adds, never stacks the radius). It
#                    counts down and expires exactly at 0.
#   ground ages      every ground gland ages in every PLAYING frame, in every
#                    area (like ground Cures), and expires at GROUND_LIFETIME
#   cooldown         counts down to 0 (ready)
#   Order inside one frame: advance() (buff tick, ground expiry, cooldown),
#   then the controller's pull step (pull(), only for the ACTIVE share of
#   the step, see RESONANCE PULL), then collect_near() (pickup refreshes).
#   So the frame in which the buff reaches 0 uses the base radius, an
#   expired gland is gone before it could be pulled or taken (expiry wins),
#   and a pickup in the same frame starts a fresh full buff.
#
# AREAS
#   A gland belongs to the area it fell in. Only collect_near(<current area>)
#   can take it and only pull(<current area>) can move it; glands of other
#   areas keep ageing and counting toward the cap, are never collected,
#   moved, shown or carried, and expire on their own.
#
# RADIUS
#   collection_radius() is BASE_RADIUS (MutationShardModel.PICKUP_RADIUS,
#   1.75 m) or BUFF_RADIUS (7.0 m) while active. It is plain data handed to
#   the shard model per step by the caller; it only decides which ground
#   shards START flying, so expiry never interrupts a shard flight or owed
#   XP, and the gland never grants XP itself.
#
# RESONANCE PULL (Resonance item pull of ground glands and Cures)
#   While the buff is active the SAME BUFF_RADIUS also pulls physical items
#   of the current area to the player: other ground glands (here, pull())
#   and usable ground Cures (CureController.advance_resonance_pull, which
#   owns the pouch question). ResonanceGlandController.advance() is the ONE
#   driver: it pulls with only the ACTIVE share of its step, min(delta,
#   buff time left before the tick), capped at PULL_MAX_STEP. Pulling never
#   grants anything and never draws a random number:
#     gland  a record gains `flying` = true and moves; it is still taken
#            ONLY by collect_near() (PICKUP_REACH around the feet), i.e. at
#            its actual arrival, which refreshes the buff like any pickup
#     Cure   the pickup node moves; it is still collected ONLY by the
#            physics-step CureController.collect_touching() overlap
#   Motion rule (shared, pull_point()): horizontal only, at most PULL_SPEED
#   x step towards the feet, stopping exactly at the feet (no overshoot);
#   the item keeps its own floor height and the caller clamps the point into
#   the area bounds, so wherever a flight stops is a legal ground position.
#   is_within_pull() is inclusive (exactly 7.0 m starts a flight).
#   Landing (land_flights()): buff expiry, travel to another area, SECURED
#   and the result stop every flight where it is; age and lifetime continue
#   unchanged and the ordinary pickup rules apply again.
#   PULL_SPEED 18 m/s: BUFF_RADIUS is covered in ~0.39 s (Mutation Shards
#   use ATTRACT_SECONDS 0.28 s), about 0.3 m per frame at 60 fps (visible, no
#   teleport), and 1.5x the fastest walk (Player.movement_speed 8 m/s x
#   MAX_WALK_MULTIPLIER 1.5 = 12 m/s), so a pulled item always catches up.
#   PULL_MAX_STEP reuses MutationShardModel.MAX_STEP: a long hitch moves an
#   item at most 4.5 m in one step.
# ---------------------------------------------------------------------------

const BUFF_SECONDS := 30.0
const BASE_RADIUS := MutationShardModel.PICKUP_RADIUS
const BUFF_RADIUS := 7.0
# Horizontal pickup reach of a ground gland around the player's feet: the
# Cure trigger footprint (cure_pickup.gd TRIGGER_RADIUS 0.75 m).
const PICKUP_REACH := 0.75
const SPAWN_COOLDOWN := 30.0
const MAX_GROUND := 2
const GROUND_LIFETIME := 20.0
# Expiry warning like every ground pickup (cure_pickup.gd BLINK_SECONDS).
const BLINK_SECONDS := 4.0
const SEED_SALT := "resonance_gland"
# RESONANCE PULL motion (see the header).
const PULL_SPEED := 18.0
const PULL_MAX_STEP := MutationShardModel.MAX_STEP

const DROP_NO_CHANCE := &"no_chance"
const DROP_REFUSED := &"refused"
const DROP_COOLDOWN := &"cooldown"
const DROP_CAP := &"cap"
const DROP_MISSED := &"missed"
const DROP_SUCCESS := &"success"

var rng := RandomNumberGenerator.new()
var seed_value: int = 0
var cooldown_remaining: float = 0.0
var buff_remaining: float = 0.0
var closed := false
# The record id created by the last successful try_drop (0 otherwise).
var last_drop_id: int = 0

# Statistics (validation and the debug inspector; never read by gameplay).
var opportunities: int = 0
var rolls: int = 0
var drops: int = 0
var suppressed_cooldown: int = 0
var suppressed_cap: int = 0
var refused: int = 0
var pickups: int = 0
var refreshes: int = 0
var activations: int = 0
var buff_expirations: int = 0
var ground_expired: int = 0
var ignored_deltas: int = 0
# Buffs granted by a reward (grant_buff), not by a ground gland.
var reward_grants: int = 0
# RESONANCE PULL: flights started / landed without a pickup, and glands taken
# by collect_near() while they were flying.
var flight_starts: int = 0
var flight_stops: int = 0
var pulled_pickups: int = 0

var _next_id: int = 1
# Ground glands in creation order: {id, area, pos, age, flying}.
var _records: Array[Dictionary] = []


static func derive_seed(loot_seed: int) -> int:
	# A separate, deterministic stream from the run's loot seed (0 = random).
	if loot_seed == 0:
		return 0
	var mixed := hash("%s:%d" % [SEED_SALT, loot_seed])
	return mixed if mixed != 0 else 1


func _init(seed_input: int = 0) -> void:
	seed_value = seed_input
	if seed_input != 0:
		rng.seed = seed_input
	else:
		rng.randomize()
		seed_value = int(rng.seed)


# ------------------------------------------------------------------ queries --

func is_active() -> bool:
	return buff_remaining > 0.0


func collection_radius() -> float:
	return BUFF_RADIUS if buff_remaining > 0.0 and not closed else BASE_RADIUS


func remaining_seconds() -> float:
	return maxf(0.0, buff_remaining)


func ground_count() -> int:
	return _records.size()


func area_count(area: StringName) -> int:
	var count := 0
	for record: Dictionary in _records:
		if StringName(record.area) == area:
			count += 1
	return count


func records() -> Array[Dictionary]:
	# Read-only use (the controller draws from it; at most MAX_GROUND).
	return _records


func get_record(id: int) -> Dictionary:
	for record: Dictionary in _records:
		if int(record.id) == id:
			return record
	return {}


func is_cooldown_ready() -> bool:
	return cooldown_remaining <= 0.0


static func is_valid_delta(delta: float) -> bool:
	# One PLAYING step is valid when finite and not negative (0 is a valid,
	# timeless step). The single definition shared by advance() and
	# ResonanceGlandController.advance(), which rejects the WHOLE step.
	return is_finite(delta) and delta >= 0.0


static func is_within_pull(point: Vector3, feet: Vector3, radius: float) -> bool:
	# RESONANCE PULL range: horizontal distance <= radius (inclusive), the
	# same convention as the shard proximity query. Invalid input is never in
	# range.
	if not point.is_finite() or not feet.is_finite() or not is_finite(radius) or radius <= 0.0:
		return false
	return Vector2(point.x - feet.x, point.z - feet.z).length_squared() <= radius * radius


static func pull_point(from: Vector3, feet: Vector3, step: float) -> Vector3:
	# One RESONANCE PULL step (the shared motion rule): at most PULL_SPEED x
	# min(step, PULL_MAX_STEP) horizontally towards the feet, stopping exactly
	# at the feet instead of overshooting. The height stays from.y (the item's
	# own floor). Invalid input returns `from` unchanged.
	if not from.is_finite() or not feet.is_finite() or not is_valid_delta(step):
		return from
	var offset := Vector2(feet.x - from.x, feet.z - from.z)
	var distance := offset.length()
	var travel := PULL_SPEED * minf(step, PULL_MAX_STEP)
	if distance <= travel:
		return Vector3(feet.x, from.y, feet.z)
	var moved := offset * (travel / distance)
	return Vector3(from.x + moved.x, from.y, from.z + moved.y)


func flying_count() -> int:
	var count := 0
	for record: Dictionary in _records:
		if bool(record.get("flying", false)):
			count += 1
	return count


# -------------------------------------------------------------------- drops --

func try_drop(chance: float, area: StringName, point: Vector3) -> StringName:
	# One ORDINARY genuine kill (see DECISION). On SUCCESS last_drop_id holds
	# the new gland's id.
	last_drop_id = 0
	if closed:
		return DROP_REFUSED
	if not is_finite(chance) or chance <= 0.0:
		return DROP_NO_CHANCE
	if not point.is_finite():
		refused += 1
		return DROP_REFUSED
	opportunities += 1
	if cooldown_remaining > 0.0:
		suppressed_cooldown += 1
		return DROP_COOLDOWN
	if _records.size() >= MAX_GROUND:
		suppressed_cap += 1
		return DROP_CAP
	rolls += 1
	if rng.randf() >= minf(chance, 1.0):
		return DROP_MISSED
	var id := _next_id
	_next_id += 1
	_records.append({"id": id, "area": area, "pos": point, "age": 0.0, "flying": false})
	drops += 1
	# The cooldown starts now that a gland really exists.
	cooldown_remaining = SPAWN_COOLDOWN
	last_drop_id = id
	return DROP_SUCCESS


# ---------------------------------------------------------------- advancing --

func advance(delta: float) -> Dictionary:
	# One PLAYING frame (see TIMERS). Returns {"buff_expired": bool,
	# "expired": Array[int] of ground gland ids that rotted away}.
	var result := {"buff_expired": false, "expired": []}
	if closed:
		return result
	if not is_valid_delta(delta):
		note_ignored_delta()
		return result
	if buff_remaining > 0.0:
		buff_remaining = maxf(0.0, buff_remaining - delta)
		if buff_remaining <= 0.0:
			buff_remaining = 0.0
			buff_expirations += 1
			result.buff_expired = true
	if not _records.is_empty():
		var still: Array[Dictionary] = []
		for record: Dictionary in _records:
			record.age = float(record.age) + delta
			if float(record.age) >= GROUND_LIFETIME:
				ground_expired += 1
				(result.expired as Array).append(int(record.id))
			else:
				still.append(record)
		_records = still
	if cooldown_remaining > 0.0:
		cooldown_remaining = maxf(0.0, cooldown_remaining - delta)
	return result


func note_ignored_delta() -> void:
	# Diagnostics only: one rejected step (advance() here, or a whole
	# controller step rejected before this ledger is touched). Counted once.
	ignored_deltas += 1


func collect_near(area: StringName, player_pos: Vector3) -> int:
	# Every ground gland of `area` within PICKUP_REACH (horizontal) of the
	# player's feet is taken: removed FIRST (so a repeated or reentrant call
	# finds nothing), then the buff is REFRESHED to BUFF_SECONDS once for this
	# call, however many glands were taken. Returns the number taken.
	if closed or not player_pos.is_finite() or _records.is_empty():
		return 0
	var reach_sq := PICKUP_REACH * PICKUP_REACH
	var taken := 0
	var pulled := 0
	var still: Array[Dictionary] = []
	for record: Dictionary in _records:
		var point: Vector3 = record.pos
		if StringName(record.area) == area \
				and Vector2(point.x - player_pos.x, point.z - player_pos.z).length_squared() <= reach_sq:
			taken += 1
			if bool(record.get("flying", false)):
				pulled += 1
		else:
			still.append(record)
	if taken == 0:
		return 0
	_records = still
	pickups += taken
	pulled_pickups += pulled
	if buff_remaining > 0.0:
		refreshes += 1
	else:
		activations += 1
	buff_remaining = BUFF_SECONDS
	return taken


func pull(area: StringName, feet: Vector3, radius: float, step: float, bounds: Rect2 = Rect2()) -> int:
	# One ACTIVE pull step (see RESONANCE PULL), called by the controller
	# between advance() and collect_near(). Ground glands of `area` within
	# `radius` (inclusive) start flying; every flying gland of `area` then
	# moves one pull_point() step towards the feet, clamped into `bounds`.
	# Nothing is taken here. Glands of other areas never move (a stale flight
	# there is landed defensively). Returns the number of glands moving.
	if closed or _records.is_empty() or not feet.is_finite() or not is_valid_delta(step):
		return 0
	var moving := 0
	for record: Dictionary in _records:
		var flying := bool(record.get("flying", false))
		if StringName(record.area) != area:
			if flying:
				record.flying = false
				flight_stops += 1
			continue
		var point: Vector3 = record.pos
		if not flying:
			if not is_within_pull(point, feet, radius):
				continue
			record.flying = true
			flight_starts += 1
		record.pos = AreaBounds.clamp_point(bounds, pull_point(point, feet, step))
		moving += 1
	return moving


func land_flights() -> int:
	# Every flying gland stops where it is now (buff expiry, area change,
	# SECURED, the result). Age, lifetime and position are untouched; the
	# ordinary proximity pickup applies again. Returns how many landed. Also
	# allowed on a closed ledger (clears transient state only).
	var landed := 0
	for record: Dictionary in _records:
		if bool(record.get("flying", false)):
			record.flying = false
			landed += 1
	flight_stops += landed
	return landed


func grant_buff() -> bool:
	# REWARD GRANT (Oasis pool: Resonant Water): the SAME buff a gland pickup
	# gives, refreshed to BUFF_SECONDS (never added, never stacked). It
	# touches no ground gland, no roll, no cooldown and no cap. Refused once
	# the ledger is closed. Counted separately from pickups.
	if closed:
		return false
	if buff_remaining > 0.0:
		refreshes += 1
	else:
		activations += 1
	reward_grants += 1
	buff_remaining = BUFF_SECONDS
	return true


func close() -> void:
	# RESULT: no further drop, pickup or timer step.
	closed = true


func snapshot() -> Dictionary:
	var ground: Array = []
	for record: Dictionary in _records:
		ground.append({"id": int(record.id), "area": record.area, "pos": record.pos, "age": float(record.age),
			"flying": bool(record.get("flying", false))})
	return {"active": is_active(), "remaining": remaining_seconds(), "radius": collection_radius(),
		"cooldown": cooldown_remaining, "ground": ground, "seed": seed_value, "opportunities": opportunities,
		"rolls": rolls, "drops": drops, "suppressed_cooldown": suppressed_cooldown, "suppressed_cap": suppressed_cap,
		"refused": refused, "pickups": pickups, "activations": activations, "refreshes": refreshes,
		"buff_expirations": buff_expirations, "ground_expired": ground_expired, "ignored_deltas": ignored_deltas,
		"reward_grants": reward_grants, "closed": closed, "flying": flying_count(), "flight_starts": flight_starts,
		"flight_stops": flight_stops, "pulled_pickups": pulled_pickups}
