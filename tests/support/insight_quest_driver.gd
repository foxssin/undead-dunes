extends RefCounted

# ---------------------------------------------------------------------------
# Test-only driver (never shipped): brings the REAL Insight quest of an arena
# to a station through the production pipeline. Every station is claimed by
# the real interaction (DiscoveryController.try_interaction -> offer ->
# choose(ACCEPT) -> ledger -> quest completion -> Shard deposit). Only the
# PHYSICAL WALK of each frozen trail segment is skipped
# (InsightQuestState.debug_arrive); the walking rules themselves are covered
# by tests/regression/insight_rework.gd. Synchronous: no arena frame runs in
# between, so deposited Shards are not collected by the driver itself.
#
# Duck-typed on purpose (no static reference to GameAudio-dependent
# controller classes from SceneTree entry scripts).
# ---------------------------------------------------------------------------

const ACCEPT := &"accept"
const MIRROR := &"thirsting_saint"
const WALKING := 2
const FLOW_PLAYING := 0


static func reach(arena: Node, target: StringName, root: Window) -> String:
	# "" on success, otherwise why the quest could not get there. A missing
	# arena composition is reported, never skipped.
	if arena == null or arena.get("run_state") == null or arena.get("discovery") == null:
		return "arena composition missing (run_state/discovery)"
	var state = arena.run_state
	var quest = state.insight.quest
	var discovery = arena.discovery
	for _step in range(160):
		var next: StringName = quest.next_station()
		if target == MIRROR:
			if next == &"" and quest.has_placement(MIRROR):
				return ""
		elif quest.is_completed(target) or (next == target and quest.has_placement(target)):
			return ""
		if int(arena.flow_state) != FLOW_PLAYING:
			return "flow is not PLAYING (state %d)" % int(arena.flow_state)
		if int(quest.segment_state()) == WALKING:
			quest.debug_arrive()
		var station: StringName = next if next != &"" else MIRROR
		if station != MIRROR and quest.is_available(station, state.insight.get_rank()):
			if not claim(arena, station, root):
				return "the real interaction was refused at " + String(station)
			continue
		discovery.field.advance(0.25)
		discovery.pay_owed_rewards()
	return "bounded driver loop ended"


static func claim(arena: Node, station: StringName, root: Window) -> bool:
	# Stand next to the station and claim it through the real input path.
	# True ONLY when the genuine claim actually completed the station (a
	# refused offer/claim fails loudly instead of being reported as done).
	if arena == null or arena.get("discovery") == null or arena.get("run_state") == null:
		return false
	var discovery = arena.discovery
	var quest = arena.run_state.insight.quest
	if quest.is_completed(station):
		return false
	discovery.field.ensure_sites()
	var point: Variant = discovery.field.get_point(station)
	if not (point is Vector3):
		return false
	arena.player.global_position = (point as Vector3) + Vector3(0, 0, 1.4)
	discovery.field.mark_discontinuity()
	if root != null:
		root.gui_release_focus()
	if not bool(discovery.try_interaction(station)):
		return false
	discovery.choose(discovery.model.token, ACCEPT)
	return bool(quest.is_completed(station))
