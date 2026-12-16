extends RefCounted

# ---------------------------------------------------------------------------
# RoyalTombQuest: the pure, run-local state of the Forgotten King quest. The
# encounter (scripts/challenges/forgotten_king_encounter.gd) owns every node,
# world query, blocker and reward; it passes the run's active clock, the
# permanent Insight rank and its blocker in. No nodes, no autoloads, no
# physics: safe to load from tests before autoloads exist.
#
# STAGES
#   SEEKING  fewer than TOMB_COUNT tombs opened: the next sighting reveals ONE
#            unopened tomb (the encounter picks which)
#   THRONE   all tombs opened: the next sighting reveals the King's seal
#   FIGHT    the deliberate awakening began the optional boss event
#   DONE     the King fell; nothing more happens this run
#
# SIGHTINGS (ONE EncounterTimer for the whole quest, with its own stream
# seeded from the run's area seed and the encounter; no other stream is read)
#   The timer's CALLER clock is the run's active seconds since the stage
#   ANCHOR: the run start, then the moment a tomb was opened or a revealed
#   sighting faded. Every sighting therefore waits at least min_spacing()
#   (the policy's earliest time) after the previous one, whatever the Insight
#   rank: no rapid chain. From there it rolls once per roll interval of
#   eligible, unblocked time with rising odds (base + step per miss) and is
#   certain at the guarantee. A higher Insight rank only raises the base odds
#   and brings the guarantee forward (policy_for_rank); the minimum spacing
#   never shrinks. ELIGIBLE: rank >= REQUIRED_RANK, nothing revealed, stage
#   SEEKING or THRONE. BLOCKED (no roll, the accepted chance waits): the
#   encounter's blocker. An accepted (pending) chance survives blockers and
#   failed placements and is consumed only by record_reveal().
#
# LEDGER: opened tombs are unique (an index counts once); only the revealed
#   tomb can be opened. A fading sighting keeps every opened tomb and simply
#   re-anchors (the next sighting may show the same or another tomb).
# ---------------------------------------------------------------------------

enum Stage { SEEKING, THRONE, FIGHT, DONE }

const TOMB_COUNT := 3
# The revealed index of the King's seal (tombs use 0 .. TOMB_COUNT - 1).
const THRONE := TOMB_COUNT
const NONE := -1
const REQUIRED_RANK := 1
const MAX_RANK := 3
# Shipped timing (active seconds after the stage anchor); see SIGHTINGS.
const MIN_SPACING_SECONDS := 90.0
const ROLL_INTERVAL_SECONDS := 20.0
const BASE_CHANCE := 0.3
const CHANCE_STEP := 0.2
const RANK_CHANCE_BONUS := 0.1
const GUARANTEE_SECONDS := 180.0
const RANK_GUARANTEE_BONUS := 20.0

var stage: int = Stage.SEEKING
var opened: Array[int] = []
var revealed: int = NONE
var anchor: float = 0.0
var timer: EncounterTimer = null
var _policy_override: EncounterTimingPolicy = null
var _seed: int = 0

# Diagnostics (tests and inspectors; gameplay never reads them).
var reveals: int = 0
var fades: int = 0
var refusals: int = 0
var retries: int = 0


func _init(seed_value: int = 0, policy: EncounterTimingPolicy = null) -> void:
	_seed = seed_value
	_policy_override = policy


static func policy_for_rank(rank: int) -> EncounterTimingPolicy:
	# See SIGHTINGS: the earliest time (minimum spacing) is the same for every
	# rank; higher ranks only improve the odds and the guarantee.
	var bonus := float(clampi(rank, REQUIRED_RANK, MAX_RANK) - REQUIRED_RANK)
	var policy := EncounterTimingPolicy.new()
	policy.kind = EncounterTimingPolicy.Kind.ODDS
	policy.clock = EncounterTimingPolicy.Clock.CALLER
	policy.earliest_seconds = MIN_SPACING_SECONDS
	policy.roll_interval_seconds = ROLL_INTERVAL_SECONDS
	policy.base_chance = BASE_CHANCE + RANK_CHANCE_BONUS * bonus
	policy.chance_step = CHANCE_STEP
	policy.guarantee_seconds = GUARANTEE_SECONDS - RANK_GUARANTEE_BONUS * bonus
	policy.max_step_seconds = 1.0
	return policy.sanitized()


# ----------------------------------------------------------------- queries --

func opened_count() -> int:
	return opened.size()


func is_opened(index: int) -> bool:
	return opened.has(index)


func unopened() -> Array[int]:
	var result: Array[int] = []
	for index in range(TOMB_COUNT):
		if not opened.has(index):
			result.append(index)
	return result


func min_spacing() -> float:
	return timer.policy.earliest_seconds if timer != null else MIN_SPACING_SECONDS


func spacing_left(now: float) -> float:
	# Active seconds until the next sighting may happen at all.
	if not is_finite(now):
		return min_spacing()
	return maxf(0.0, anchor + min_spacing() - now)


func is_eligible(rank: int) -> bool:
	return rank >= REQUIRED_RANK and revealed == NONE and (stage == Stage.SEEKING or stage == Stage.THRONE)


func is_pending() -> bool:
	return timer != null and timer.is_pending()


func is_complete() -> bool:
	return stage == Stage.DONE


# ------------------------------------------------------------------ timing --

func tick(now: float, delta: float, rank: int, blocked: bool) -> bool:
	# One PLAYING frame in the quest's area. Arms the timer on the first
	# eligible frame (rank frozen by then). Returns true when a sighting is
	# pending and may be placed now (not blocked).
	if stage == Stage.FIGHT or stage == Stage.DONE:
		return false
	var eligible := is_eligible(rank)
	if timer == null:
		if not eligible:
			return false
		timer = EncounterTimer.new(_policy_override if _policy_override != null else policy_for_rank(rank), _seed)
	if timer.is_waiting():
		timer.tick_clock(now - anchor, delta, eligible, blocked)
	return eligible and timer.is_pending() and not blocked


func force_accept() -> bool:
	# Isolated debug fixtures only (the encounter checks the permission): the
	# chance is accepted without a roll or the minimum spacing.
	return timer != null and timer.force_accept()


# ------------------------------------------------------------- transitions --

func record_reveal(index: int) -> bool:
	# The genuine placement: consumes the accepted chance exactly once.
	var valid := (stage == Stage.SEEKING and index >= 0 and index < TOMB_COUNT and not opened.has(index)) \
		or (stage == Stage.THRONE and index == THRONE)
	if not valid or revealed != NONE or timer == null or not timer.consume():
		refusals += 1
		return false
	revealed = index
	reveals += 1
	return true


func record_fade(now: float) -> bool:
	# An unused sighting faded: progress kept, the next one waits a full
	# spacing from now.
	if revealed == NONE or stage == Stage.FIGHT or stage == Stage.DONE:
		return false
	revealed = NONE
	fades += 1
	_reanchor(now)
	return true


func record_open(index: int, now: float) -> bool:
	# A deliberate, in-person interaction with the REVEALED, unopened tomb.
	if stage != Stage.SEEKING or index != revealed or index < 0 or index >= TOMB_COUNT or opened.has(index):
		refusals += 1
		return false
	opened.append(index)
	revealed = NONE
	if opened.size() >= TOMB_COUNT:
		stage = Stage.THRONE
	_reanchor(now)
	return true


func record_awakening() -> bool:
	# The deliberate awakening at the revealed seal began the boss event.
	if stage != Stage.THRONE or revealed != THRONE:
		refusals += 1
		return false
	stage = Stage.FIGHT
	return true


func record_retry() -> bool:
	# The event could not finish (spawn given up, actor lost): back to the
	# revealed seal with every tomb kept.
	if stage != Stage.FIGHT:
		return false
	stage = Stage.THRONE
	revealed = THRONE
	retries += 1
	return true


func record_victory() -> bool:
	if stage != Stage.FIGHT:
		return false
	stage = Stage.DONE
	revealed = NONE
	return true


func close() -> void:
	# The run ended: nothing may appear any more.
	stage = Stage.DONE
	revealed = NONE


func _reanchor(now: float) -> void:
	anchor = now if is_finite(now) else anchor
	if timer != null:
		timer.rearm()


func snapshot() -> Dictionary:
	return {"stage": Stage.keys()[stage], "opened": opened.duplicate(), "revealed": revealed, "anchor": anchor,
		"reveals": reveals, "fades": fades, "refusals": refusals, "retries": retries,
		"timer": timer.snapshot() if timer != null else {}}
