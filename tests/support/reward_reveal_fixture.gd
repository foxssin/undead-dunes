extends RefCounted

# ---------------------------------------------------------------------------
# RewardRevealFixture (test support only, never referenced by production):
# drives the REAL reward reveal of an Arena (Reward Presentation) the way a
# player's Continue would, so suites written before the reveal existed can
# keep their payout / provenance / flow assertions unchanged.
#
#   settle(arena)       programmatic Continue (RewardRevealController.
#                       resolve_current: the button path without the input
#                       gate) for every queued reveal; returns how many were
#                       resolved. The single resume policy then opens the
#                       pending mutation / queued level-ups exactly as the
#                       old synchronous chest path did. It never pays.
#   text(arena)         the rendered text of the entry shown last (the
#                       information the old HUD toast carried)
#   is_revealing(arena) the flow is in REVEAL
# Autoload-free and duck-typed (arena is the Arena node).
# ---------------------------------------------------------------------------

const REVEAL := 11
const MAX_SETTLE := 16


static func is_revealing(arena: Node) -> bool:
	return arena != null and is_instance_valid(arena) and int(arena.get("flow_state")) == REVEAL


static func settle(arena: Node) -> int:
	var resolved := 0
	if arena == null or not is_instance_valid(arena):
		return 0
	var reveal: Variant = arena.get("reward_reveal")
	if reveal == null:
		return 0
	for _step in range(MAX_SETTLE):
		if not is_revealing(arena):
			break
		if not bool((reveal as Object).call(&"resolve_current")):
			break
		resolved += 1
	return resolved


static func text(arena: Node) -> String:
	if arena == null or not is_instance_valid(arena):
		return ""
	var reveal: Variant = arena.get("reward_reveal")
	if reveal == null:
		return ""
	return String((reveal as Object).get(&"last_text"))
