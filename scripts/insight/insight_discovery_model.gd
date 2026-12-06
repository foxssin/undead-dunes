class_name InsightDiscoveryModel
extends RefCounted

# Pure, synchronous reward transaction. Arena owns flow/audio; the field owns
# meshes and positions. This object freezes one offer, validates its token,
# proximity, area, rank and identity, and records the claim BEFORE awarding
# anything. No await/callback can split the claim into two transactions.
#
# REWARD KINDS (see InsightDiscoveryDefinition) are handled by EXPLICIT
# branches. create_offer() refuses any kind it does not know, and claim()
# re-checks the frozen kind BEFORE touching the ledger, so a new/typo kind can
# never fall through into a grant. Since the Insight Rework only two kinds
# exist: "quest" and "summon". The legacy direct "xp"/"level" kinds are
# refused (the Echo Shrine no longer grants a guaranteed bonus level).
#
# QUEST STATIONS (InsightQuestState; Lost Tracks, Memory Cache, Echo Shrine)
#   create_offer() requires the station to be AVAILABLE in the quest (placed,
#   next in the strict sequence, rank met) and its ledger id unclaimed. The
#   card preview shows the Shard reward the quest would freeze now.
#   claim(ACCEPT) revalidates everything, records the ledger id
#   (try_discover: the at-most-once boundary), then completes the station
#   in the quest, which freezes the reward from the CURRENT level's FULL
#   requirement and RESERVES it (owed). The DiscoveryController deposits the
#   owed bundle as collectible Mutation Shards right after; nothing here pays
#   XP. Leave consumes nothing; a stale/duplicate token is rejected.
#
# SUMMON (the Thirsting Saint's mirrored oasis)
# Accepting a summon is NOT a reward. The model only:
#   1. revalidates token, proximity, area, rank, identity and the ledger
#      (room for the activation record PLUS one reserved completion slot);
#   2. refuses when the caller's `permission` string is non-empty. The Arena
#      computes it from the BossDirector (no active/due boss event, encounter
#      still dormant), the cistern trial and a due Survival win, immediately
#      before calling claim(), in the same synchronous call chain;
#   3. records the ACTIVATION id (the run's at-most-once boundary, also the
#      id that hides the mirror) and reserves the completion slot;
#   4. returns {"summon": true, ...}. The Arena then starts the encounter.
# A rejected/blocked summon changes nothing and the menu is redrawn with the
# SAME token; Leave is always enabled, so the paused player is never trapped.
# Reopening the site later creates a new token but can never reroll anything:
# a summon has no random content, and claimed sites are hidden.
const INTERACT_DISTANCE := 3.0
const ACCEPT := &"accept"
const LEAVE := &"leave"
const KNOWN_REWARDS := ["quest", "summon"]
var token := 0
var pending: Dictionary = {}
var claims := 0
var rejections := 0
# Summon diagnostics: summons confirmed, summons refused by permission.
var summons := 0
var summon_refusals := 0


func create_offer(definition: InsightDiscoveryDefinition, area: StringName,
		point: Vector3, state: RunState, player_point: Vector3) -> bool:
	# Repeated opens cannot replace/reroll the current offer.
	if not pending.is_empty() or definition == null or not definition.allows(area):
		return false
	if not KNOWN_REWARDS.has(definition.reward_kind) or state.expired or not point.is_finite() \
			or not player_point.is_finite() or player_point.distance_to(point) > INTERACT_DISTANCE:
		return false
	if not state.insight.can_access(definition.required_rank, state.mutations.is_human(), StringName(definition.identity)) \
			or state.insight.has_discovered(definition.claim_id(area)):
		return false
	var quest: InsightQuestState = state.insight.quest
	var preview := 0
	if definition.reward_kind == "quest":
		if not quest.can_complete(definition.id, state.insight.get_rank()):
			return false
		# Display preview of the reward the claim will freeze (the run is
		# paused while the card is open, so the level cannot change).
		preview = InsightQuestState.frozen_xp(state.xp_required(state.level), quest.reward_fraction(definition.id))
	elif definition.reward_kind == "summon" and not quest.is_available(definition.id, state.insight.get_rank()):
		return false
	token += 1
	pending = {"id": definition.claim_id(area), "area": area, "point": point,
		"rank": definition.required_rank, "identity": StringName(definition.identity),
		"title": definition.display_name, "text": definition.describe(state.mutations.is_human()),
		"reward": definition.reward_kind, "definition": definition.id, "xp": preview}
	return true


func is_summon() -> bool:
	return not pending.is_empty() and String(pending.get("reward", "")) == "summon"


func is_quest() -> bool:
	return not pending.is_empty() and String(pending.get("reward", "")) == "quest"


func can_claim(state: RunState, area: StringName, player_point: Vector3) -> bool:
	if pending.is_empty() or state.expired or area != pending.area or not player_point.is_finite():
		return false
	# A summon needs its activation record AND a held completion slot.
	var room := state.insight.has_capacity_for(2) if is_summon() else state.insight.has_capacity()
	var quest_ok := true
	if is_quest():
		quest_ok = state.insight.quest.can_complete(StringName(pending.definition), state.insight.get_rank())
	return player_point.distance_to(pending.point) <= INTERACT_DISTANCE \
		and state.insight.can_access(int(pending.rank), state.mutations.is_human(), pending.identity) \
		and not state.insight.has_discovered(pending.id) and room and quest_ok


func options(state: RunState, area: StringName, player_point: Vector3, permission: String = "") -> Array:
	# `permission` is only consulted for a summon (see SUMMON): a non-empty
	# reason disables Accept and is shown on the card. Leave stays enabled.
	# Texts are LocText descriptors / source messages, rendered
	# by the menu in the current language. `permission` is itself a complete
	# source sentence (Arena/BossDirector), shown on its own line after
	# "Unavailable right now." instead of being glued into a sentence.
	if pending.is_empty():
		return []
	var enabled := can_claim(state, area, player_point)
	if is_summon():
		var summon_lines: Array = [LocText.msg("An optional boss fight. A marked warning shows where it rises."),
			LocText.msg("Victory: a reward chest with +1 level (normal upgrade choice) and a Cure.")]
		if not enabled:
			summon_lines = [LocText.msg("Unavailable: already answered, out of reach, or the discovery ledger is full.")]
		elif not permission.is_empty():
			enabled = false
			summon_lines = [LocText.msg("Unavailable right now."), LocText.msg(permission)]
		return [
			{"kind": ACCEPT, "title": LocText.msg("Summon the Thirsting Saint"), "lines": summon_lines, "enabled": enabled},
			{"kind": LEAVE, "title": LocText.msg("Leave the water still"),
				"lines": [LocText.msg("Nothing happens. You may return later.")], "enabled": true},
		]
	var station := StringName(pending.get("definition", &""))
	var title := LocText.msg("Investigate the tracks")
	var lines: Array = []
	if station == InsightQuestState.STATION_TRACE_1 or station == InsightQuestState.STATION_TRACE_2:
		lines.append(LocText.msg("Then follow the direction they point to find the next trace."))
	elif station == InsightQuestState.STATION_TRACE_3:
		lines.append(LocText.msg("Lost Tracks complete: Mutation Shards worth {xp} XP appear here (once per run)",
			{"xp": LocText.number(int(pending.xp), 0, 0)}))
		lines.append(LocText.msg("The last prints point onward to a Memory Cache (Insight 2)."))
	elif station == InsightQuestState.STATION_CACHE:
		title = LocText.msg("Open the memory cache")
		lines.append(LocText.msg("Mutation Shards worth {xp} XP appear here (once per run)",
			{"xp": LocText.number(int(pending.xp), 0, 0)}))
		lines.append(LocText.msg("Its memory points onward to an Echo Shrine (Insight 3)."))
	elif station == InsightQuestState.STATION_SHRINE:
		title = LocText.msg("Listen to the echo")
		lines.append(LocText.msg("Mutation Shards worth {xp} XP appear here (once per run)",
			{"xp": LocText.number(int(pending.xp), 0, 0)}))
		lines.append(LocText.msg("Reveals the Mirrored Oasis nearby (optional boss)."))
	if not enabled:
		lines = [LocText.msg("Unavailable: claimed, unreachable, or discovery ledger full.")]
	return [
		{"kind": ACCEPT, "title": title, "lines": lines, "enabled": enabled},
		{"kind": LEAVE, "title": LocText.msg("Leave undisturbed"),
			"lines": [LocText.msg("No reward. You may examine it again later.")], "enabled": true},
	]


func claim(offer_token: int, kind: StringName, state: RunState,
		area: StringName, player_point: Vector3, permission: String = "") -> Dictionary:
	# Leaving does not consume the site. Even a now-invalid offer can always
	# be left, preventing a disabled card from trapping the paused player.
	if pending.is_empty() or offer_token != token or kind not in [ACCEPT, LEAVE]:
		rejections += 1
		return {"ok": false}
	if kind == LEAVE:
		cancel()
		return {"ok": true, "left": true}
	if not can_claim(state, area, player_point):
		rejections += 1
		return {"ok": false}
	var offer := pending.duplicate()
	var reward := String(offer.get("reward", ""))
	# Explicit kind check BEFORE the ledger: nothing unknown is ever recorded.
	if not KNOWN_REWARDS.has(reward):
		rejections += 1
		return {"ok": false}
	if reward == "summon":
		return _claim_summon(offer, state, permission)
	# reward == "quest" (the only remaining known kind).
	var station := StringName(offer.get("definition", &""))
	var quest: InsightQuestState = state.insight.quest
	var rank := state.insight.get_rank()
	# Same synchronous call: validated, recorded, completed. try_discover()
	# is the run's at-most-once boundary; never reward a false result.
	if not quest.can_complete(station, rank) or not state.insight.try_discover(offer.id, int(offer.rank)):
		rejections += 1
		return {"ok": false}
	var completion := quest.complete_station(station, rank, state.xp_required(state.level))
	cancel()
	if not bool(completion.get("ok", false)):
		# Unreachable after can_complete() in the same call (no await).
		rejections += 1
		return {"ok": false, "consumed": true}
	claims += 1
	return {"ok": true, "left": false, "quest": true, "station": station,
		"reward": completion.get("reward", &""), "xp": int(completion.get("xp", 0))}


func _claim_summon(offer: Dictionary, state: RunState, permission: String) -> Dictionary:
	# Reserve BEFORE recording: try_discover emits changed synchronously.
	# Its listeners must already see the completion hold, otherwise a listener
	# could fill the last slot between activation and reservation. A failed
	# record rolls the hold back; success publishes both together.
	if not permission.is_empty():
		summon_refusals += 1
		rejections += 1
		return {"ok": false, "reason": permission}
	if not state.insight.reserve_slot():
		rejections += 1
		return {"ok": false}
	if not state.insight.try_discover(offer.id, int(offer.rank)):
		state.insight.release_slot()
		rejections += 1
		return {"ok": false}
	cancel()
	claims += 1
	summons += 1
	return {"ok": true, "left": false, "summon": true, "point": offer.point,
		"id": offer.id, "definition": offer.get("definition", &"")}


func cancel() -> void:
	pending.clear()
