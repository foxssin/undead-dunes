class_name MutationState
extends RefCounted

# ---------------------------------------------------------------------------
# MutationState: the run's MUTATION POOL (V2). Plain model owned by RunState;
# no node, no timer, no shared mutable resource. Restart creates a new
# RunState and therefore a new, empty pool; area travel keeps this instance.
#
# IDENTITY
# Human until the FIRST accepted mutation; mutated from then on for the rest
# of the run, also while healthy and after declining later offers. Consumers
# keep asking is_human() / get_id(); get_id() is the FIRST accepted mutation
# (stable for HUD/result/profile semantics). identity_changed is emitted only
# for the Human -> Mutated transition (and a snapshot restore), so identity
# rewards (Forgotten Shelter) can never be duplicated by owning more.
#
# OWNERSHIP
# Up to MAX_OWNED (3) DISTINCT mutations, permanent until the run ends. They
# are not upgrade ranks: no XP, no build slot, no reroll budget is touched.
#
# MILESTONES (infection episodes)
# RunState.infection_episode counts every GENUINELY entered infection once (a
# carried Cure that prevents an infection and further hits inside a running
# episode never start one). RunState.collect_cure() reports the HEALING of an
# episode through note_episode_healed(); healing episode 1, 3 or 6
# (MILESTONE_EPISODES) makes that milestone DUE. Contact alone grants nothing.
# A due milestone becomes ONE frozen offer (prepare_offer). Each milestone is
# resolved exactly once: an accepted mutation, DECLINE (this milestone only;
# later milestones stay possible, nothing is banked) or UNAVAILABLE (no
# useful candidate or the cap is reached: no modal, no soft lock).
#
# OFFERS (frozen, deterministic, independent)
# The candidates are the definitions NOT owned that are useful now (see
# USEFULNESS), in catalog order. Up to OFFER_SIZE distinct IDs are drawn
# uniformly with an RNG seeded ONLY from hash([offer_seed, salt, milestone]):
# no upgrade, loot, event or global RNG stream is read or advanced, and the
# same seed + milestone + candidates always give the same offer. The offer is
# stored with a PER-OFFER token (offer_serial, only ever grows); locale,
# resize, focus, redraws and rejected input reuse it unchanged. There is no
# manual reroll here. A stale or duplicate submission (old token, an ID not in
# THIS offer, a retained ID from an older offer) changes nothing.
#
# USEFULNESS
# A card is useful unless its ONLY benefits are attack RATE and the real
# (floored) interval cannot improve in any condition: a pure downside at the
# DURABLE weapon cap is never offered. A temporary Oasis rate blessing never
# counts (the check uses unblessed stats). Conditional benefits (Plague Core
# while healthy) are meaningful. The caller supplies the live check as a
# Callable(id) -> bool; it is asked again at commit, and a rejected commit
# keeps the pending offer (no automatic reroll).
#
# STACKING (see combine())
# Deltas of the same field ADD: factor = clamp(1 + sum, MIN_FACTOR,
# MAX_FACTOR). Oasis blessings are separate multipliers applied afterwards by
# their owners; nothing is ever divided back.
# ---------------------------------------------------------------------------

# Human -> Mutated (once) or a restore; NOT emitted for further mutations.
signal identity_changed
# Ownership or infection condition changed: derived stats must be rebuilt.
signal modifiers_changed

const HUMAN := &"human"
# The fourth card: "Remain Human" while Human, "No further mutation" after.
const DECLINE := &"decline"
# Outcome of a milestone without any useful candidate.
const UNAVAILABLE := &"unavailable"
# Presentation tones of option lines (same values as ChoiceCard.TONE_*).
const TONE_GOOD := &"good"
const TONE_BAD := &"bad"
const TONE_NEUTRAL := &"neutral"
const TONE_CONDITION := &"condition"
const TONE_UNAVAILABLE := &"unavailable"
const MAX_OWNED := 3
const OFFER_SIZE := 3
# Healing THESE infection episodes reaches milestone 1, 2, 3.
const MILESTONE_EPISODES := [1, 3, 6]
const MIN_FACTOR := 0.1
const MAX_FACTOR := 3.0
const OFFER_SEED_SALT := "mutation_offer"
const SNAPSHOT_VERSION := 2
# commit() reason codes (&"" = allowed).
const REASON_OK := &""
const REASON_NO_OFFER := &"no_offer"
const REASON_STALE := &"stale"
const REASON_NOT_OFFERED := &"not_offered"
const REASON_OWNED := &"owned"
const REASON_CAP := &"cap"
const REASON_NOT_USEFUL := &"not_useful"
# Field names of the legacy multiplier() API -> combine() keys.
const LEGACY_FIELDS := {
	&"damage_multiplier": "damage",
	&"move_multiplier": "move",
	&"attack_rate_multiplier": "rate",
	&"infection_duration_multiplier": "duration",
}
# Stable catalog order (offers are drawn from this order).
const DEFINITIONS := [
	preload("res://data/mutations/infected_arm.tres"),
	preload("res://data/mutations/mutated_legs.tres"),
	preload("res://data/mutations/fevered_body.tres"),
	preload("res://data/mutations/crystal_veins.tres"),
	preload("res://data/mutations/scar_armour.tres"),
	preload("res://data/mutations/unstable_metabolism.tres"),
	preload("res://data/mutations/predatory_hunger.tres"),
	preload("res://data/mutations/plague_core.tres"),
]

# PERMANENT SKILL TREE shard radius (see set_meta_shard_radius_multiplier).
const MAX_META_SHARD_RADIUS_MULTIPLIER := 2.0
var meta_shard_radius_multiplier: float = 1.0
var meta_radius_locked := false

# Accepted mutations in acceptance order (stable IDs only).
var owned: Array[StringName] = []
# Mirror of RunState's infection (Plague Core); pushed by RunState.
var infected := false
# Legacy meaning kept for older consumers: an infection was healed this run.
var recovered := false
var last_healed_episode: int = 0
# Milestone indices (0..2) reached but not yet turned into an offer.
var due: Array[int] = []
# Milestone index -> outcome (mutation id, DECLINE or UNAVAILABLE).
var resolved: Dictionary = {}
# The frozen offer: {"token": int, "milestone": int, "episode": int,
# "ids": Array[StringName]} or empty.
var pending: Dictionary = {}
var offer_serial: int = 0
var offer_seed: int = 0
# Diagnostics (tests; never read by gameplay).
var offers_generated: int = 0
var rejected_commits: int = 0
var last_rejection: StringName = REASON_OK
var _cache_key: Array = []
var _cache: Dictionary = {}


func configure_seed(seed_value: int) -> void:
	# The run's mutation offer seed (Arena.mutation_seed; 0 = random per run).
	if seed_value != 0:
		offer_seed = seed_value
		return
	var generator := RandomNumberGenerator.new()
	generator.randomize()
	offer_seed = int(generator.randi())


# ----------------------------------------------------------------- identity --

func is_human() -> bool:
	return owned.is_empty()


func get_id() -> StringName:
	return HUMAN if owned.is_empty() else owned[0]


func get_owned() -> Array[StringName]:
	return owned.duplicate()


func owns(id: StringName) -> bool:
	return owned.has(id)


func is_full() -> bool:
	return owned.size() >= MAX_OWNED


static func get_definition(id: StringName) -> MutationDefinition:
	for definition: MutationDefinition in DEFINITIONS:
		if definition.id == id:
			return definition
	return null


# --------------------------------------------------------------- milestones --

static func milestone_for_episode(episode: int) -> int:
	# 0..2 for a milestone episode, -1 otherwise.
	return MILESTONE_EPISODES.find(episode)


func note_episode_healed(episode: int) -> bool:
	# RunState.collect_cure() healed THIS genuinely entered episode. Each
	# episode counts once; only milestone episodes become due. Returns true
	# when a milestone became due now.
	recovered = true
	if episode <= last_healed_episode:
		return false
	last_healed_episode = episode
	var index := milestone_for_episode(episode)
	if index < 0 or resolved.has(index) or due.has(index) or int(pending.get("milestone", -1)) == index:
		return false
	due.append(index)
	return true


func set_infected(value: bool) -> void:
	# RunState pushes every real infection-state change. A running infection
	# timer is never rewritten here; only FUTURE attacks/walking/rate change.
	# Only a conditional mutation (Plague Core) makes the condition matter, so
	# without one nothing is rebuilt.
	if infected == value:
		return
	infected = value
	if has_condition():
		modifiers_changed.emit()


func has_pending_choice() -> bool:
	return not pending.is_empty() or not due.is_empty()


func has_offer() -> bool:
	return not pending.is_empty()


func offer_token() -> int:
	return int(pending.get("token", 0))


func offer_ids() -> Array[StringName]:
	var result: Array[StringName] = []
	for id: Variant in pending.get("ids", []):
		result.append(StringName(id))
	return result


func offer_milestone() -> int:
	return int(pending.get("milestone", -1))


func milestones_resolved() -> int:
	return resolved.size()


func prepare_offer(useful: Callable = Callable()) -> bool:
	# Freezes the next due milestone's offer (idempotent: an existing offer is
	# returned unchanged, never redrawn). A milestone without any useful
	# candidate, or with the cap reached, resolves as UNAVAILABLE without a
	# modal. Returns true when an offer is pending afterwards.
	if not pending.is_empty():
		return true
	while not due.is_empty():
		var index: int = due[0]
		due.remove_at(0)
		var ids := draw_offer(index, useful)
		if ids.is_empty():
			resolved[index] = UNAVAILABLE
			continue
		offer_serial += 1
		offers_generated += 1
		pending = {"token": offer_serial, "milestone": index,
			"episode": int(MILESTONE_EPISODES[index]), "ids": ids}
		return true
	return false


func eligible_ids(useful: Callable = Callable()) -> Array[StringName]:
	# Not owned, useful now, in catalog order; nothing at the cap.
	var result: Array[StringName] = []
	if is_full():
		return result
	for definition: MutationDefinition in DEFINITIONS:
		if owned.has(definition.id):
			continue
		if useful.is_valid() and not bool(useful.call(definition.id)):
			continue
		result.append(definition.id)
	return result


func draw_offer(milestone: int, useful: Callable = Callable()) -> Array[StringName]:
	# PURE apart from its own local RNG (see OFFERS): same seed, milestone and
	# candidates -> same IDs. Never more than OFFER_SIZE, never a duplicate.
	var candidates := eligible_ids(useful)
	var generator := RandomNumberGenerator.new()
	generator.seed = hash([offer_seed, OFFER_SEED_SALT, milestone])
	var result: Array[StringName] = []
	while result.size() < OFFER_SIZE and not candidates.is_empty():
		var pick := generator.randi_range(0, candidates.size() - 1)
		result.append(candidates[pick])
		candidates.remove_at(pick)
	return result


static func is_useful_with(id: StringName, owned_ids: Array, stats_for: Callable) -> bool:
	# The USEFULNESS rule with an explicit stats builder
	# (Callable(ids, infected) -> UNBLESSED WeaponStats; the controller passes
	# UpgradeState.build_stats_with_mutations). A card whose ONLY benefit is
	# attack RATE must really shorten the floored interval in at least one
	# infection condition; every other real benefit is always meaningful.
	var definition := get_definition(id)
	if definition == null or owned_ids.has(id):
		return false
	var kinds := definition.benefit_kinds()
	if kinds.is_empty():
		return false
	if kinds.size() > 1 or kinds[0] != "rate" or not stats_for.is_valid():
		return true
	var with_card: Array = owned_ids.duplicate()
	with_card.append(id)
	for condition: bool in [false, true]:
		var before: WeaponStats = stats_for.call(owned_ids, condition)
		var after: WeaponStats = stats_for.call(with_card, condition)
		if before == null or after == null or after.interval < before.interval - 0.00001:
			return true
	return false


func check_commit(token: int, id: StringName, useful: Callable = Callable()) -> StringName:
	# Pure validation of one submission against THIS frozen offer.
	if pending.is_empty():
		return REASON_NO_OFFER
	if token != offer_token():
		return REASON_STALE
	if id == DECLINE:
		return REASON_OK
	if not offer_ids().has(id) or get_definition(id) == null:
		return REASON_NOT_OFFERED
	if owned.has(id):
		return REASON_OWNED
	if is_full():
		return REASON_CAP
	if useful.is_valid() and not bool(useful.call(id)):
		return REASON_NOT_USEFUL
	return REASON_OK


func commit(token: int, id: StringName, useful: Callable = Callable()) -> bool:
	# The ONLY way to own a mutation or decline a milestone. Invalid, stale and
	# duplicate submissions change nothing and keep the offer pending.
	var reason := check_commit(token, id, useful)
	if reason != REASON_OK:
		rejected_commits += 1
		last_rejection = reason
		return false
	var index := offer_milestone()
	pending = {}
	if id == DECLINE:
		resolved[index] = DECLINE
		return true
	var was_human := owned.is_empty()
	owned.append(id)
	resolved[index] = id
	_cache_key = []
	modifiers_changed.emit()
	if was_human:
		identity_changed.emit()
	return true


func cancel_for_result() -> void:
	# RESULT: an open offer can no longer be chosen (nothing is granted).
	pending = {}
	due.clear()


# ---------------------------------------------------------------- modifiers --

static func combine(ids: Array, infected_state: bool) -> Dictionary:
	# THE stacking rule (see STACKING). Unknown IDs and duplicates are ignored.
	var sums := {"damage": 0.0, "near": 0.0, "far": 0.0, "rate": 0.0, "move": 0.0, "duration": 0.0}
	var near_radius := 0.0
	var penalty := 0.0
	var immunity := 0.0
	var radius := 0.0
	var xp_percent := 0
	var seen: Array[StringName] = []
	for raw: Variant in ids:
		var id := StringName(raw)
		var definition := get_definition(id)
		if definition == null or seen.has(id):
			continue
		seen.append(id)
		sums["damage"] = float(sums["damage"]) + definition.delta(&"damage_delta")
		sums["rate"] = float(sums["rate"]) + definition.delta(&"attack_rate_delta")
		sums["move"] = float(sums["move"]) + definition.delta(&"move_delta")
		sums["duration"] = float(sums["duration"]) + definition.delta(&"infection_duration_delta")
		if infected_state:
			sums["damage"] = float(sums["damage"]) + definition.delta(&"infected_damage_delta")
			sums["move"] = float(sums["move"]) + definition.delta(&"infected_move_delta")
		else:
			sums["rate"] = float(sums["rate"]) + definition.delta(&"healthy_attack_rate_delta")
		if definition.has_distance_rule():
			sums["near"] = float(sums["near"]) + definition.delta(&"near_damage_delta")
			sums["far"] = float(sums["far"]) + definition.delta(&"far_damage_delta")
			near_radius = maxf(near_radius, definition.delta(&"near_radius"))
		penalty += definition.delta(&"hit_penalty_add")
		immunity += definition.delta(&"hit_immunity_add")
		radius += definition.delta(&"shard_radius_add")
		xp_percent += int(definition.delta(&"shard_xp_percent"))
	var damage := float(sums["damage"])
	return {
		"damage": _factor(damage),
		"damage_near": _factor(damage + float(sums["near"])),
		"damage_far": _factor(damage + float(sums["far"])),
		"near_radius": near_radius,
		"rate": _factor(float(sums["rate"])),
		"move": _factor(float(sums["move"])),
		"duration": _factor(float(sums["duration"])),
		"hit_penalty_add": penalty,
		"hit_immunity_add": maxf(0.0, immunity),
		"shard_radius_add": maxf(0.0, radius),
		"shard_xp_percent": maxi(0, xp_percent),
	}


static func _factor(sum: float) -> float:
	return clampf(1.0 + sum, MIN_FACTOR, MAX_FACTOR) if is_finite(sum) else 1.0


func current() -> Dictionary:
	# combine() for the owned set and the CURRENT condition (cached; the
	# key changes with every ownership or condition change).
	var key := [owned.duplicate(), infected]
	if key != _cache_key:
		_cache_key = key
		_cache = combine(owned, infected)
	return _cache


func multiplier(field: StringName) -> float:
	# Legacy API: the combined factor of one field NOW (1.0 = neutral).
	var key := String(LEGACY_FIELDS.get(field, ""))
	if key.is_empty():
		return 1.0
	return float(current().get(key, 1.0))


func hit_penalty_add() -> float:
	return float(current()["hit_penalty_add"])


func hit_immunity_bonus() -> float:
	return float(current()["hit_immunity_add"])


func shard_radius_bonus() -> float:
	return float(current()["shard_radius_add"])


func shard_xp_percent() -> int:
	return int(current()["shard_xp_percent"])


func shard_collection_radius(base_radius: float) -> float:
	# Crystal Veins widens the NORMAL radius (1.75 -> 3.75 m). An active
	# Resonance radius (7 m) is already larger and stays the TOTAL (never 9 m).
	# The permanent skill tree multiplier then scales THAT effective radius
	# exactly once (normal, Crystal Veins or Resonance alike), bounded by the
	# existing MutationShardModel.MAX_PICKUP_RADIUS (8 m) cap.
	var normal := MutationShardModel.PICKUP_RADIUS + shard_radius_bonus()
	var given := base_radius if is_finite(base_radius) and base_radius > 0.0 else MutationShardModel.PICKUP_RADIUS
	return meta_scaled_radius(maxf(given, normal))


func set_meta_shard_radius_multiplier(value: float) -> bool:
	# PERMANENT SKILL TREE (docs/ARCHITECTURE.md "Skill trees"): the run's FROZEN
	# Mutation Shard collection radius total, set ONCE by the Arena at run
	# start (1.0 = neutral). Not part of ownership, snapshots or offers.
	if meta_radius_locked:
		return false
	meta_radius_locked = true
	meta_shard_radius_multiplier = clampf(value, 1.0, MAX_META_SHARD_RADIUS_MULTIPLIER) if is_finite(value) else 1.0
	return true


func meta_scaled_radius(radius: float) -> float:
	# One radius after the permanent multiplier and the 8 m cap. Neutral (1.0)
	# returns the value unchanged.
	if meta_shard_radius_multiplier == 1.0:
		return radius
	return minf(radius * meta_shard_radius_multiplier, MutationShardModel.MAX_PICKUP_RADIUS)


func apply_weapon_stats(stats: WeaponStats, weapon: WeaponDefinition) -> void:
	# Only fresh stat objects are passed here (UpgradeState rebuilds from
	# weapon + ranks every time), so nothing compounds or touches payloads.
	apply_factors(stats, weapon, current())


static func apply_factors(stats: WeaponStats, weapon: WeaponDefinition, factors: Dictionary) -> void:
	# Damage: ONE factor on the per-hit budget after ranks, caps and the
	# projectile/pellet division (linear, so identical to scaling the volley
	# budget first). Predatory Hunger stores the near/far per-hit damages
	# beside the distance-neutral one; AttackPayload picks per target. Rate:
	# the authoritative interval DIVIDED by the rate factor, then the existing
	# floor (never a new global cap).
	var base := stats.damage
	stats.mutation_damage_factor = float(factors.get("damage", 1.0))
	stats.damage = base * stats.mutation_damage_factor
	var near_radius := float(factors.get("near_radius", 0.0))
	if near_radius > 0.0:
		stats.near_radius = near_radius
		stats.near_damage = base * float(factors.get("damage_near", 1.0))
		stats.far_damage = base * float(factors.get("damage_far", 1.0))
	else:
		stats.near_radius = 0.0
		stats.near_damage = stats.damage
		stats.far_damage = stats.damage
	stats.mutation_rate_factor = float(factors.get("rate", 1.0))
	var interval_floor := WeaponStats.HARD_MIN_INTERVAL
	if weapon != null:
		interval_floor = maxf(weapon.minimum_interval, WeaponStats.HARD_MIN_INTERVAL)
	stats.interval = maxf(interval_floor, stats.interval / stats.mutation_rate_factor)


func has_condition() -> bool:
	for id in owned:
		var definition := get_definition(id)
		if definition != null and definition.has_condition():
			return true
	return false


# ------------------------------------------------------------- presentation --

func heading() -> String:
	return LocText.mark("ADAPT OR REMAIN HUMAN") if owned.is_empty() else LocText.mark("ADAPT FURTHER?")


func info() -> Dictionary:
	return LocText.msg("You survived infection {episode}. Mutation offer {index} of {total}.\nMutations last until the run ends (max {max}). Cures do not remove them.",
		{"episode": int(pending.get("episode", 0)), "index": offer_milestone() + 1,
		"total": MILESTONE_EPISODES.size(), "max": MAX_OWNED})


func options(context: Dictionary = {}) -> Array:
	# The cards of the PENDING offer, as source messages / LocText descriptors
	# rendered in the current language by the menu, with a parallel "tones"
	# array: benefits "good", every downside "bad" (equally prominent),
	# context "neutral", rules/conditions "condition". Optional live
	# `context` (MutationController.presentation_context) adds REAL combined
	# before -> after previews from the same builds gameplay uses:
	#   "stats_for"   Callable(ids, infected) -> unblessed WeaponStats
	#                 (permanent values; the usefulness rule uses it too)
	#   "walk_speed"  base walking speed (no mutation, no blessing)
	#   "current_stats_for", "current_interval_for", "walk_for"   optional
	#                 live composers of the ACTUAL current values (see
	#                 TRUTHFUL PREVIEWS in _preview_lines)
	#   "next_infection_base", "minimum_infection"
	#   "base_hit_penalty", "base_immunity", "shard_bonus_other"
	#   "useful"      Callable(id) -> bool (same check as commit)
	# Nothing here changes a value, an offer or any RNG.
	var result: Array = []
	if pending.is_empty():
		return result
	var useful: Callable = context.get("useful", Callable())
	for id in offer_ids():
		var definition := get_definition(id)
		if definition == null:
			continue
		var enabled := not owned.has(id) and not is_full() and (not useful.is_valid() or bool(useful.call(id)))
		var lines: Array = []
		var tones: Array = []
		effect_lines(definition, lines, tones, meta_scaled_radius(ResonanceGlandModel.BUFF_RADIUS),
			effective_radius_increment(definition.delta(&"shard_radius_add")))
		if definition.has_condition():
			lines.append(LocText.msg("Now: infected - infected effects active") if infected
				else LocText.msg("Now: healthy - infected effects inactive"))
			tones.append(TONE_CONDITION)
		if not context.is_empty():
			_preview_lines(id, context, lines, tones)
		if not enabled:
			lines.append(LocText.msg("Unavailable: no real benefit at the current cap"))
			tones.append(TONE_UNAVAILABLE)
		result.append({"kind": id, "title": LocText.msg(definition.display_name),
			"lines": lines, "tones": tones, "enabled": enabled})
	result.append(decline_option())
	return result


func decline_option() -> Dictionary:
	var count := {"count": owned.size(), "max": MAX_OWNED}
	if owned.is_empty():
		return {"kind": DECLINE, "title": LocText.msg("Remain Human"),
			"lines": [LocText.msg("Keep your humanity for now. No bonus or penalty."),
				LocText.msg("Later infections may still offer a mutation.")],
			"tones": [TONE_NEUTRAL, TONE_CONDITION], "enabled": true}
	return {"kind": DECLINE, "title": LocText.msg("No further mutation"),
		"lines": [LocText.msg("Keep your current mutations. No new bonus or penalty."),
			LocText.msg("Owned mutations: {count}/{max}", count),
			LocText.msg("Later infections may still offer a mutation.")],
		"tones": [TONE_NEUTRAL, TONE_NEUTRAL, TONE_CONDITION], "enabled": true}


func effective_radius_increment(radius_add: float) -> float:
	# The ACTUAL normal collection radius gained by adding `radius_add` to the
	# currently owned set: the permanent skill tree multiplier and the 8 m cap
	# applied exactly as shard_collection_radius does (neutral 1.0 returns
	# radius_add unchanged). Display only; changes nothing.
	if radius_add <= 0.0:
		return radius_add
	var normal := MutationShardModel.PICKUP_RADIUS + shard_radius_bonus()
	return maxf(meta_scaled_radius(normal + radius_add) - meta_scaled_radius(normal), 0.0)


static func effect_lines(definition: MutationDefinition, lines: Array, tones: Array,
		resonance_radius: float = ResonanceGlandModel.BUFF_RADIUS, radius_increment: float = -1.0) -> void:
	# One line per REAL effect of the definition (the same fields gameplay
	# reads): every benefit "good", every disadvantage "bad". resonance_radius:
	# the run's effective Resonance radius (the permanent skill tree radius
	# bonus included, see shard_collection_radius); default the plain buff.
	# radius_increment: the run's effective normal-radius gain for this
	# definition (see effective_radius_increment); negative (default) shows
	# the plain definition delta, as static callers always did.
	var damage := definition.delta(&"damage_delta")
	if not is_zero_approx(damage):
		lines.append(LocText.msg("+{percent}% weapon hit damage" if damage > 0.0 else "-{percent}% weapon hit damage",
			{"percent": _percent(damage)}))
		tones.append(TONE_GOOD if damage > 0.0 else TONE_BAD)
	var rate := definition.delta(&"attack_rate_delta")
	if not is_zero_approx(rate):
		lines.append(LocText.msg("+{percent}% attack rate" if rate > 0.0 else "-{percent}% attack rate",
			{"percent": _percent(rate)}))
		tones.append(TONE_GOOD if rate > 0.0 else TONE_BAD)
	if definition.has_distance_rule():
		var meters := LocText.number(definition.delta(&"near_radius"), 0, 1)
		var near := definition.delta(&"near_damage_delta")
		lines.append(LocText.msg("+{percent}% weapon hit damage against targets within {meters}m" if near >= 0.0
			else "-{percent}% weapon hit damage against targets within {meters}m", {"percent": _percent(near), "meters": meters}))
		tones.append(TONE_GOOD if near >= 0.0 else TONE_BAD)
		var far := definition.delta(&"far_damage_delta")
		lines.append(LocText.msg("-{percent}% weapon hit damage against targets beyond {meters}m" if far < 0.0
			else "+{percent}% weapon hit damage against targets beyond {meters}m", {"percent": _percent(far), "meters": meters}))
		tones.append(TONE_BAD if far < 0.0 else TONE_GOOD)
	var infected_damage := definition.delta(&"infected_damage_delta")
	if not is_zero_approx(infected_damage):
		lines.append(LocText.msg("While infected: +{percent}% weapon hit damage", {"percent": _percent(infected_damage)}))
		tones.append(TONE_GOOD if infected_damage > 0.0 else TONE_BAD)
	var infected_move := definition.delta(&"infected_move_delta")
	if not is_zero_approx(infected_move):
		lines.append(LocText.msg("While infected: +{percent}% walking speed", {"percent": _percent(infected_move)}))
		tones.append(TONE_GOOD if infected_move > 0.0 else TONE_BAD)
	var healthy_rate := definition.delta(&"healthy_attack_rate_delta")
	if not is_zero_approx(healthy_rate):
		lines.append(LocText.msg("While healthy: -{percent}% attack rate", {"percent": _percent(healthy_rate)}))
		tones.append(TONE_BAD if healthy_rate < 0.0 else TONE_GOOD)
	var move := definition.delta(&"move_delta")
	if not is_zero_approx(move):
		lines.append(LocText.msg("+{percent}% walking speed" if move > 0.0 else "-{percent}% walking speed",
			{"percent": _percent(move)}))
		tones.append(TONE_GOOD if move > 0.0 else TONE_BAD)
	var radius := definition.delta(&"shard_radius_add")
	if radius > 0.0:
		var shown := radius_increment if radius_increment >= 0.0 else radius
		lines.append(LocText.msg("+{meters}m Shard pickup radius (an active Resonance stays {resonance}m in total)",
			{"meters": LocText.number(shown, 0, 2), "resonance": LocText.number(resonance_radius, 0, 1)}))
		tones.append(TONE_GOOD)
	var xp_percent := int(definition.delta(&"shard_xp_percent"))
	if xp_percent > 0:
		lines.append(LocText.msg("+{percent}% XP from collected Shards", {"percent": xp_percent}))
		tones.append(TONE_GOOD)
	var immunity := definition.delta(&"hit_immunity_add")
	if not is_zero_approx(immunity):
		lines.append(LocText.msg("+{seconds}s hit immunity after an accepted hit", {"seconds": LocText.number(immunity, 0, 1)}))
		tones.append(TONE_GOOD if immunity > 0.0 else TONE_BAD)
	var duration := definition.delta(&"infection_duration_delta")
	if not is_zero_approx(duration):
		# Shorter timers leave less time to find a Cure: a downside.
		lines.append(LocText.msg("New infection timers are {percent}% longer" if duration > 0.0
			else "New infection timers are {percent}% shorter", {"percent": _percent(duration)}))
		tones.append(TONE_GOOD if duration > 0.0 else TONE_BAD)
	var penalty := definition.delta(&"hit_penalty_add")
	if not is_zero_approx(penalty):
		# Player-health wording: only an INFECTING hit while already infected costs
		# countdown seconds; a damage-only hit never does.
		lines.append(LocText.msg("Infecting hits while infected cost {seconds}s more" if penalty > 0.0
			else "Infecting hits while infected cost {seconds}s less", {"seconds": LocText.number(absf(penalty), 0, 1)}))
		tones.append(TONE_BAD if penalty > 0.0 else TONE_GOOD)


func _preview_lines(id: StringName, context: Dictionary, lines: Array, tones: Array) -> void:
	# Real combined before -> after values for owning `id` in addition to the
	# owned set. Scenario labels appear only where the value depends on the
	# infection state or the target distance (never a falsely universal line).
	var before_ids: Array = owned.duplicate()
	var after_ids: Array = owned.duplicate()
	after_ids.append(id)
	var conditional := _any_condition(after_ids)
	var conditions: Array = [false, true] if conditional else [infected]
	var distance_rule := _any_distance(after_ids)
	var distances: Array = ["near", "far"] if distance_rule else ["any"]
	var radius_text := LocText.number(maxf(float(combine(after_ids, false)["near_radius"]), 0.0), 0, 1)
	# TRUTHFUL PREVIEWS (preview honesty rule). Every unlabelled before -> after
	# row shows the ACTUAL CURRENT values of the two hypothetical sets in that
	# scenario, composed by the live pipeline the context supplies:
	#   "current_stats_for"     build WITH an active Desert Hunter (UpgradeState
	#                           build_stats_with_mutations(..., true))
	#   "current_interval_for"  Player.get_attack_interval (rate blessing + floor)
	#   "walk_for"              Player.walk_speed_for (Swift Sands + the Soul
	#                           Harvest walking cap)
	# When a temporary effect makes these differ from the PERMANENT values
	# ("stats_for" unblessed builds, base "walk_speed" x mutation factor), one
	# explicitly labelled "After the temporary bonuses end: ..." row follows
	# with those permanent values. Without a temporary effect both are equal
	# and only the single row is shown (as before). Without the optional
	# current callables (pure model tests) the current values equal the
	# permanent ones. Nothing here grants, changes or draws anything.
	var stats_for: Callable = context.get("stats_for", Callable())
	var current_for: Callable = context.get("current_stats_for", stats_for)
	var interval_now: Callable = context.get("current_interval_for", Callable())
	if stats_for.is_valid() and current_for.is_valid():
		for condition: bool in conditions:
			var before: WeaponStats = stats_for.call(before_ids, condition)
			var after: WeaponStats = stats_for.call(after_ids, condition)
			var before_now: WeaponStats = current_for.call(before_ids, condition)
			var after_now: WeaponStats = current_for.call(after_ids, condition)
			if before == null or after == null or before_now == null or after_now == null:
				continue
			for distance: String in distances:
				var scenario: Variant = _scenario(conditional, condition, distance, radius_text)
				_append_preview(lines, tones, &"damage", scenario,
					[_damage_of(before_now, distance), _damage_of(after_now, distance)],
					[_damage_of(before, distance), _damage_of(after, distance)])
			var interval_scenario: Variant = null
			if conditional:
				interval_scenario = _condition_word(condition)
			_append_preview(lines, tones, &"interval", interval_scenario,
				[_interval_now(interval_now, before_now), _interval_now(interval_now, after_now)],
				[before.interval, after.interval])
	var walk := float(context.get("walk_speed", 0.0))
	var walk_now: Callable = context.get("walk_for", Callable())
	if walk > 0.0:
		for condition: bool in conditions:
			var move_before := float(combine(before_ids, condition)["move"])
			var move_after := float(combine(after_ids, condition)["move"])
			var permanent := [walk * move_before, walk * move_after]
			var current_walk := permanent
			if walk_now.is_valid():
				current_walk = [float(walk_now.call(move_before)), float(walk_now.call(move_after))]
			var walk_scenario: Variant = null
			if conditional:
				walk_scenario = _condition_word(condition)
			_append_preview(lines, tones, &"walk", walk_scenario, current_walk, permanent)
	var before_all := combine(before_ids, infected)
	var after_all := combine(after_ids, infected)
	if context.has("next_infection_base"):
		var base := float(context["next_infection_base"])
		var minimum := float(context.get("minimum_infection", 5.0))
		var b := maxf(minimum, base * float(before_all["duration"]))
		var a := maxf(minimum, base * float(after_all["duration"]))
		if not is_equal_approx(a, b):
			lines.append(LocText.msg("Next new infection timer {before}s -> {after}s",
				{"before": LocText.number(b, 0, 1), "after": LocText.number(a, 0, 1)}))
			tones.append(TONE_NEUTRAL)
	if context.has("base_hit_penalty"):
		var base := float(context["base_hit_penalty"])
		var b := maxf(0.0, base + float(before_all["hit_penalty_add"]))
		var a := maxf(0.0, base + float(after_all["hit_penalty_add"]))
		if not is_equal_approx(a, b):
			lines.append(LocText.msg("Infecting hits while infected cost {after}s instead of {before}s",
				{"before": LocText.number(b, 0, 1), "after": LocText.number(a, 0, 1)}))
			tones.append(TONE_NEUTRAL)
	if context.has("base_immunity"):
		var base := float(context["base_immunity"])
		var b := base + float(before_all["hit_immunity_add"])
		var a := base + float(after_all["hit_immunity_add"])
		if not is_equal_approx(a, b):
			lines.append(LocText.msg("Hit immunity {before}s -> {after}s",
				{"before": LocText.number(b, 0, 2), "after": LocText.number(a, 0, 2)}))
			tones.append(TONE_NEUTRAL)
	# The run's actual normal collection radius (permanent skill tree bonus and
	# the 8 m cap included, exactly as shard_collection_radius applies them).
	var radius_before := meta_scaled_radius(MutationShardModel.PICKUP_RADIUS + float(before_all["shard_radius_add"]))
	var radius_after := meta_scaled_radius(MutationShardModel.PICKUP_RADIUS + float(after_all["shard_radius_add"]))
	if not is_equal_approx(radius_before, radius_after):
		lines.append(LocText.msg("Shard pickup radius {before}m -> {after}m",
			{"before": LocText.number(radius_before, 0, 2), "after": LocText.number(radius_after, 0, 2)}))
		tones.append(TONE_NEUTRAL)
	if int(after_all["shard_xp_percent"]) != int(before_all["shard_xp_percent"]):
		var other := int(context.get("shard_bonus_other", 0))
		lines.append(LocText.msg("Collected Shard XP bonus +{before}% -> +{after}%",
			{"before": other + int(before_all["shard_xp_percent"]), "after": other + int(after_all["shard_xp_percent"])}))
		tones.append(TONE_NEUTRAL)


static func _append_preview(lines: Array, tones: Array, kind: StringName, scenario: Variant,
		current_pair: Array, permanent_pair: Array) -> void:
	# See TRUTHFUL PREVIEWS: the current row, then (only when a temporary
	# effect makes them differ) the labelled permanent row.
	var current_before := float(current_pair[0])
	var current_after := float(current_pair[1])
	var permanent_before := float(permanent_pair[0])
	var permanent_after := float(permanent_pair[1])
	if is_equal_approx(current_before, current_after) and is_equal_approx(permanent_before, permanent_after):
		return
	lines.append(_preview_row(kind, scenario, current_before, current_after))
	tones.append(TONE_NEUTRAL)
	if not is_equal_approx(current_before, permanent_before) or not is_equal_approx(current_after, permanent_after):
		lines.append(LocText.msg("After the temporary bonuses end: {line}",
			{"line": _preview_row(kind, scenario, permanent_before, permanent_after)}))
		tones.append(TONE_CONDITION)


static func _preview_row(kind: StringName, scenario: Variant, before: float, after: float) -> Dictionary:
	if kind == &"interval":
		var times := {"before": LocText.number(before, 2, 3), "after": LocText.number(after, 2, 3)}
		if scenario == null:
			return LocText.msg("Attack interval {before}s -> {after}s", times)
		times["scenario"] = scenario
		return LocText.msg("Attack interval ({scenario}) {before}s -> {after}s", times)
	var values := {"before": LocText.number(before, 1, 2), "after": LocText.number(after, 1, 2)}
	if kind == &"walk":
		if scenario == null:
			return LocText.msg("Walk speed {before} -> {after} (Sand Step unchanged)", values)
		values["scenario"] = scenario
		return LocText.msg("Walk speed ({scenario}) {before} -> {after}", values)
	if scenario == null:
		return LocText.msg("Damage per hit {before} -> {after}", values)
	values["scenario"] = scenario
	return LocText.msg("Damage per hit ({scenario}) {before} -> {after}", values)


static func _interval_now(interval_now: Callable, stats: WeaponStats) -> float:
	# The current cooldown for these stats (rate blessing + floor) when the
	# live formula is supplied; otherwise the plain floored interval.
	if interval_now.is_valid():
		return float(interval_now.call(stats))
	return stats.interval


static func _damage_of(stats: WeaponStats, distance: String) -> float:
	if stats.near_radius > 0.0:
		if distance == "near":
			return stats.near_damage
		if distance == "far":
			return stats.far_damage
	return stats.damage


static func _scenario(conditional: bool, condition: bool, distance: String, radius_text: Dictionary) -> Variant:
	var distance_word: Variant = null
	if distance == "near":
		distance_word = LocText.msg("within {meters}m", {"meters": radius_text})
	elif distance == "far":
		distance_word = LocText.msg("beyond {meters}m", {"meters": radius_text})
	if conditional and distance_word != null:
		return LocText.msg("{condition}, {distance}", {"condition": _condition_word(condition), "distance": distance_word})
	if conditional:
		return _condition_word(condition)
	return distance_word


static func _condition_word(condition: bool) -> Dictionary:
	return LocText.msg("while infected") if condition else LocText.msg("while healthy")


static func _any_condition(ids: Array) -> bool:
	for raw: Variant in ids:
		var definition := get_definition(StringName(raw))
		if definition != null and definition.has_condition():
			return true
	return false


static func _any_distance(ids: Array) -> bool:
	for raw: Variant in ids:
		var definition := get_definition(StringName(raw))
		if definition != null and definition.has_distance_rule():
			return true
	return false


static func _percent(fraction: float) -> Dictionary:
	return LocText.number(absf(fraction) * 100.0, 0, 1)


# ---------------------------------------------------------------------- HUD --

func hud_lines() -> Array:
	# Compact identity block: "Human", or "Mutated 2/3" plus one name per
	# owned mutation; Plague Core shows whether its infected effects are on.
	if owned.is_empty():
		return [LocText.mark("Human")]
	var result: Array = [LocText.msg("Mutated {count}/{max}", {"count": owned.size(), "max": MAX_OWNED})]
	for id in owned:
		var definition := get_definition(id)
		if definition == null:
			continue
		if definition.has_condition():
			result.append(LocText.msg("{name} (active)" if infected else "{name} (inactive)",
				{"name": LocText.msg(definition.display_name)}))
		else:
			result.append(LocText.msg(definition.display_name))
	return result


# ----------------------------------------------------------------- snapshot --

func to_snapshot() -> Dictionary:
	# Version 2. The legacy keys ("recovered", "choice", "human") keep their
	# old meaning for older readers: "choice" is the first accepted mutation,
	# "human" when only declines happened, "" when nothing was decided.
	var outcomes := {}
	for index: Variant in resolved.keys():
		outcomes[str(index)] = String(resolved[index])
	var ids := PackedStringArray()
	for id in owned:
		ids.append(String(id))
	var offer := {}
	if not pending.is_empty():
		var offered := PackedStringArray()
		for id in offer_ids():
			offered.append(String(id))
		offer = {"token": offer_token(), "milestone": offer_milestone(), "ids": offered}
	var legacy := ""
	if not owned.is_empty():
		legacy = String(owned[0])
	elif resolved.values().has(DECLINE):
		legacy = String(HUMAN)
	return {"version": SNAPSHOT_VERSION, "owned": ids, "infected": infected, "recovered": recovered,
		"last_healed_episode": last_healed_episode, "due": due.duplicate(), "resolved": outcomes,
		"pending": offer, "offer_serial": offer_serial, "offer_seed": offer_seed,
		"choice": legacy, "human": is_human()}


func restore_snapshot(data: Dictionary) -> void:
	# Validated restore. Version 1 (single decision: "recovered" + "choice")
	# is ADAPTED: a valid mutation is owned and milestone 1 resolved; "human"
	# is a decline of milestone 1 ONLY (later milestones stay possible, as the
	# approved pool rules say); recovered + undecided leaves milestone 1 due.
	# Identity is always derived from the validated IDs, never from "human".
	owned.clear()
	due.clear()
	resolved.clear()
	pending = {}
	_cache_key = []
	recovered = data.get("recovered", false) == true
	last_healed_episode = 0
	if int(data.get("version", 1)) >= 2:
		_restore_v2(data)
	elif recovered:
		last_healed_episode = 1
		var id := StringName(str(data.get("choice", "")))
		if get_definition(id) != null:
			owned.append(id)
			resolved[0] = id
		elif id == HUMAN:
			resolved[0] = DECLINE
		else:
			due.append(0)
	identity_changed.emit()
	modifiers_changed.emit()


func _restore_v2(data: Dictionary) -> void:
	var ids: Variant = data.get("owned", [])
	if ids is Array or ids is PackedStringArray:
		for raw: Variant in ids:
			var id := StringName(str(raw))
			if get_definition(id) != null and not owned.has(id) and owned.size() < MAX_OWNED:
				owned.append(id)
	infected = data.get("infected", false) == true
	var seed_value: Variant = data.get("offer_seed", 0)
	offer_seed = int(seed_value) if (seed_value is int or seed_value is float) else 0
	var healed: Variant = data.get("last_healed_episode", 0)
	last_healed_episode = maxi(0, int(healed)) if (healed is int or healed is float) else 0
	var outcomes: Variant = data.get("resolved", {})
	if outcomes is Dictionary:
		for key: Variant in (outcomes as Dictionary).keys():
			var index := int(str(key))
			var outcome := StringName(str((outcomes as Dictionary)[key]))
			if index < 0 or index >= MILESTONE_EPISODES.size():
				continue
			if outcome == DECLINE or outcome == UNAVAILABLE or owned.has(outcome):
				resolved[index] = outcome
	var serial: Variant = data.get("offer_serial", 0)
	offer_serial = maxi(0, int(serial)) if (serial is int or serial is float) else 0
	var offer: Variant = data.get("pending", {})
	if offer is Dictionary and not (offer as Dictionary).is_empty():
		var index := int((offer as Dictionary).get("milestone", -1))
		var token := int((offer as Dictionary).get("token", 0))
		var offered: Array[StringName] = []
		var raw_ids: Variant = (offer as Dictionary).get("ids", [])
		if raw_ids is Array or raw_ids is PackedStringArray:
			for raw: Variant in raw_ids:
				var id := StringName(str(raw))
				if get_definition(id) != null and not owned.has(id) and not offered.has(id) and offered.size() < OFFER_SIZE:
					offered.append(id)
		if index >= 0 and index < MILESTONE_EPISODES.size() and not resolved.has(index) and token > 0 \
				and token <= offer_serial and not offered.is_empty() and not is_full():
			pending = {"token": token, "milestone": index, "episode": int(MILESTONE_EPISODES[index]), "ids": offered}
	var queued: Variant = data.get("due", [])
	if queued is Array:
		for raw: Variant in queued:
			var index := int(raw) if (raw is int or raw is float) else -1
			if index >= 0 and index < MILESTONE_EPISODES.size() and not resolved.has(index) and not due.has(index) \
					and offer_milestone() != index:
				due.append(index)
