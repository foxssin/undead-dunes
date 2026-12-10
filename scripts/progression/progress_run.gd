class_name ProgressRun
extends RefCounted

# ---------------------------------------------------------------------------
# ProgressRun: the meta-progression view of ONE run, created by the
# ProgressionService (GameProgress.begin_run) when an Arena starts and held
# by that Arena. It freezes the run's identifying facts and accepts each
# committed gameplay fact at most once.
#
# STATE MACHINE (one owner: this object; the service checks identity)
#   ACTIVE -> FINISHED   finish(): the run reached its result screen. The
#                        frozen result commits run-end statistics ONCE.
#   ACTIVE -> ABANDONED  abandon(): Restart, Title, debug Reset, a newer run
#                        or the application closing. Run-end statistics of an
#                        abandoned run are never committed.
#   FINISHED and ABANDONED are terminal: later results, milestones, deferred
#   callbacks or replays are rejected and counted.
#
# FROZEN FACTS (set at creation, never changed by gameplay)
#   generation       process-unique run number from the service
#   character_id     CharacterDefinition.id of the Player actually spawned
#   mode             &"endless", &"survival" or &"survival15"
#   starting_map_id  MapDefinition.id of the starting world
#   eligible         false = TAINTED (debug fixture, debug bypass). A tainted
#                    run commits nothing: no statistics, achievements,
#                    unlocks or platform requests.
#
# MILESTONES (verified facts that commit IMMEDIATELY while ACTIVE)
#   record_milestone(id, subject) with an id from ProgressMetrics.MILESTONES.
#   Each (id, subject) pair is accepted once per run, so a re-entered area
#   or a replayed signal cannot count twice. Ids in
#   ProgressMetrics.MILESTONE_ONCE_PER_RUN are accepted once whatever the
#   subject (the Forgotten Shelter's two identities share one reward). A
#   milestone stays committed if the player later restarts or quits: it was
#   earned and saved already. The hunter milestone is VERIFIED-ONLY: it is
#   refused here and delivered only by record_hunter_victory(token, boss_id).
#
# RUNTIME FACTS (immediate while eligible and ACTIVE)
#   record_kill(enemy_id, event_token) tallies accepted deaths and dedupes the
#   unique enemy identity. record_scheduled_boss(token) requires that accepted
#   kill. record_elapsed(seconds) publishes new whole active Endless seconds.
#   Cumulative snapshots let the service apply only positive deltas; RESULT
#   reconciles remaining totals without counting already committed facts twice.
#   Abandonment keeps accepted facts and earned achievements, but never counts
#   as a completion or victory. After taint, new facts are excluded permanently.
#
# PERMANENT ECONOMY INPUTS (scripts/economy/meta_economy_rules.gd)
#   record_kill(..., economy = true) marks an accepted kill as ELIGIBLE for
#   kill currency (the Arena decides at the kill from facts frozen at spawn:
#   regular spawn provenance, any player damage family, not a boss).
#   record_scheduled_boss(token, economy = true) counts the boss bonus only
#   for an EXPLICITLY eligible boss death (the Arena decides at the kill:
#   regular spawn provenance, a player damage family, not excluded). An
#   unattributed (hazard/debug/plain take_hit), excluded or unflagged boss
#   death is still a verified boss victory (runtime_bosses: statistics,
#   achievements, first-Ultimate evidence, unchanged) but economy_bosses
#   stays unchanged: no Coins, no points.
#   record_qualified_seconds(n) publishes the whole qualified active combat
#   seconds (monotonic, UltimateCombatActivity). Every runtime fact, the
#   result and the abandonment carry these CUMULATIVE facts; the service
#   settles only the positive delta over its per-run watermark for the
#   run's FROZEN character, so checkpoints, the RESULT reconciliation, a late
#   duplicate, Restart and Title never pay twice. The service writes what it
#   actually credited back into economy_receipt (result screen readout). A
#   boss victory inside the facts (bosses_defeated > 0) is also the live
#   evidence of the character's first regular boss victory (first Ultimate,
#   the P1 bridge rule, committed at once).
#
# TRIAL CHEST CLAIM (package 2b, docs/SHARED_PROGRESSION.md)
#   claim_trial_reward(trial, chest_key) is the ONLY path of the Cistern
#   chest's Coins / Skill Points. Accepted at most ONCE per trial per run and
#   only while ACTIVE and ELIGIBLE (not tainted), for a known trial whose
#   verified clear THIS run already recorded as a milestone, and for the
#   authoritative chest identity that clear reserved (TRIAL_CHEST_KEYS). The
#   claim carries no amount: the service credits its own fixed constants
#   (MetaEconomyRules TRIAL_*). A refused or replayed claim is counted and
#   pays nothing. The result (the actually credited amounts) is returned.
# Pure model: no autoload identifiers. The sink is the service callback
#   func(run: ProgressRun, kind: StringName, payload: Dictionary) -> bool.
# ---------------------------------------------------------------------------

enum State { ACTIVE, FINISHED, ABANDONED }

const KIND_MILESTONE := &"milestone"
const KIND_RUNTIME := &"runtime"
const KIND_RESULT := &"result"
const KIND_ABANDON := &"abandon"
const KIND_TRIAL_CLAIM := &"trial_claim"
# See TRIAL CHEST CLAIM: trial id -> [milestone key that proves the verified
# clear, the chest key the clear reserved].
const TRIAL_CISTERN := &"cistern_trial"
const TRIAL_CHEST_KEYS := {TRIAL_CISTERN: ["cistern_trial_cleared|", "encounter:cistern_trial_cleared"]}
const MAX_MILESTONES := 16
const MAX_TAINT_REASONS := 8
# Distinct enemy ids tallied per run (ids beyond this are ignored).
const MAX_KILL_IDS := 64

var generation: int = 0
var state: State = State.ACTIVE
var character_id: StringName = &""
var mode: StringName = &""
var starting_map_id: StringName = &""
var eligible := true
var taint_reasons := PackedStringArray()
# Accepted milestone keys ("id|subject") of this run (bounded).
var milestones: Dictionary = {}
# Genuine kills by stable enemy id (String -> int), see KILL TALLY.
var kills_by_enemy: Dictionary = {}
# Diagnostics.
var committed_facts: int = 0
var rejected_calls: int = 0
var runtime_kills := 0
var runtime_bosses := 0
var runtime_seconds := 0
# Economy inputs (see PERMANENT ECONOMY INPUTS).
var economy_kills := 0
# Currency-eligible scheduled bosses (a subset of runtime_bosses).
var economy_bosses := 0
var qualified_seconds := 0
# What the service actually credited for this run so far (plain data:
# "coins", "points", "kills", "seconds", "bosses"); empty until settled.
var economy_receipt: Dictionary = {}
# See TRIAL CHEST CLAIM: trial id -> true once claimed (or refused for good).
var trial_claims: Dictionary = {}
var _kill_tokens: Dictionary = {}
var _boss_tokens: Dictionary = {}
var _sink: Callable


func _init(run_generation: int = 0, facts: Dictionary = {}, sink: Callable = Callable()) -> void:
	generation = run_generation
	character_id = ProgressMetrics.as_id(facts.get("character_id", &""))
	mode = ProgressMetrics.as_id(facts.get("mode", &""))
	starting_map_id = ProgressMetrics.as_id(facts.get("starting_map_id", &""))
	_sink = sink
	if not bool(facts.get("eligible", true)):
		taint(StringName(String(facts.get("taint_reason", "ineligible"))))


func is_active() -> bool:
	return state == State.ACTIVE


func is_tainted() -> bool:
	return not eligible


func taint(reason: StringName) -> void:
	# Irreversible for this run. Facts already committed earlier in the run
	# stay committed; everything after the taint is ignored.
	eligible = false
	if taint_reasons.size() < MAX_TAINT_REASONS and not taint_reasons.has(String(reason)):
		taint_reasons.append(String(reason))


func record_milestone(milestone_id: StringName, subject: StringName = &"") -> bool:
	# Verified-only milestones (the hunter) are refused here: they need their
	# own authoritative path (record_hunter_victory), never a generic fact.
	if state != State.ACTIVE or not ProgressMetrics.is_valid_milestone(milestone_id, subject) \
			or ProgressMetrics.VERIFIED_ONLY_MILESTONES.has(milestone_id):
		rejected_calls += 1
		return false
	return _accept_milestone(milestone_id, subject)


func record_hunter_victory(event_token: int, boss_id: StringName) -> bool:
	# HUNTER VICTORY (Gravebound Pursuer package): the ONLY way to deliver
	# ProgressMetrics.MILESTONE_HUNTER. Requires that THIS run already accepted
	# the same token as a genuine kill (record_kill) AND as a scheduled boss
	# (record_scheduled_boss), so a debug command, a forged payload, a
	# never-killed or removed actor or another run's token cannot unlock
	# anything. Once per run (MILESTONE_ONCE_PER_RUN); a tainted run records the
	# key but commits nothing. Committed IMMEDIATELY (like every milestone).
	# Survival15 package: the run's FROZEN mode must be one of
	# ProgressMetrics.HUNTER_VICTORY_MODES (Endless or Survive 15 Min); a
	# Survive 5 Min run or a mode-less/foreign run is refused, so the new mode
	# is never disguised as Endless and the old mode can never unlock it.
	if state != State.ACTIVE or not ProgressMetrics.hunter_mode_allowed(mode) \
			or event_token == 0 or not _kill_tokens.has(event_token) \
			or not _boss_tokens.has(event_token) \
			or _kill_tokens.get(event_token, &"") != boss_id \
			or not ProgressMetrics.is_valid_milestone(ProgressMetrics.MILESTONE_HUNTER, boss_id):
		rejected_calls += 1
		return false
	return _accept_milestone(ProgressMetrics.MILESTONE_HUNTER, boss_id)


func _accept_milestone(milestone_id: StringName, subject: StringName) -> bool:
	# Once-per-run milestones dedupe by id alone (ProgressMetrics).
	var key := "%s|%s" % [milestone_id, subject]
	if ProgressMetrics.MILESTONE_ONCE_PER_RUN.has(milestone_id):
		key = "%s|*" % milestone_id
	if milestones.has(key) or milestones.size() >= MAX_MILESTONES:
		rejected_calls += 1
		return false
	milestones[key] = true
	if not eligible:
		return false
	return _deliver(KIND_MILESTONE, {"id": milestone_id, "subject": subject})


func record_kill(enemy_id: StringName, event_token: int = 0, economy: bool = false) -> bool:
	# Arena passes the unique enemy instance id. Tokenless calls remain useful
	# for pure fact sources; repeated enemy TYPE ids are distinct genuine kills.
	# `economy`: eligible for kill currency (see PERMANENT ECONOMY INPUTS).
	if state != State.ACTIVE or ProgressMetrics.as_id(enemy_id) == &"":
		rejected_calls += 1
		return false
	if event_token != 0 and _kill_tokens.has(event_token):
		rejected_calls += 1
		return false
	if runtime_kills >= ProgressMetrics.MAX_RUN_KILLS:
		return false
	if event_token != 0:
		# Preserve the actual victim identity; a genuine Abomination token
		# must never be reused as evidence for a different boss unlock.
		_kill_tokens[event_token] = enemy_id
	runtime_kills += 1
	if economy:
		economy_kills = mini(economy_kills + 1, ProgressMetrics.MAX_RUN_KILLS)
	var key := String(enemy_id)
	if kills_by_enemy.has(key) or kills_by_enemy.size() < MAX_KILL_IDS:
		kills_by_enemy[key] = mini(int(kills_by_enemy.get(key, 0)) + 1, ProgressMetrics.MAX_RUN_KILLS)
	_publish_runtime()
	return true


func record_scheduled_boss(event_token: int, economy: bool = false) -> bool:
	# `economy`: the EXPLICIT positive currency eligibility of this boss
	# death, decided by the Arena at the kill from facts frozen before it
	# (regular spawn provenance, a player damage family, not excluded). The
	# verified boss victory (runtime_bosses: statistics, achievements, the
	# first-Ultimate evidence) is accepted either way; only an eligible boss
	# also counts as an economy boss (+100 Coins, +2 points). Default false:
	# a caller that states nothing earns no currency.
	if state != State.ACTIVE or event_token == 0 or not _kill_tokens.has(event_token) or _boss_tokens.has(event_token) \
			or runtime_bosses >= ProgressMetrics.MAX_RUN_BOSSES:
		rejected_calls += 1
		return false
	_boss_tokens[event_token] = true
	runtime_bosses += 1
	if economy:
		economy_bosses = mini(economy_bosses + 1, ProgressMetrics.MAX_RUN_BOSSES)
	_publish_runtime()
	return true


func record_elapsed(seconds: float) -> bool:
	if state != State.ACTIVE or not is_finite(seconds) or seconds < 0.0:
		return false
	var whole := int(floorf(minf(seconds, ProgressMetrics.MAX_RUN_SECONDS)))
	if whole <= runtime_seconds:
		return false
	runtime_seconds = whole
	if mode == ProgressMetrics.MODE_ENDLESS:
		_publish_runtime()
	return true


func record_qualified_seconds(seconds: int) -> bool:
	# Whole qualified active combat seconds (monotonic). Each new whole second
	# is published (one bounded fact; the service settles it exactly).
	if state != State.ACTIVE or seconds <= qualified_seconds:
		return false
	var bounded := mini(seconds, ProgressMetrics.MAX_RUN_SECONDS)
	if bounded <= qualified_seconds:
		return false
	qualified_seconds = bounded
	_publish_runtime()
	return true


func claim_trial_reward(trial: StringName, chest_key: String) -> Dictionary:
	# See TRIAL CHEST CLAIM. {"ok", "coins", "points", "reason"}.
	var refused := {"ok": false, "coins": 0, "points": 0, "reason": &"refused"}
	if state != State.ACTIVE or not eligible:
		rejected_calls += 1
		refused.reason = &"ineligible"
		return refused
	if not TRIAL_CHEST_KEYS.has(trial):
		rejected_calls += 1
		refused.reason = &"unknown_trial"
		return refused
	var keys: Array = TRIAL_CHEST_KEYS[trial]
	if not milestones.has(String(keys[0])) or chest_key != String(keys[1]):
		rejected_calls += 1
		refused.reason = &"unverified"
		return refused
	if trial_claims.has(trial):
		rejected_calls += 1
		refused.reason = &"claimed"
		return refused
	# Consumed BEFORE the service runs: a re-entrant or replayed call can never
	# reach the wallet a second time, even if this one is refused below.
	trial_claims[trial] = true
	var payload := {"trial": trial, "result": {}}
	if not _deliver(KIND_TRIAL_CLAIM, payload):
		refused.reason = &"refused"
		return refused
	var credited: Dictionary = payload.get("result", {})
	return {"ok": true, "coins": int(credited.get("coins", 0)), "points": int(credited.get("points", 0)),
		"reason": &""}


func economy_facts() -> Dictionary:
	# The run's CUMULATIVE economy inputs (see PERMANENT ECONOMY INPUTS).
	# Economy bosses only from this run's token-verified
	# record_scheduled_boss calls flagged currency-eligible (never
	# runtime_bosses, never a caller-supplied result total).
	return {"economy_kills": economy_kills, "qualified_seconds": qualified_seconds,
		"economy_bosses": economy_bosses}


func _publish_runtime() -> void:
	if eligible:
		var payload := {"kills": runtime_kills, "bosses_defeated": runtime_bosses,
			"elapsed": runtime_seconds, "kills_by_enemy": kills_by_enemy.duplicate(), "mode": mode,
			"character_id": character_id}
		payload.merge(economy_facts(), true)
		_deliver(KIND_RUNTIME, payload)


func get_kills(enemy_id: StringName) -> int:
	return int(kills_by_enemy.get(String(enemy_id), 0))


func finish(result: Dictionary) -> bool:
	# result: "victory", "survival_requirement_met", "elapsed", "kills",
	# "bosses_defeated" (see ProgressMetrics.apply_run_result). The frozen
	# run facts and the kill tally are added here, so a caller cannot change
	# them at the end.
	if state != State.ACTIVE:
		rejected_calls += 1
		return false
	state = State.FINISHED
	if not eligible:
		_deliver(KIND_ABANDON, {})
		return false
	var payload := result.duplicate()
	payload["character_id"] = character_id
	payload["mode"] = mode
	payload["starting_map_id"] = starting_map_id
	payload["kills_by_enemy"] = kills_by_enemy.duplicate()
	# Final reconciliation also supports older fact sources that only supply
	# result totals. The service subtracts runtime watermarks before awarding.
	payload["kills"] = maxi(runtime_kills, ProgressMetrics._bounded(result.get("kills", 0), ProgressMetrics.MAX_RUN_KILLS))
	payload["bosses_defeated"] = maxi(runtime_bosses, ProgressMetrics._bounded(result.get("bosses_defeated", 0), ProgressMetrics.MAX_RUN_BOSSES))
	payload["elapsed"] = maxi(runtime_seconds, ProgressMetrics._bounded_seconds(result.get("elapsed", 0)))
	# Cumulative economy facts: the service settles only the missing delta.
	payload.merge(economy_facts(), true)
	return _deliver(KIND_RESULT, payload)


func abandon() -> bool:
	# Restart / Title / exit: earned economy facts are settled (a loss or an
	# abandonment keeps what was earned); nothing counts as a completion.
	if state != State.ACTIVE:
		return false
	state = State.ABANDONED
	_deliver(KIND_ABANDON, economy_facts() if eligible else {})
	return true


func snapshot() -> Dictionary:
	return {"generation": generation, "state": State.keys()[state], "character_id": character_id,
		"mode": mode, "starting_map_id": starting_map_id, "eligible": eligible,
		"taint_reasons": taint_reasons, "milestones": milestones.keys(),
		"kills_by_enemy": kills_by_enemy.duplicate(), "runtime_kills": runtime_kills,
		"runtime_bosses": runtime_bosses, "runtime_seconds": runtime_seconds,
		"economy_kills": economy_kills, "economy_bosses": economy_bosses, "qualified_seconds": qualified_seconds,
		"economy_receipt": economy_receipt.duplicate(), "trial_claims": trial_claims.keys(),
		"committed_facts": committed_facts, "rejected_calls": rejected_calls}


func _deliver(kind: StringName, payload: Dictionary) -> bool:
	if not _sink.is_valid():
		return false
	var accepted := bool(_sink.call(self, kind, payload))
	if accepted and kind != KIND_ABANDON:
		committed_facts += 1
	return accepted
