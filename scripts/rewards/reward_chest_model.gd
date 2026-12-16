class_name RewardChestModel
extends RefCounted

# ---------------------------------------------------------------------------
# RewardChestModel: the pure, run-owned LEDGER of collectible reward chests.
#
# One instance per RewardChestController, i.e. per Arena/run. Restart and
# Title free it with the arena; area travel keeps it (same object). It holds
# no nodes, timers, physics or audio, so every rule is testable headlessly.
#
# THREE DISTINCT STEPS
#   completion   the PRODUCER's own fact (a genuine boss defeat, a verified
#                trial clear). Achievements, kills, milestones and unlocks are
#                recorded there and never here.
#   reservation  reserve(): the reward is validated, deep-copied and OWED by
#                one chest record, keyed by the producer's unique completion
#                key. A repeated key (duplicate defeat callback, replayed
#                completion, deferred signal) is refused.
#   opening      begin_open(): takes ONE bounded payout out of the chest's
#                owed reward BEFORE any effect is applied (see PAYOUT). A unit
#                that was handed out can never be handed out again; a unit
#                still owed can never be lost.
#
# STATES
#   PENDING  reserved, waiting for an accessible grounded placement
#   READY    placed in its area, closed or partly paid, waiting for interact
#   OPENED   everything paid; the controller prunes it after its animation
#
# REWARD SNAPSHOT (plain data, never shared between chests; reads are copies)
#   levels        bonus levels owed (RunState.grant_bonus_level)
#   cures         Cures owed in total (CureController.grant_reward_cure)
#   cure_sources  {CureEconomyModel source: count}; sums to `cures`; only the
#                 five known sources (unknown tags count as "normal", as in
#                 CureEconomyModel.normalize_source), so it stays bounded
#   cure_slot     RETIRED (shared progression): always false. A legacy request that
#                 still sets it has the flag DROPPED (counted in
#                 legacy_slots_dropped); a request whose only benefit was the
#                 slot is refused. No chest can grant a run Cure slot.
# One reservation may ask for at most MAX_RESERVATION_LEVELS levels and
# MAX_RESERVATION_CURES Cures (the shipped producers ask for 1 each). A
# request outside 0..max, a non-boolean slot flag or a request without any
# benefit is REFUSED (reserve() returns 0, nothing is accepted); nothing is
# ever clamped after acceptance.
#
# TRIAL CLAIM (docs/ARCHITECTURE.md "Shared progression"): a producer may attach
# "trial_claim": a KNOWN trial id (TRIAL_CLAIMS: the Cistern and the
# Catacombs). It carries NO amount. Like a boss Coin claim, a trial claim is a
# benefit of its own: a chest that owes only the claim (the Catacombs) is
# valid. It is kept beside the reward snapshot (record
# "trial_claims": [{"trial", "key"}] with the producer's own reservation
# key, so a merge into another chest keeps the authoritative identity) and
# handed out by the FIRST payout of that chest, removed from the record in
# the same step, before any effect. The controller then asks the run's
# ProgressRun (claim_trial_reward), which verifies the clear and the key and
# credits fixed amounts once. An unknown / non-StringName value REFUSES the
# reservation. A legacy "insight_eligible" flag is still type-checked but can
# never qualify a level (RunState INSIGHT_CHOICE_SOURCES is empty).
#
# OVERFLOW (bounded chests, exact counts)
#   At most MAX_LIVE_PER_AREA unopened chests exist per area and at most
#   MAX_AREAS areas hold records. A reservation in a full area is MERGED into
#   the oldest unopened chest of that area: levels, Cures per source and the
#   slot flag are ADDED exactly (integers, no clamp, no loss), so the number
#   of chests/nodes stays bounded while every accepted benefit stays owed.
#   Source tags survive a merge per Cure (a Saint's "insight" Cure merged into
#   a boss chest is still paid and counted as "insight").
#
# PAYOUT (bounded work per opening, no modal burst)
#   One opening pays at most PAYOUT_LEVELS bonus level(s), PAYOUT_CURES
#   Cure(s) (taken in CureEconomyModel.SOURCES order) and the slot if owed.
#   Every bundle a shipped producer reserves (Endless boss: 1 qualifying
#   level + 1 Cure; Timed finale: 1 Cure; Saint: 1 level + 1 Cure; Cistern:
#   slot + 1 level + 1 Cure) is paid by ONE opening. Only a
#   merged chest owes more: it stays READY with exactly the remainder and is
#   opened again by a later, separate interaction.
#
# KEYS: opened records are pruned; their keys stay in a ring of KEY_HISTORY
# entries for duplicate detection (producers dedupe first; defence in depth).
#
# LEVEL PROVENANCE (choice sources)
#   Each owed bonus level carries the provenance its PRODUCER declared at
#   reservation, explicitly (never inferred from "it is a chest"):
#     "level_source"      StringName (default DEFAULT_LEVEL_SOURCE)
#     "insight_eligible"  bool (default false; any non-bool value REFUSES the
#                         whole reservation)
#   They are kept beside the reward snapshot (record "level_provenance",
#   run-length FIFO {"source", "insight", "count"} summing to reward.levels),
#   so reward_of() is unchanged. A merge appends the new levels' provenance
#   exactly; begin_open() pops the paid level's provenance into the payout
#   ("level_provenance"), and the controller forwards it to
#   RunState.grant_bonus_level(source, insight_eligible). RunState accepts the
#   Insight flag only for its own INSIGHT_CHOICE_SOURCES (fail closed).
#
# BOSS COIN CLAIM (docs/ARCHITECTURE.md "Coin rewards"): a scheduled boss
# producer (generic / Survive 15 midboss, the Endless hunter, both secured
# finales) may attach "boss_coins": the int event token of that boss kill,
# passed ONLY when the run holds a currency-eligible boss entitlement for it.
# It carries NO amount. It is kept beside the reward snapshot (record
# "coin_claims": [{"token", "key"}] with the producer's own reservation key,
# so a merge into another chest keeps every original claim identity and
# token) and handed out by the FIRST payout of that chest, removed from the
# record in the same step, before any effect. The controller then asks the
# run (ProgressRun.claim_boss_coins), which verifies token + key and pays the
# fixed 100 Coins once. A boss Coin claim is a benefit of its own: a chest
# that owes only Coins (a boss whose Cure roll failed, a finale with no
# Cure) is valid. A non-int, negative or otherwise malformed value REFUSES
# the reservation; 0 / null means "none owed".
#
# OWED BLESSING (Abandoned Caravan patch)
#   A reservation may also owe ONE temporary blessing ("blessing": a shared,
#   read-only BlessingDefinition with a real effect). It is kept beside the
#   reward snapshot (record "blessing", reward_of() unchanged) and handed out
#   by the FIRST payout of that chest, removed from the record before any
#   effect runs, so it is paid exactly once and only by a genuine opening.
#   Any other value under "blessing" REFUSES the whole reservation. A chest
#   that owes a blessing never receives another one by a merge: an incoming
#   blessing reservation in a full area merges into the oldest unopened chest
#   WITHOUT an owed blessing, or is refused (the producer keeps its own
#   completion and asks again later; the key is not remembered on refusal).
# ---------------------------------------------------------------------------

enum State { PENDING, READY, OPENED }

const MAX_LIVE_PER_AREA := 12
const MAX_AREAS := 8
const KEY_HISTORY := 64
const MAX_RESERVATION_LEVELS := 8
const MAX_RESERVATION_CURES := 8
const PAYOUT_LEVELS := 1
const PAYOUT_CURES := 1
# See LEVEL PROVENANCE.
const DEFAULT_LEVEL_SOURCE := &"chest"
# See TRIAL CLAIM.
const TRIAL_CISTERN := &"cistern_trial"
const TRIAL_CATACOMBS := &"catacombs_trial"
const TRIAL_CLAIMS: Array[StringName] = [TRIAL_CISTERN, TRIAL_CATACOMBS]

var _records: Array[Dictionary] = []
# Legacy cure_slot flags dropped at reservation (see REWARD SNAPSHOT).
var legacy_slots_dropped: int = 0
# Trial claims handed out by a payout (see TRIAL CLAIM).
var trial_claims_paid: int = 0
# Boss Coin claims handed out by a payout (see BOSS COIN CLAIM).
var coin_claims_paid: int = 0
var _key_ring: Array[String] = []
var _next_id: int = 1

# Diagnostics (validation and the debug inspector; never read by gameplay).
var reserved_count: int = 0
var refused_count: int = 0
var merged_count: int = 0
# Chests whose whole owed reward was paid.
var opened_count: int = 0
# Single openings (each pays one bounded payout).
var payout_count: int = 0
var open_refusals: int = 0
# Owed blessings handed out by a payout (see OWED BLESSING).
var blessings_paid: int = 0


static func sanitize_reward(raw: Dictionary) -> Dictionary:
	# A fresh snapshot, or {} (refused) for invalid or empty requests.
	var levels_value: Variant = raw.get("levels", 0)
	var cures_value: Variant = raw.get("cures", 0)
	var slot_value: Variant = raw.get("cure_slot", false)
	if not (levels_value is int) or not (cures_value is int) or not (slot_value is bool):
		return {}
	var levels: int = levels_value
	var cures: int = cures_value
	if levels < 0 or levels > MAX_RESERVATION_LEVELS or cures < 0 or cures > MAX_RESERVATION_CURES:
		return {}
	# The retired slot is never owed (see REWARD SNAPSHOT); a slot-only
	# request has no benefit left and is refused.
	if levels == 0 and cures == 0:
		return {}
	var sources := {}
	if cures > 0:
		var source := CureEconomyModel.normalize_source(StringName(raw.get("cure_source", CureEconomyModel.SOURCE_BOSS)))
		sources[source] = cures
	return {"levels": levels, "cures": cures, "cure_slot": false, "cure_sources": sources}


static func sanitize_trial(raw: Dictionary) -> Variant:
	# See TRIAL CLAIM: null = none, a known trial id = owed, false = REFUSE.
	if not raw.has("trial_claim") or raw.get("trial_claim") == null:
		return null
	var value: Variant = raw.get("trial_claim")
	if not (value is StringName) or not TRIAL_CLAIMS.has(value):
		return false
	return value


static func sanitize_boss_coins(raw: Dictionary) -> Variant:
	# See BOSS COIN CLAIM: null = none, an int token > 0 = owed, false = REFUSE.
	if not raw.has("boss_coins") or raw.get("boss_coins") == null:
		return null
	var value: Variant = raw.get("boss_coins")
	if not (value is int):
		return false
	if int(value) == 0:
		return null
	if int(value) < 0:
		return false
	return int(value)


static func is_benefitless(raw: Dictionary) -> bool:
	# Well-formed but without a level or Cure (a currency-only reservation).
	var levels_value: Variant = raw.get("levels", 0)
	var cures_value: Variant = raw.get("cures", 0)
	var slot_value: Variant = raw.get("cure_slot", false)
	return levels_value is int and cures_value is int and slot_value is bool and int(levels_value) == 0 \
		and int(cures_value) == 0


static func sanitize_provenance(raw: Dictionary, levels: int) -> Variant:
	# See LEVEL PROVENANCE: [] for no levels, one run for `levels` levels, or
	# null (REFUSE the reservation) for a malformed flag/source.
	var flag: Variant = raw.get("insight_eligible", false)
	var source: Variant = raw.get("level_source", DEFAULT_LEVEL_SOURCE)
	if not (flag is bool) or not (source is String or source is StringName):
		return null
	var text := String(source).strip_edges()
	if text.is_empty() or text.length() > 32:
		return null
	if levels <= 0:
		return []
	return [{"source": StringName(text), "insight": bool(flag), "count": levels}]


static func is_empty_reward(reward: Dictionary) -> bool:
	return int(reward.get("levels", 0)) <= 0 and int(reward.get("cures", 0)) <= 0 \
		and not bool(reward.get("cure_slot", false))


static func sanitize_blessing(raw: Dictionary) -> Variant:
	# See OWED BLESSING: null = none owed, a BlessingDefinition = owed,
	# false = REFUSE the reservation (wrong type or a blessing without effect).
	if not raw.has("blessing") or raw.get("blessing") == null:
		return null
	var value: Variant = raw.get("blessing")
	if not (value is BlessingDefinition):
		return false
	var definition := value as BlessingDefinition
	if not definition.sanitized().has_effect():
		return false
	return definition


# ------------------------------------------------------------- reservation --

func reserve(key: String, source: StringName, area: StringName, origin: Vector3, raw_reward: Dictionary) -> int:
	# Returns the id of the chest that now OWES this reward (a new one, or the
	# merge target at the per-area bound), or 0 when refused.
	var reward := sanitize_reward(raw_reward)
	var coin_token: Variant = sanitize_boss_coins(raw_reward)
	var trial: Variant = sanitize_trial(raw_reward)
	if reward.is_empty() and (coin_token is int or trial is StringName) and is_benefitless(raw_reward):
		# BOSS COIN CLAIM / TRIAL CLAIM: the owed claim alone makes the chest
		# worth opening.
		reward = {"levels": 0, "cures": 0, "cure_slot": false, "cure_sources": {}}
	var provenance: Variant = sanitize_provenance(raw_reward, int(reward.get("levels", 0)))
	var blessing: Variant = sanitize_blessing(raw_reward)
	if key.is_empty() or area == &"" or reward.is_empty() or provenance == null or not origin.is_finite() \
			or has_key(key) or (blessing is bool) or (trial is bool) or (coin_token is bool):
		refused_count += 1
		return 0
	if raw_reward.get("cure_slot", false) == true:
		legacy_slots_dropped += 1
	var claims: Array = []
	if trial != null:
		claims.append({"trial": trial, "key": key})
	var coin_claims: Array = []
	if coin_token is int:
		coin_claims.append({"token": int(coin_token), "key": key})
	var area_live := live_count(area)
	if area_live >= MAX_LIVE_PER_AREA:
		var target := _oldest_live(area, blessing != null)
		if target.is_empty():
			refused_count += 1
			return 0
		_merge(target, reward)
		(target.level_provenance as Array).append_array(provenance)
		if blessing != null:
			target["blessing"] = blessing
		var owed_claims: Array = target.get("trial_claims", [])
		owed_claims.append_array(claims)
		target["trial_claims"] = owed_claims
		# BOSS COIN CLAIM: every original identity survives the merge.
		var owed_coins: Array = target.get("coin_claims", [])
		owed_coins.append_array(coin_claims)
		target["coin_claims"] = owed_coins
		_remember(key)
		merged_count += 1
		return int(target.id)
	if area_live == 0 and not _area_known(area) and _area_count() >= MAX_AREAS:
		refused_count += 1
		return 0
	var id := _next_id
	_next_id += 1
	_records.append({"id": id, "key": key, "source": source, "area": area, "origin": origin,
		"point": null, "state": State.PENDING, "reward": reward, "attempts": 0, "cycles": 0,
		"wait": 0.0, "relaxed": false, "level_provenance": provenance, "blessing": blessing,
		"trial_claims": claims, "coin_claims": coin_claims})
	_remember(key)
	reserved_count += 1
	return id


func has_key(key: String) -> bool:
	if _key_ring.has(key):
		return true
	for record in _records:
		if String(record.key) == key:
			return true
	return false


# ----------------------------------------------------------------- queries --

func get_record(id: int) -> Dictionary:
	# The live record (controller-internal). External readers use snapshot().
	for record in _records:
		if int(record.id) == id:
			return record
	return {}


func records() -> Array[Dictionary]:
	# Live records in id (creation) order. Callers must not keep or edit them.
	return _records


func live_count(area: StringName = &"") -> int:
	var count := 0
	for record in _records:
		if int(record.state) != State.OPENED and (area == &"" or StringName(record.area) == area):
			count += 1
	return count


func reward_of(id: int) -> Dictionary:
	# A deep copy of what a chest still OWES (labels, previews, tests).
	var record := get_record(id)
	return (record.reward as Dictionary).duplicate(true) if not record.is_empty() else {}


func owed_totals(area: StringName = &"") -> Dictionary:
	# Sum of everything still owed by unopened chests (bounded: <= live records).
	var totals := {"levels": 0, "cures": 0, "slots": 0}
	for record in _records:
		if int(record.state) == State.OPENED or (area != &"" and StringName(record.area) != area):
			continue
		var reward: Dictionary = record.reward
		totals.levels = int(totals.levels) + int(reward.levels)
		totals.cures = int(totals.cures) + int(reward.cures)
		totals.slots = int(totals.slots) + (1 if bool(reward.cure_slot) else 0)
	return totals


# --------------------------------------------------------------- lifecycle --

func mark_placed(id: int, point: Vector3, relaxed: bool = false) -> bool:
	var record := get_record(id)
	if record.is_empty() or int(record.state) != State.PENDING or not point.is_finite():
		return false
	record.point = point
	record.state = State.READY
	record.relaxed = relaxed
	return true


func note_attempt(id: int) -> int:
	# One bounded placement attempt (frame) of the current cycle; returns the
	# number of attempts made in this cycle so far.
	var record := get_record(id)
	if record.is_empty():
		return 0
	record.attempts = int(record.attempts) + 1
	return int(record.attempts)


func defer_placement(id: int, seconds: float) -> void:
	# A whole placement cycle found no safe spot: start a new cycle after a
	# short active-time wait (no hot retry loop).
	var record := get_record(id)
	if record.is_empty() or int(record.state) != State.PENDING:
		return
	record.attempts = 0
	record.cycles = int(record.cycles) + 1
	record.wait = maxf(0.0, seconds)


func begin_open(id: int) -> Dictionary:
	# THE opening boundary (see PAYOUT). The payout is REMOVED from the
	# owed reward before it is returned, so no effect, signal or callback can
	# run between the decision and the bookkeeping. {} = nothing to pay.
	var record := get_record(id)
	if record.is_empty() or int(record.state) != State.READY:
		open_refusals += 1
		return {}
	var reward: Dictionary = record.reward
	var owed_sources: Dictionary = reward.cure_sources
	# The retired slot is never paid (reward.cure_slot is always false).
	var payout := {"levels": mini(int(reward.levels), PAYOUT_LEVELS), "cure_slot": false,
		"cures": 0, "cure_sources": {}}
	reward.levels = int(reward.levels) - int(payout.levels)
	payout["level_provenance"] = _pop_provenance(record, int(payout.levels))
	reward.cure_slot = false
	# TRIAL CLAIM: handed out by this payout and removed from the record in
	# the same step, before the controller applies anything.
	var claims: Array = record.get("trial_claims", [])
	payout["trial_claims"] = claims.duplicate(true)
	trial_claims_paid += claims.size()
	record["trial_claims"] = []
	# BOSS COIN CLAIM: likewise handed out once and removed in the same step.
	var coin_claims: Array = record.get("coin_claims", [])
	payout["coin_claims"] = coin_claims.duplicate(true)
	coin_claims_paid += coin_claims.size()
	record["coin_claims"] = []
	var budget := PAYOUT_CURES
	for source: StringName in CureEconomyModel.SOURCES:
		if budget <= 0:
			break
		var owed := int(owed_sources.get(source, 0))
		var take := mini(owed, budget)
		if take <= 0:
			continue
		(payout.cure_sources as Dictionary)[source] = take
		payout.cures = int(payout.cures) + take
		budget -= take
		if owed - take > 0:
			owed_sources[source] = owed - take
		else:
			owed_sources.erase(source)
	reward.cures = int(reward.cures) - int(payout.cures)
	# OWED BLESSING: handed out by this (the first) payout and removed from
	# the record in the same step, before the controller applies anything.
	var blessing: Variant = record.get("blessing", null)
	if blessing is BlessingDefinition:
		payout["blessing"] = blessing
		blessings_paid += 1
	record["blessing"] = null
	payout_count += 1
	var finished := is_empty_reward(reward)
	if finished:
		record.state = State.OPENED
		opened_count += 1
	payout["remaining"] = not finished
	return payout


func prune(id: int) -> bool:
	# Removes an OPENED record (its key stays in the ring).
	for index in range(_records.size()):
		if int(_records[index].id) == id:
			if int(_records[index].state) != State.OPENED:
				return false
			_records.remove_at(index)
			return true
	return false


func snapshot() -> Dictionary:
	var rows: Array = []
	for record in _records:
		var owed_blessing := blessing_of(int(record.id))
		rows.append({"id": record.id, "key": record.key, "source": record.source, "area": record.area,
			"state": State.keys()[int(record.state)], "point": record.point, "attempts": record.attempts,
			"cycles": record.cycles, "relaxed": record.relaxed,
			"reward": (record.reward as Dictionary).duplicate(true),
			"level_provenance": (record.get("level_provenance", []) as Array).duplicate(true),
			"blessing": owed_blessing.id if owed_blessing != null else &"",
			"trial_claims": (record.get("trial_claims", []) as Array).duplicate(true),
			"coin_claims": (record.get("coin_claims", []) as Array).duplicate(true)})
	return {"records": rows, "reserved": reserved_count, "refused": refused_count, "merged": merged_count,
		"opened": opened_count, "payouts": payout_count, "open_refusals": open_refusals,
		"key_history": _key_ring.size(), "owed": owed_totals(), "blessings_paid": blessings_paid,
		"legacy_slots_dropped": legacy_slots_dropped, "trial_claims_paid": trial_claims_paid,
		"coin_claims_paid": coin_claims_paid}


func trial_claims_of(id: int) -> Array:
	# A deep copy of the trial claims a chest still owes (tests, inspector).
	var record := get_record(id)
	return (record.get("trial_claims", []) as Array).duplicate(true) if not record.is_empty() else []


func coin_claims_of(id: int) -> Array:
	# A deep copy of the boss Coin claims a chest still owes (label, tests).
	var record := get_record(id)
	return (record.get("coin_claims", []) as Array).duplicate(true) if not record.is_empty() else []


# --------------------------------------------------------------- internals --

func _merge(target: Dictionary, reward: Dictionary) -> void:
	# Exact addition into the target's own dictionary (see OVERFLOW).
	var merged: Dictionary = target.reward
	merged.levels = int(merged.levels) + int(reward.levels)
	merged.cures = int(merged.cures) + int(reward.cures)
	merged.cure_slot = bool(merged.cure_slot) or bool(reward.cure_slot)
	var sources: Dictionary = merged.cure_sources
	var added: Dictionary = reward.cure_sources
	for source: StringName in added:
		sources[source] = int(sources.get(source, 0)) + int(added[source])


func _pop_provenance(record: Dictionary, count: int) -> Array:
	# One {"source", "insight"} entry per paid level, oldest first. A missing
	# entry (defensive: a record built without provenance) is an ordinary,
	# unqualified chest level: never Insight.
	var paid: Array = []
	var runs: Array = record.get("level_provenance", [])
	for _level in range(maxi(0, count)):
		if runs.is_empty():
			paid.append({"source": DEFAULT_LEVEL_SOURCE, "insight": false})
			continue
		var head: Dictionary = runs[0]
		paid.append({"source": head.source, "insight": bool(head.insight)})
		head.count = int(head.count) - 1
		if int(head.count) <= 0:
			runs.remove_at(0)
	return paid


func provenance_of(id: int) -> Array:
	# A deep copy of the owed levels' provenance (tests, inspector).
	var record := get_record(id)
	return (record.get("level_provenance", []) as Array).duplicate(true) if not record.is_empty() else []


func blessing_of(id: int) -> BlessingDefinition:
	# The blessing a chest still owes (shared read-only definition) or null.
	var record := get_record(id)
	if record.is_empty():
		return null
	var value: Variant = record.get("blessing", null)
	if value is BlessingDefinition:
		return value as BlessingDefinition
	return null


func _oldest_live(area: StringName, without_blessing: bool = false) -> Dictionary:
	# `without_blessing`: skip chests that already owe a blessing (OWED BLESSING).
	for record in _records:
		if int(record.state) != State.OPENED and StringName(record.area) == area:
			if without_blessing and record.get("blessing", null) is BlessingDefinition:
				continue
			return record
	return {}


func _area_known(area: StringName) -> bool:
	for record in _records:
		if StringName(record.area) == area:
			return true
	return false


func _area_count() -> int:
	var seen: Array[StringName] = []
	for record in _records:
		var id := StringName(record.area)
		if not seen.has(id):
			seen.append(id)
	return seen.size()


func _remember(key: String) -> void:
	_key_ring.append(key)
	if _key_ring.size() > KEY_HISTORY:
		_key_ring.remove_at(0)
