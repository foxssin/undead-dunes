class_name OasisRewardModel
extends RefCounted

# ---------------------------------------------------------------------------
# OasisRewardModel: the pure MODEL behind the oasis reward POOL.
#
# WHO DOES WHAT
#   OasisModel        (pure)  opportunities, lifetime, cooldown, channel.
#   OasisField        (node)  site placement, visuals, drying, sounds.
#   OasisRewardModel  (this)  availability of the eleven options, the
#                             weighted draw, the FROZEN offer of three cards
#                             and the validated claim. No nodes, audio or UI.
#   OasisController           live facts and the three world SERVICES a claim
#                             may need (shard deposit, ground Cure, Resonance),
#                             feedback, the blessing push, flow.
#   OasisRewardMenu   (UI)    shows the cards, emits (token, option id).
#
# THE POOL (ids and tuning: OasisRewardRules)
#   instant   drink, supplies, fresh_insight ("Fresh Inspiration": one
#             ordinary bonus level), resonant_water, cleansing_spring,
#             offering. Shared progression: sharpened_sight
#             (+1 Insight rank) is REMOVED (OasisRewardRules.REMOVED_OPTIONS):
#             never available, never drawn; a stale claim for it is refused
#             as unknown and changes nothing
#   blessing  one option per OasisRewardRules.blessings entry (the ONE shared
#             blessing slot, BlessingState)
# AVAILABILITY (is_available) is decided from the RunState, the BlessingState
# and a plain `context` the controller builds:
#   drink             infected, or healthy with pouch room (healthy + full
#                     pouch is filtered out BEFORE drawing)
#   supplies          context.can_deposit and a context.site
#   fresh_insight     always (a live run)
#   resonant_water    context.resonance_ready
#   cleansing_spring  context.ground_cure_room and a context.site (a safe
#                     ground Cure must be producible WITHOUT replacing one)
#   offering          at least one carried Cure
#   mend_wounds       player health: the player is alive and BELOW full health
#                     (RunState.needs_healing); at full health it is filtered
#                     out BEFORE drawing, so a full-health draw consumes the
#                     reward stream exactly as before. The claim re-checks it
#                     (healed meanwhile to full: refused, card greyed out, no
#                     consumption without benefit, never a double heal)
#   blessings        has_effect(); an attack-rate blessing only when it
#                     shortens the UNBLESSED final interval above the weapon
#                     floor (context.interval / interval_floor), so it is
#                     judged as if it replaced the current blessing
# A weight of 0 (OasisRewardRules.option_weights) removes an option too.
#
# THE DRAW (create_offer, exactly once per completed channel)
#   1. one weighted pick among the available INSTANT options,
#   2. one weighted pick among the available BLESSING options,
#   3. weighted picks from every remaining available option (without
#      replacement) until there are CARD_COUNT cards; a genuinely empty
#      category is filled from the remaining pool,
#   4. a Fisher-Yates shuffle of the card positions.
# All randomness uses THIS model's own RandomNumberGenerator (the reward
# stream; seeded by the controller from the oasis seed, separate from the
# appearance/placement, Cure, gland and upgrade streams). Weights are
# relative, never probabilities.
#
# FROZEN OFFERS
# The ids, order, amounts (Supplies XP, costs), numeric previews, sites and
# the token are fixed when the offer is created. Until a valid claim (or
# cancel()) every create_offer() returns the SAME token and options, so
# reopening, focus moves, a language switch and rejected clicks never redraw,
# consume a random number or recalculate a value.
#
# CLAIMS (claim): validate, then apply, then clear
#   stale/unknown/disabled -> rejected, nothing changes, offer kept;
#   the option's MUTABLE condition is re-checked against the live state (a
#   card that no longer fits is greyed out, never silently swapped for
#   another reward) -> rejected, nothing changes;
#   at most ONE fallible world service runs FIRST (deposit, place Cure,
#   grant Resonance); if it refuses, nothing else happens; only then the
#   RunState/BlessingState effects that cannot fail; then the offer clears
#   (a second click finds a stale token).
# ---------------------------------------------------------------------------

const OPTION_DRINK := OasisRewardRules.OPTION_DRINK
const OPTION_SUPPLIES := OasisRewardRules.OPTION_SUPPLIES
const OPTION_FRESH_INSIGHT := OasisRewardRules.OPTION_FRESH_INSIGHT
const OPTION_RESONANT_WATER := OasisRewardRules.OPTION_RESONANT_WATER
const OPTION_CLEANSING_SPRING := OasisRewardRules.OPTION_CLEANSING_SPRING
const OPTION_OFFERING := OasisRewardRules.OPTION_OFFERING
# Player health: the HP heal card (see AVAILABILITY / CLAIMS).
const OPTION_MEND_WOUNDS := OasisRewardRules.OPTION_MEND_WOUNDS
# The REMOVED +1 Insight card (shared progression): kept only as a name so stale
# callers and tests can prove it is refused (see THE POOL).
const OPTION_SHARPENED_SIGHT := OasisRewardRules.OPTION_SHARPENED_SIGHT

const HealthScale := preload("res://scripts/combat/health_scale.gd")

const CATEGORY_INSTANT := &"instant"
const CATEGORY_BLESSING := &"blessing"
const CARD_COUNT := 3

# claim() outcomes.
const OUTCOME_HEALED := &"healed"
const OUTCOME_STORED := &"stored"
const OUTCOME_SUPPLIES := &"supplies"
const OUTCOME_LEVEL := &"level"
const OUTCOME_RESONANCE := &"resonance"
const OUTCOME_SPRING := &"spring"
const OUTCOME_OFFERING := &"offering"
const OUTCOME_BLESSING := &"blessing"
const OUTCOME_MENDED := &"mended"
const REJECT_NO_OFFER := &"no_offer"
const REJECT_STALE := &"stale"
const REJECT_UNKNOWN := &"unknown"
const REJECT_DISABLED := &"disabled"
const REJECT_INVALID := &"invalid"
const REJECT_SERVICE := &"service"

const MODE_HEAL := &"heal"
const MODE_STORE := &"store"
const MODE_DROP := &"drop"

# Resonant Water shows the shared Resonance numbers (ResonanceGlandModel).
const RESONANCE_RADIUS := 7.0
const RESONANCE_SECONDS := 30.0

# Presentation tones of a card's lines ("tones", parallel to "lines"; same
# values as ChoiceCard.TONE_*). Display metadata only.
const TONE_GOOD := &"good"
const TONE_BAD := &"bad"
const TONE_NEUTRAL := &"neutral"
const TONE_CONDITION := &"condition"
const TONE_UNAVAILABLE := &"unavailable"

var rules: OasisRewardRules
var rng := RandomNumberGenerator.new()
# Token of the CURRENT offer; 0 = no offer pending. Tokens never repeat.
var token: int = 0
var _last_token: int = 0
# The frozen cards in display order (CARD_COUNT while pending).
var options: Array[Dictionary] = []

# Statistics (telemetry/tests; never read by gameplay).
var offers_created: int = 0
var claimed: int = 0
var claimed_by: Dictionary = {}
var drawn_by: Dictionary = {}
var rejected: int = 0
var cancelled: int = 0
var rng_draws: int = 0
var supplies_xp_total: int = 0
var levels_granted: int = 0
var cures_traded: int = 0
# Player health: HP restored by claimed Mend Wounds cards (statistic).
var hp_mended: float = 0.0
var last_reject: StringName = &""


func _init(source_rules: OasisRewardRules = null, seed_value: int = 0) -> void:
	rules = (source_rules if source_rules != null else OasisRewardRules.new()).sanitized()
	if seed_value != 0:
		rng.seed = seed_value
	else:
		rng.randomize()


func has_offer() -> bool:
	return token != 0 and not options.is_empty()


static func supplies_xp_for(state: RunState, offer_rules: OasisRewardRules) -> int:
	# max(min, floor(fraction x FULL requirement of the CURRENT level)).
	var required := state.xp_required(state.level)
	return maxi(offer_rules.supplies_min_xp, floori(offer_rules.supplies_xp_fraction * float(required)))


func category_of(option: StringName) -> StringName:
	return CATEGORY_INSTANT if OasisRewardRules.INSTANT_OPTIONS.has(option) else CATEGORY_BLESSING


func is_known(option: StringName) -> bool:
	return rules.option_ids().has(option)


# ------------------------------------------------------------ availability --

func is_available(option: StringName, state: RunState, _blessing_state: BlessingState, context: Dictionary) -> bool:
	# See AVAILABILITY. Pure: reads only its arguments. A running blessing
	# never makes a blessing card unavailable (the same id refreshes, another
	# replaces), so the slot itself is not consulted here.
	if state == null or state.expired:
		return false
	match option:
		OPTION_DRINK:
			return state.is_infected() or state.cures < state.get_capacity()
		OPTION_SUPPLIES:
			return bool(context.get("can_deposit", false)) and context.get("site", null) is Vector3
		OPTION_FRESH_INSIGHT:
			return true
		OPTION_RESONANT_WATER:
			return bool(context.get("resonance_ready", false))
		OPTION_CLEANSING_SPRING:
			return bool(context.get("ground_cure_room", false)) and context.get("site", null) is Vector3
		OPTION_OFFERING:
			return state.cures > 0
		OPTION_MEND_WOUNDS:
			return state.needs_healing()
	if OasisRewardRules.REMOVED_OPTIONS.has(option):
		return false
	var definition := rules.get_blessing(option)
	if definition == null or not definition.has_effect():
		return false
	return blessing_is_effective(definition, context)


static func blessing_is_effective(definition: BlessingDefinition, context: Dictionary) -> bool:
	# An attack-rate blessing must shorten the UNBLESSED final interval (the
	# Player's attack-rate blessing never enters WeaponStats.interval, so the
	# comparison is exactly "as if it replaced the current blessing").
	if definition.kind == BlessingDefinition.KIND_ATTACK_RATE and context.has("interval"):
		var interval := float(context["interval"])
		var after := BlessingState.blessed_interval(interval, definition.get_multiplier(),
			float(context.get("interval_floor", 0.0)))
		return after < interval and not is_equal_approx(after, interval)
	return true


func available_options(state: RunState, blessing_state: BlessingState, context: Dictionary) -> Array[StringName]:
	# Every option that may be DRAWN now (available and weight > 0), in the
	# stable pool order.
	var result: Array[StringName] = []
	for option in rules.option_ids():
		if rules.weight_of(option) > 0.0 and is_available(option, state, blessing_state, context):
			result.append(option)
	return result


# -------------------------------------------------------------------- offer --

func create_offer(state: RunState, blessing_state: BlessingState, context: Dictionary = {}) -> int:
	# Returns the token of the pending offer, creating (and drawing) it only
	# if none is pending (see FROZEN OFFERS). context (all optional):
	#   "interval", "interval_floor"  the unblessed final weapon interval
	#   "walk_speed"                  walk speed without a walk blessing
	#   "damage"                      attack damage without a damage blessing
	#   "can_deposit", "site"         Supplies (shard ledger open, the oasis)
	#   "ground_cure_room"            Cleansing Spring (free ground capacity)
	#   "resonance_ready", "resonance_remaining"  Resonant Water
	if has_offer():
		return token
	var picks := draw(available_options(state, blessing_state, context))
	_last_token += 1
	token = _last_token
	offers_created += 1
	options.clear()
	for option in picks:
		options.append(_build_option(option, state, blessing_state, context))
		drawn_by[option] = int(drawn_by.get(option, 0)) + 1
	return token


func draw(available: Array[StringName]) -> Array[StringName]:
	# See THE DRAW. Consumes this model's rng only.
	var remaining: Array[StringName] = available.duplicate()
	var picks: Array[StringName] = []
	for category in [CATEGORY_INSTANT, CATEGORY_BLESSING]:
		var candidates: Array[StringName] = []
		for option in remaining:
			if category_of(option) == category:
				candidates.append(option)
		if candidates.is_empty():
			continue
		var pick := _weighted_pick(candidates)
		picks.append(pick)
		remaining.erase(pick)
	while picks.size() < CARD_COUNT and not remaining.is_empty():
		var pick := _weighted_pick(remaining)
		picks.append(pick)
		remaining.erase(pick)
	for index in range(picks.size() - 1, 0, -1):
		var other := rng.randi_range(0, index)
		rng_draws += 1
		var held := picks[index]
		picks[index] = picks[other]
		picks[other] = held
	return picks


func get_option(option: StringName) -> Dictionary:
	for entry in options:
		if StringName(entry.get("id", &"")) == option:
			return entry
	return {}


func option_ids() -> Array[StringName]:
	# The current offer's ids in card order (empty without an offer).
	var ids: Array[StringName] = []
	for entry in options:
		ids.append(StringName(entry.get("id", &"")))
	return ids


func is_kind_enabled(option: StringName) -> bool:
	return bool(get_option(option).get("enabled", false))


func cancel() -> void:
	# The run ended (or the scene is leaving) with an offer still open.
	if has_offer():
		cancelled += 1
	_clear()


# -------------------------------------------------------------------- claim --

func claim(claim_token: int, option_id: StringName, state: RunState, blessing_state: BlessingState,
		live: Dictionary = {}, services: Dictionary = {}) -> Dictionary:
	# Applies ONE card (see CLAIMS). `live` holds the same keys as the offer
	# context, re-queried NOW by the caller. `services` (Callables):
	#   "deposit_shards"  func(xp: int, site: Vector3) -> int (record id)
	#   "place_cure"      func(site: Vector3) -> bool
	#   "grant_resonance" func() -> bool
	# Returns {"ok", "outcome", "option", "xp", "levels", "blessing",
	# "blessing_result", "pickup"}; on a rejection "outcome" names the reason
	# and NOTHING changed (the same offer stays pending).
	if not has_offer():
		return _reject(REJECT_NO_OFFER)
	if claim_token != token:
		return _reject(REJECT_STALE)
	var option := get_option(option_id)
	if option.is_empty():
		return _reject(REJECT_UNKNOWN)
	if not bool(option.get("enabled", false)):
		return _reject(REJECT_DISABLED)
	if not _still_valid(option, state, blessing_state, live, services):
		# The card no longer fits the live state: greyed out for the redraw,
		# never replaced by another reward; the other cards stay valid.
		_disable(option)
		return _reject(REJECT_INVALID)
	var result := {"ok": true, "outcome": &"", "option": option_id, "xp": 0, "levels": 0, "blessing": null,
		"blessing_result": &"", "pickup": &""}
	var site: Vector3 = option.get("site", Vector3.ZERO)
	match option_id:
		OPTION_DRINK:
			if StringName(option.get("mode", &"")) == MODE_HEAL:
				state.collect_cure(float(option.get("immunity", rules.drink_immunity_seconds)))
				result["outcome"] = OUTCOME_HEALED
			else:
				state.collect_cure()
				result["outcome"] = OUTCOME_STORED
		OPTION_SUPPLIES:
			var amount := int(option.get("xp", 0))
			var record := int((services["deposit_shards"] as Callable).call(amount, site))
			if record <= 0:
				return _reject(REJECT_SERVICE)
			result["xp"] = amount
			result["outcome"] = OUTCOME_SUPPLIES
			supplies_xp_total += amount
		OPTION_FRESH_INSIGHT:
			state.grant_bonus_level()
			result["levels"] = 1
			result["outcome"] = OUTCOME_LEVEL
			levels_granted += 1
		OPTION_RESONANT_WATER:
			if not bool((services["grant_resonance"] as Callable).call()):
				return _reject(REJECT_SERVICE)
			result["outcome"] = OUTCOME_RESONANCE
		OPTION_CLEANSING_SPRING:
			if not bool((services["place_cure"] as Callable).call(site)):
				return _reject(REJECT_SERVICE)
			if StringName(option.get("mode", &"")) == MODE_HEAL:
				# The ordinary Cure heal: real recovery once, normal immunity.
				state.collect_cure()
				result["pickup"] = OUTCOME_HEALED
			result["outcome"] = OUTCOME_SPRING
		OPTION_OFFERING:
			state.trade_stored_cure()
			state.grant_bonus_level()
			result["levels"] = 1
			result["outcome"] = OUTCOME_OFFERING
			levels_granted += 1
			cures_traded += 1
		OPTION_MEND_WOUNDS:
			# Validated just above (_still_valid: still below full health), so
			# this heal always gains something; capped at the maximum.
			var gained := state.heal_hp(float(option.get("heal", rules.mend_hp)))
			result["healed"] = gained
			result["outcome"] = OUTCOME_MENDED
			hp_mended += gained
		_:
			var definition: BlessingDefinition = option.get("blessing", null)
			result["blessing_result"] = blessing_state.apply(definition)
			result["blessing"] = blessing_state.active
			result["outcome"] = OUTCOME_BLESSING
	claimed += 1
	claimed_by[option_id] = int(claimed_by.get(option_id, 0)) + 1
	_clear()
	return result


func snapshot() -> Dictionary:
	return {
		"offers_created": offers_created,
		"claimed": claimed,
		"claimed_by": claimed_by.duplicate(),
		"drawn_by": drawn_by.duplicate(),
		"rejected": rejected,
		"last_reject": last_reject,
		"cancelled": cancelled,
		"rng_draws": rng_draws,
		"supplies_xp": supplies_xp_total,
		"levels": levels_granted,
		"cures_traded": cures_traded,
		"pending": has_offer(),
		"token": token,
		"options": option_ids(),
	}


# ---------------------------------------------------------------- internals --

func _clear() -> void:
	token = 0
	options.clear()


func _reject(reason: StringName) -> Dictionary:
	rejected += 1
	last_reject = reason
	return {"ok": false, "outcome": reason, "option": &"", "xp": 0, "levels": 0, "blessing": null,
		"blessing_result": &"", "pickup": &""}


func _disable(option: Dictionary) -> void:
	if not bool(option.get("enabled", false)):
		return
	option["enabled"] = false
	var lines: Array = option.get("lines", [])
	var tones: Array = option.get("tones", [])
	lines.append(LocText.msg("No longer available. Choose another gift."))
	tones.append(TONE_UNAVAILABLE)
	option["lines"] = lines
	option["tones"] = tones


func _weighted_pick(candidates: Array[StringName]) -> StringName:
	var total := 0.0
	for option in candidates:
		total += rules.weight_of(option)
	var roll := rng.randf() * total
	rng_draws += 1
	var running := 0.0
	for option in candidates:
		running += rules.weight_of(option)
		if roll < running:
			return option
	return candidates[candidates.size() - 1]


func _still_valid(option: Dictionary, state: RunState, blessing_state: BlessingState, live: Dictionary,
		services: Dictionary) -> bool:
	if state == null or state.expired:
		return false
	var mode := StringName(option.get("mode", &""))
	match StringName(option.get("id", &"")):
		OPTION_DRINK:
			if mode == MODE_HEAL:
				return state.is_infected()
			return not state.is_infected() and state.cures < state.get_capacity()
		OPTION_SUPPLIES:
			return bool(live.get("can_deposit", false)) and _has_service(services, "deposit_shards") \
				and option.get("site", null) is Vector3
		OPTION_FRESH_INSIGHT:
			return true
		OPTION_RESONANT_WATER:
			return bool(live.get("resonance_ready", false)) and _has_service(services, "grant_resonance")
		OPTION_CLEANSING_SPRING:
			if (mode == MODE_HEAL) != state.is_infected():
				return false
			return bool(live.get("ground_cure_room", false)) and _has_service(services, "place_cure") \
				and option.get("site", null) is Vector3
		OPTION_OFFERING:
			return state.cures > 0 and not state.is_infected()
		OPTION_MEND_WOUNDS:
			return state.needs_healing()
	if OasisRewardRules.REMOVED_OPTIONS.has(StringName(option.get("id", &""))):
		return false
	return blessing_state != null and option.get("blessing", null) is BlessingDefinition


static func _has_service(services: Dictionary, key: String) -> bool:
	var service: Variant = services.get(key, null)
	return service is Callable and (service as Callable).is_valid()


func _build_option(option: StringName, state: RunState, blessing_state: BlessingState, context: Dictionary) -> Dictionary:
	# Titles/lines are LocText descriptors (frozen numbers, translated when
	# the menu draws), never pre-translated strings. "tones" is the parallel
	# PRESENTATION metadata of every line (see TONE_*): the menu colours a
	# benefit, a cost, a condition and plain context differently, so a cost
	# can never hide behind a favourable number. Tones never affect a claim.
	var entry := {"id": option, "kind": option, "category": category_of(option), "enabled": true, "lines": []}
	var lines: Array = []
	var tones: Array = []
	match option:
		OPTION_DRINK:
			entry["title"] = LocText.msg("DRINK DEEPLY")
			if state.is_infected():
				entry["mode"] = MODE_HEAL
				entry["immunity"] = rules.drink_immunity_seconds
				_line(lines, tones, TONE_GOOD, LocText.msg("Cleanse the infection now"))
				_line(lines, tones, TONE_GOOD, LocText.msg("Then {seconds}s of hit immunity",
					{"seconds": _seconds(rules.drink_immunity_seconds)}))
			else:
				entry["mode"] = MODE_STORE
				_line(lines, tones, TONE_GOOD, LocText.msg("+1 cure flask (pouch {before} -> {after} of {capacity})",
					{"before": state.cures, "after": state.cures + 1, "capacity": state.get_capacity()}))
		OPTION_SUPPLIES:
			var amount := supplies_xp_for(state, rules)
			entry["title"] = LocText.msg("SCAVENGE SUPPLIES")
			entry["xp"] = amount
			entry["site"] = context.get("site", Vector3.ZERO)
			_line(lines, tones, TONE_GOOD, LocText.msg("Mutation Shards worth {xp} XP appear at the oasis",
				{"xp": LocText.number(amount, 0, 0)}))
			_line(lines, tones, TONE_CONDITION, LocText.msg("Walk over them to collect ({percent}% of level {level}'s requirement)",
				{"percent": roundi(rules.supplies_xp_fraction * 100.0), "level": state.level}))
			if state.xp + amount >= state.xp_to_next_level():
				_line(lines, tones, TONE_GOOD, LocText.msg("Enough for a level-up once collected!"))
		OPTION_FRESH_INSIGHT:
			# Shared progression: the visible name says what it is (an ordinary level,
			# not perception); the stable id fresh_insight is unchanged.
			entry["title"] = LocText.msg("FRESH INSPIRATION")
			_line(lines, tones, TONE_GOOD, LocText.msg("+1 level now, with a normal upgrade choice"))
		OPTION_RESONANT_WATER:
			entry["title"] = LocText.msg("RESONANT WATER")
			entry["seconds"] = RESONANCE_SECONDS
			_line(lines, tones, TONE_GOOD, LocText.msg("Mutation Shards, usable Cures and Resonance Glands fly to you from {radius}m away for {seconds}s",
				{"radius": _seconds(RESONANCE_RADIUS), "seconds": roundi(RESONANCE_SECONDS)}))
			var running := float(context.get("resonance_remaining", 0.0))
			if is_finite(running) and running > 0.0:
				_line(lines, tones, TONE_CONDITION, LocText.msg("Refreshes your Resonance ({remaining}s left) to {seconds}s (no stacking)",
					{"remaining": ceili(running), "seconds": roundi(RESONANCE_SECONDS)}))
			# Resonance has its own timer outside the ONE blessing slot.
			if blessing_state != null and blessing_state.is_active():
				_line(lines, tones, TONE_NEUTRAL, LocText.msg("Separate from blessings: your {blessing} stays active",
					{"blessing": LocText.msg(blessing_state.active.display_name)}))
		OPTION_CLEANSING_SPRING:
			entry["title"] = LocText.msg("CLEANSING SPRING")
			entry["site"] = context.get("site", Vector3.ZERO)
			if state.is_infected():
				entry["mode"] = MODE_HEAL
				_line(lines, tones, TONE_GOOD, LocText.msg("Cleanse the infection now"))
				_line(lines, tones, TONE_GOOD, LocText.msg("+{seconds}s hit immunity, like a cure",
					{"seconds": _seconds(state.rules.hit_immunity_seconds)}))
			else:
				entry["mode"] = MODE_DROP
			_line(lines, tones, TONE_GOOD if not state.is_infected() else TONE_CONDITION,
				LocText.msg("A Cure appears at the oasis: walk over it to collect it"))
			if not state.is_infected() and state.cures >= state.get_capacity():
				_line(lines, tones, TONE_CONDITION, LocText.msg("Your pouch is full ({cures}/{capacity}): the Cure waits on the ground",
					{"cures": state.cures, "capacity": state.get_capacity()}))
		OPTION_OFFERING:
			entry["title"] = LocText.msg("OFFERING")
			entry["cost"] = 1
			_line(lines, tones, TONE_BAD, LocText.msg("Give up 1 stored Cure (pouch {before} -> {after} of {capacity})",
				{"before": state.cures, "after": state.cures - 1, "capacity": state.get_capacity()}))
			_line(lines, tones, TONE_GOOD, LocText.msg("+1 level now, with a normal upgrade choice"))
		OPTION_MEND_WOUNDS:
			# Player health: the frozen heal amount and the real before -> after health
			# at the offer (the claim heals from the LIVE health, capped).
			entry["title"] = LocText.msg("MEND WOUNDS")
			entry["heal"] = rules.mend_hp
			var after := minf(state.max_hp, state.hp + rules.mend_hp)
			_line(lines, tones, TONE_GOOD, LocText.msg("+{heal} health now ({before} -> {after} of {max})",
				{"heal": HealthScale.display_amount(rules.mend_hp), "before": HealthScale.display_amount(state.hp),
				"after": HealthScale.display_amount(after), "max": HealthScale.display_amount(state.max_hp)}))
			_line(lines, tones, TONE_CONDITION, LocText.msg("Heals wounds only: the infection and your Cures are unchanged"))
		_:
			var definition := rules.get_blessing(option)
			entry["blessing"] = definition
			# Letter case belongs to the translator: the upper-case title is its
			# own catalog entry per blessing name.
			entry["title"] = LocText.msg("DESERT BLESSING: {blessing}",
				{"blessing": LocText.msg(definition.display_name.to_upper())})
			_line(lines, tones, TONE_GOOD, definition.describe_effect_msg())
			var preview := preview_msg(definition, context)
			if not preview.is_empty():
				_line(lines, tones, TONE_NEUTRAL, preview)
			var detail := detail_msg(definition, state)
			if not detail.is_empty():
				_line(lines, tones, TONE_CONDITION, detail)
			if blessing_state != null:
				var replacement := blessing_state.replacement_msg(definition)
				if not replacement.is_empty():
					# Replacing a DIFFERENT running blessing loses it (a cost);
					# refreshing the same one only resets its timer/charges.
					var refresh := blessing_state.get_active_id() == definition.id
					_line(lines, tones, TONE_CONDITION if refresh else TONE_BAD, replacement)
	entry["lines"] = lines
	entry["tones"] = tones
	return entry


static func _line(lines: Array, tones: Array, tone: StringName, line: Variant) -> void:
	lines.append(line)
	tones.append(tone)


static func preview_line(definition: BlessingDefinition, context: Dictionary) -> String:
	# Rendered (current language) form of preview_msg(); "" when unknown.
	var descriptor := preview_msg(definition, context)
	return "" if descriptor.is_empty() else LocText.render(descriptor)


static func preview_msg(definition: BlessingDefinition, context: Dictionary) -> Dictionary:
	# Real before/after numbers for the current character, if known, as a
	# frozen LocText descriptor ({} when there is nothing to preview). Every
	# "before" is UNBLESSED, so a running blessing never compounds here.
	# Numbers are frozen LocText.number() params with FIXED decimals: English
	# reads exactly as before ("0.65s", "8.0"), German/Polish get the decimal
	# comma at display time.
	if definition.kind == BlessingDefinition.KIND_MOVE_SPEED and context.has("walk_speed"):
		var speed := float(context["walk_speed"])
		return LocText.msg("Walk speed {before} -> {after} (Sand Step unchanged)",
			{"before": LocText.number(speed, 1, 1), "after": LocText.number(speed * definition.get_multiplier(), 1, 1)})
	if definition.kind == BlessingDefinition.KIND_ATTACK_RATE and context.has("interval"):
		var interval := float(context["interval"])
		var floor_value := float(context.get("interval_floor", 0.0))
		var after := BlessingState.blessed_interval(interval, definition.get_multiplier(), floor_value)
		if is_equal_approx(after, interval):
			return LocText.msg("Attack interval {interval}s (already at the weapon's limit)",
				{"interval": LocText.number(interval, 2, 2)})
		return LocText.msg("Attack interval {before}s -> {after}s",
			{"before": LocText.number(interval, 2, 2), "after": LocText.number(after, 2, 2)})
	if definition.kind == BlessingDefinition.KIND_WEAPON_DAMAGE and context.has("damage"):
		# x100 enemy-health unit: the same 1..2 decimals as the upgrade cards
		# ("100.0 -> 125.0" instead of the old two-decimal "1.00 -> 1.25").
		var damage := float(context["damage"])
		return LocText.msg("Damage per hit {before} -> {after}",
			{"before": LocText.number(damage, 1, 2), "after": LocText.number(damage * definition.get_multiplier(), 1, 2)})
	if definition.kind == BlessingDefinition.KIND_HIT_IMMUNITY and context.has("hit_immunity"):
		# "before" is the UNBLESSED composed value (base + mutation offsets);
		# the addition is applied once on top, exactly like RunState.
		var immunity := float(context["hit_immunity"])
		var added := definition.sanitized().immunity_seconds
		return LocText.msg("Hit immunity after an accepted hit {before}s -> {after}s",
			{"before": LocText.number(immunity, 0, 1), "after": LocText.number(immunity + added, 0, 1)})
	return {}


static func detail_msg(definition: BlessingDefinition, state: RunState) -> Dictionary:
	# The rule a player must know besides the numbers ({} when none).
	if definition.kind == BlessingDefinition.KIND_INFECTION_SLOW:
		var penalty := state.get_extra_hit_penalty() if state != null else 5.0
		# Player-health wording: only INFECTING hits cost countdown seconds.
		return LocText.msg("Infecting hits while infected still cost {seconds}s; also slows a later infection",
			{"seconds": _seconds(penalty)})
	if definition.kind == BlessingDefinition.KIND_WARD:
		# The ward lengthens the immunity only; every hit's HP damage stays.
		return LocText.msg("Health damage, infection and hit penalties still apply. No time limit.")
	if definition.kind == BlessingDefinition.KIND_SHARD_XP:
		return LocText.msg("Only shards collected while it lasts; not chests or levels")
	if definition.kind == BlessingDefinition.KIND_HIT_IMMUNITY:
		return LocText.msg("Only after hits that land; health damage, infection and hit penalties still apply")
	return {}


static func _seconds(value: float) -> Dictionary:
	# "4" / "1.5" in English, "1,5" in German/Polish (rendered at display).
	return LocText.number(value, 0, 1)
