extends RefCounted

# ---------------------------------------------------------------------------
# RewardPresentationModel: pure view models and the timing plan of the reward
# reveal (Reward Presentation). No nodes, audio or autoload identifiers; the
# view renders the returned source messages / LocText descriptors in the
# CURRENT language every time it draws (a language switch re-renders, never
# replays or re-grants).
#
# CHEST SUMMARY (chest_view): one card per benefit the payout ACTUALLY
# produced, read from RewardChestController's `opened` outcome. Nothing is
# selectable and nothing is invented:
#   slot      RETIRED (shared progression): no chest grants a run Cure slot,
#             so no slot card is ever built (a legacy outcome flag is ignored)
#   levels    "+1 Level" / "+{count} Levels" with the XP the level filled
#   currency  "+{coins} Coins, +{points} Skill Points" with the amounts the
#             run ACTUALLY credited for a trial claim (the Cistern chest);
#             nothing for a refused claim. Coin Rewards: "Boss Spoils" /
#             "+{coins} Coins" with the boss Coins ACTUALLY credited
#             (outcome "boss_coins"); nothing for a refused claim
#   cures     one card per paid Cure with its REAL result: healed
#             ("The Cure cleansed your infection"), stored ("Cure stored
#             (n/capacity)") or full ("Cure pouch full (n/capacity) - the Cure
#             was left on the ground"); an ENDED result shows nothing
#   blessing  its name and effect plus gained / refreshed / replaced <old> /
#             could not be granted
#   hint      "More rewards remain in this chest. Open it again." only while
#             the merged chest really still owes something
# Context: BOSS REWARD for boss producers, otherwise REWARD CHEST. The title
# is "RELIC UNCOVERED". No rarity, no stat that the outcome does not hold.
#
# UNLOCK NOTICE (unlock_view): WORLD / ULTIMATE / CHARACTER UNLOCKED, the
# content name, the reason, an IN DEVELOPMENT badge plus "Unlocked for a
# future update." for an unready world (no play action exists anywhere in
# the reveal), and the bundled related achievement strip.
#
# CONTINUE: "Continue to upgrade" only when the very next step is a queued
# level-up choice (NEXT_UPGRADE); otherwise "Continue".
#
# TIMING (seconds of modal-owned time, see card_times / reveal_seconds)
#   chest   0.00 intro + buildup (open cue) -> BUILDUP 0.55 light burst (reveal
#           chime) -> cards from 0.60, staggered <= 0.20 s (tighter for more
#           cards), each fading in 0.25 s; fully revealed after 1.0 s
#           (MIN_REVEAL_SECONDS) to 1.3 s (MAX_REVEAL_SECONDS)
#   unlock  0.00 stinger + buildup -> 0.45 burst -> strip/notes fade in;
#           fully revealed at 1.0 s
# CUES (cue_plan): chest = open + reveal + at most MAX_CARD_CUES card ticks
# (never for the first card, which lands on the chime); unlock = one stinger.
# A bounded list: never per frame, letter or mesh.
# ---------------------------------------------------------------------------

const Queue := preload("res://scripts/rewards/reward_presentation_queue.gd")

const NEXT_RESUME := &"resume"
const NEXT_REVEAL := &"reveal"
const NEXT_MUTATION := &"mutation"
const NEXT_UPGRADE := &"upgrade"

const TONE_GOOD := &"good"
const TONE_INFO := &"info"
const TONE_WARN := &"warn"

# Producers whose chest is a boss reward (RewardChestController sources).
const BOSS_SOURCES: Array[StringName] = [&"scheduled_boss", &"hunter_boss", &"optional_boss", &"timed_finale"]

# Stable art ids (RewardArtwork, scripts/definitions/reward_artwork.gd; see README.md "Reward chests").
const ART_CHEST_REWARD := &"chest.reward"
const ART_CHEST_BOSS := &"chest.boss"
const ART_CARD_LEVEL := &"card.level"
const ART_CARD_CURE_HEALED := &"card.cure_healed"
const ART_CARD_CURE_STORED := &"card.cure_stored"
const ART_CARD_CURE_FULL := &"card.cure_full"
const ART_CARD_CURE_SLOT := &"card.cure_slot"
const ART_CARD_BLESSING := &"card.blessing"
# Shared progression: the trial claim's currency card (an empty reserved art slot
# until an artist assigns one, like every other card).
const ART_CARD_CURRENCY := &"card.currency"

const CUE_CHEST_OPEN := &"reward_chest_open"
const CUE_REVEAL := &"reward_reveal"
const CUE_CARD := &"reward_card"
const CUE_UNLOCK := &"reward_unlock"
const CUE_IDS: Array[StringName] = [CUE_CHEST_OPEN, CUE_REVEAL, CUE_CARD, CUE_UNLOCK]

const INTRO_SECONDS := 0.18
const CHEST_BUILDUP_SECONDS := 0.55
const UNLOCK_BUILDUP_SECONDS := 0.45
const CARD_DELAY := 0.05
const CARD_FADE_SECONDS := 0.25
const MAX_STAGGER := 0.2
const MIN_REVEAL_SECONDS := 1.0
const MAX_REVEAL_SECONDS := 1.3
const UNLOCK_REVEAL_SECONDS := 1.0
const MAX_CARD_CUES := 3
# Hero light (light_at): burst decay and the calm shimmer level afterwards.
const BURST_SECONDS := 0.25
const CALM_LIGHT := 0.55
# Pickup results (RunState.PICKUP_*), named here so this model stays pure.
const PICKUP_HEALED := &"healed"
const PICKUP_STORED := &"stored"
const PICKUP_FULL := &"full"
# BlessingState results.
const BLESSING_GRANTED := &"granted"
const BLESSING_REFRESHED := &"refreshed"
const BLESSING_REPLACED := &"replaced"
const BLESSING_REJECTED := &"rejected"


# ------------------------------------------------------------------- chest --

static func chest_entry(chest_id: int, epoch: int, payout_index: int) -> Dictionary:
	# The pending reservation offered BEFORE the payout effects run.
	return {"key": "chest:%d:%d:%d" % [epoch, chest_id, payout_index], "scope": Queue.SCOPE_RUN,
		"kind": Queue.KIND_CHEST, "epoch": epoch, "chest_id": chest_id, "pending": true}


static func chest_cards(outcome: Dictionary) -> Array[Dictionary]:
	var cards: Array[Dictionary] = []
	# Shared progression: no slot card (see CHEST SUMMARY).
	var levels := int(outcome.get("levels", 0))
	if levels > 0:
		var lines: Array = []
		if levels == 1:
			lines.append(LocText.msg("combat.bonus_level_gained"))
		else:
			lines.append(LocText.msg("combat.count_bonus_levels_gained", {"count": levels}))
		var xp := int(outcome.get("xp", 0))
		if xp > 0:
			lines.append(LocText.msg("pursuer.plus_xp_xp", {"xp": xp}))
		var title: Variant = LocText.msg("pursuer.plus_1_level") if levels == 1 else LocText.msg("pursuer.plus_count_levels", {"count": levels})
		cards.append(_card(ART_CARD_LEVEL, title, lines, TONE_GOOD))
	var details: Array = outcome.get("cure_details", [])
	if details.is_empty():
		# Older outcome without details: the bare results (no counts invented).
		for raw: Variant in outcome.get("cures", []):
			details.append({"result": StringName(raw), "cures": -1, "capacity": -1})
	for raw_detail: Variant in details:
		if not (raw_detail is Dictionary):
			continue
		var card := _cure_card(raw_detail as Dictionary)
		if not card.is_empty():
			cards.append(card)
	var coins := int(outcome.get("coins", 0))
	var points := int(outcome.get("points", 0))
	if coins > 0 or points > 0:
		cards.append(_card(ART_CARD_CURRENCY, LocText.msg("shared.cistern_spoils"),
			[LocText.msg("shared.plus_coins_coins_points_skill", {"coins": coins, "points": points})], TONE_GOOD))
	# Coin Rewards: the boss Coins the run ACTUALLY credited for this chest.
	var boss_coins := int(outcome.get("boss_coins", 0))
	if boss_coins > 0:
		cards.append(_card(ART_CARD_CURRENCY, LocText.msg("shared.boss_spoils"),
			[LocText.msg("shared.plus_coins_coins", {"coins": boss_coins})], TONE_GOOD))
	var blessing: Variant = outcome.get("blessing_definition", null)
	if blessing is BlessingDefinition:
		cards.append(_blessing_card(blessing as BlessingDefinition, StringName(outcome.get("blessing_result", &"")),
			String(outcome.get("blessing_replaced", ""))))
	return cards


static func chest_view(entry: Dictionary, next_step: StringName) -> Dictionary:
	var outcome: Dictionary = entry.get("outcome", {})
	var boss := BOSS_SOURCES.has(StringName(outcome.get("source", entry.get("source", &""))))
	var hint: Variant = ""
	if bool(outcome.get("remaining", false)):
		hint = LocText.msg("combat.more_rewards_remain_in_this")
	var no_related: Array[Dictionary] = []
	return {"kind": Queue.KIND_CHEST, "eyebrow": LocText.mark("pursuer.boss_reward") if boss else LocText.mark("pursuer.reward_chest"),
		"title": LocText.mark("pursuer.relic_uncovered"), "badge": "", "subtitle": "", "notes": [],
		"cards": chest_cards(outcome), "related": no_related, "hint": hint, "continue": continue_label(next_step),
		"hero_art_key": ART_CHEST_BOSS if boss else ART_CHEST_REWARD, "hero_definition_art": null,
		"buildup": CHEST_BUILDUP_SECONDS}


static func _cure_card(detail: Dictionary) -> Dictionary:
	var result := StringName(detail.get("result", &""))
	var cures := int(detail.get("cures", -1))
	var capacity := int(detail.get("capacity", -1))
	match result:
		PICKUP_HEALED:
			return _card(ART_CARD_CURE_HEALED, LocText.msg("combat.cure"), [LocText.msg("combat.cure_cleansed_your_infection")], TONE_GOOD)
		PICKUP_STORED:
			if cures < 0 or capacity < 0:
				return _card(ART_CARD_CURE_STORED, LocText.msg("combat.cure"), [LocText.msg("pursuer.cure_stored")], TONE_GOOD)
			return _card(ART_CARD_CURE_STORED, LocText.msg("combat.cure"),
				[LocText.msg("combat.cure_stored_cures_capacity", {"cures": cures, "capacity": capacity})], TONE_GOOD)
		PICKUP_FULL:
			if cures < 0 or capacity < 0:
				return _card(ART_CARD_CURE_FULL, LocText.msg("combat.cure"),
					[LocText.msg("pursuer.cure_pouch_full_cure_was")], TONE_WARN)
			return _card(ART_CARD_CURE_FULL, LocText.msg("combat.cure"),
				[LocText.msg("combat.cure_pouch_full_cures_capacity",
					{"cures": cures, "capacity": capacity})], TONE_WARN)
	return {}


static func _blessing_card(blessing: BlessingDefinition, result: StringName, replaced_name: String) -> Dictionary:
	var lines: Array = [blessing.describe_effect_msg()]
	var tone := TONE_GOOD
	match result:
		BLESSING_GRANTED:
			lines.append(LocText.msg("pursuer.blessing_gained"))
		BLESSING_REFRESHED:
			lines.append(LocText.msg("pursuer.blessing_refreshed_no_stacking"))
		BLESSING_REPLACED:
			if replaced_name.is_empty():
				lines.append(LocText.msg("pursuer.blessing_gained"))
			else:
				lines.append(LocText.msg("pursuer.replaced_blessing", {"blessing": LocText.msg(replaced_name)}))
		_:
			lines.append(LocText.msg("pursuer.this_blessing_could_not_be"))
			tone = TONE_WARN
	var card := _card(ART_CARD_BLESSING, LocText.msg(blessing.display_name), lines, tone)
	card["definition_art"] = blessing.artwork
	return card


static func _card(art_key: StringName, title: Variant, lines: Array, tone: StringName) -> Dictionary:
	return {"art_key": art_key, "definition_art": null, "title": title, "lines": lines, "tone": tone}


# ------------------------------------------------------------------ unlock --

static func unlock_view(entry: Dictionary, next_step: StringName) -> Dictionary:
	var kind := StringName(entry.get("kind", &""))
	var eyebrow := LocText.mark("pursuer.world_unlocked")
	var notes: Array = []
	var badge := ""
	if kind == Queue.KIND_ULTIMATE:
		eyebrow = LocText.mark("pursuer.ultimate_unlocked")
		notes.append(LocText.msg("pursuer.ultimate_for_character", {"character": LocText.msg(String(entry.get("character_name", "")))}))
		notes.append(LocText.msg("pursuer.equip_it_in_character_select"))
	elif kind == Queue.KIND_CHARACTER:
		eyebrow = LocText.mark("pursuer.character_unlocked")
		notes.append(LocText.msg("pursuer.now_available_in_character_select"))
	elif bool(entry.get("in_development", false)):
		badge = LocText.mark("pursuer.in_development")
		notes.append(LocText.msg("pursuer.unlocked_for_future_update"))
	else:
		notes.append(LocText.msg("pursuer.now_available_as_starting_world"))
	var related: Array[Dictionary] = []
	for raw: Variant in entry.get("related", []):
		if raw is Dictionary:
			var item: Dictionary = raw
			related.append({"name": String(item.get("name", "")), "icon": item.get("icon", null),
				"art_key": StringName("achievement." + String(item.get("id", "")))})
	var no_cards: Array[Dictionary] = []
	return {"kind": kind, "eyebrow": eyebrow, "title": String(entry.get("name", "")), "badge": badge,
		"subtitle": entry.get("reason", ""), "notes": notes, "cards": no_cards, "related": related, "hint": "",
		"continue": continue_label(next_step), "hero_art_key": StringName(entry.get("art_key", &"")),
		"hero_definition_art": entry.get("definition_art", null), "buildup": UNLOCK_BUILDUP_SECONDS}


static func view_for(entry: Dictionary, next_step: StringName) -> Dictionary:
	if StringName(entry.get("kind", &"")) == Queue.KIND_CHEST:
		return chest_view(entry, next_step)
	return unlock_view(entry, next_step)


static func continue_label(next_step: StringName) -> String:
	if next_step == NEXT_UPGRADE:
		return LocText.mark("pursuer.continue_to_upgrade")
	return LocText.mark("prompt.continue")


static func related_line(item: Dictionary) -> Dictionary:
	return LocText.msg("progress.achievement_earned_name", {"name": LocText.msg(String(item.get("name", "")))})


# ------------------------------------------------------------------ timing --

static func card_times(count: int, buildup: float = CHEST_BUILDUP_SECONDS) -> PackedFloat32Array:
	# Start time of every card (see TIMING); bounded so the last card has fully
	# faded in by MAX_REVEAL_SECONDS whatever the (bounded) card count.
	var times := PackedFloat32Array()
	if count <= 0:
		return times
	var start := buildup + CARD_DELAY
	var room := maxf(0.0, MAX_REVEAL_SECONDS - CARD_FADE_SECONDS - start)
	var stagger := MAX_STAGGER if count <= 1 else minf(MAX_STAGGER, room / float(count - 1))
	for index in range(count):
		times.append(start + stagger * float(index))
	return times


static func reveal_seconds(kind: StringName, count: int) -> float:
	# Modal-owned seconds until everything is fully shown (Skip jumps here).
	if kind != Queue.KIND_CHEST:
		return UNLOCK_REVEAL_SECONDS
	if count <= 0:
		return MIN_REVEAL_SECONDS
	var times := card_times(count)
	return clampf(times[times.size() - 1] + CARD_FADE_SECONDS, MIN_REVEAL_SECONDS, MAX_REVEAL_SECONDS)


static func cue_plan(kind: StringName, count: int) -> Array[Dictionary]:
	# [{"at": seconds, "id": SoundBank id}] in time order (see CUES).
	var plan: Array[Dictionary] = []
	if kind != Queue.KIND_CHEST:
		plan.append({"at": 0.0, "id": CUE_UNLOCK})
		return plan
	plan.append({"at": 0.0, "id": CUE_CHEST_OPEN})
	plan.append({"at": CHEST_BUILDUP_SECONDS, "id": CUE_REVEAL})
	var times := card_times(count)
	var ticks := 0
	for index in range(1, times.size()):
		if ticks >= MAX_CARD_CUES:
			break
		plan.append({"at": times[index], "id": CUE_CARD})
		ticks += 1
	return plan


static func light_at(time: float, buildup: float) -> float:
	# Hero-slot glow 0..1: a rising buildup, a short burst peak, then a calm
	# bounded shimmer level. Pure, so the view and tests agree.
	if not is_finite(time) or time <= 0.0:
		return 0.0
	if time < buildup:
		var rise := time / maxf(buildup, 0.001)
		return 0.15 + 0.55 * rise * rise
	var after := time - buildup
	if after < BURST_SECONDS:
		return lerpf(1.0, CALM_LIGHT, after / BURST_SECONDS)
	return CALM_LIGHT
