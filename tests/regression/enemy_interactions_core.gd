extends SceneTree

# ---------------------------------------------------------------------------
# ENEMY INTERACTIONS CORE (Step 9, docs/ARCHITECTURE.md "Enemy interactions"):
# the PURE models and the request-freezing decisions, without an arena. No
# autoload state is written; no debug lease is needed.
#
#   rules     the confirmed values, the explicit opt-in table and its producer
#             gates (unknown ids, foreign producers), the field policy (enemy
#             DAMAGE opt-in, never self, no PUSH / STATUS), exposure quanta and
#             cap boundaries, step conversions; Fix02 EXPOSURE RECORD: the
#             real record helpers the service uses (confirmation credits only
#             its own step, at most one delta per step, a non-member is never
#             credited, an outside observation ends the membership and the
#             steps after it are not inferred, re-entry pays no backpay,
#             invalid deltas, the cap, malformed records) and step timelines
#             with an independent inside-step oracle: stationary 25 HP/s
#             sparse or paged every 8th step, the paged cap, the one-step
#             short-exit adversary (never billed) and a real exit / re-entry;
#             Fix05 KNOWN-RECORD helpers (exposure_awaits_known /
#             exposure_observe_known): a known non-member is observed and
#             credited in the step it is inside again, index 2 is never
#             written by them, outside / capped / invalid / malformed /
#             never-confirmed records are never credited, and the same
#             timelines with the known pass credit EVERY inside step after
#             discovery (lower AND upper bound), only the initial discovery
#             lag before the first paged confirmation remains
#   budget    EnemyChainBudget: generation 0..4, 32 per step (same serial never
#             resets), 64 per root incl. the root, 32 tracked roots, release,
#             released / cleared tokens never reopen, NO permanent saturation
#             after many released roots, invalid config, close / reopen,
#             refusal order (closed first, never-issued tokens), a tight step
#             budget boundary
#   route     RewardEligibility.pipeline_route for every killing-hit shape
#             (null, legacy NONE / MELEE, player known / anonymous, enemy with
#             player / enemy / anonymous instigator, environment, assist) and
#             the accepted decide() answers of the new routes (no Coin, no
#             charge, no proc; assist has no kill credit); Fix01: an
#             enemy-owned MELEE identity never routes to the proc pipeline,
#             a PLAYER MELEE kill does (positive control)
#   context   EnemyEffectContext and the DeathContext assist fact are frozen;
#             describe() golden keys of DeathContext unchanged
#   freeze    EnemyInteractions.freeze_request with TEST-ONLY producer stubs
#             (runtime scripts; production producers are covered by the
#             gameplay suite): opt-in / producer gates, boss attack identity
#             (pieces of one serial share ledger and root; a new serial is a
#             new attack), death roots and their instigator conversions
#             (legacy player family -> the actual run player id; legacy NONE,
#             anonymous and enemy kills -> no player credit), follow-ups
#             (generation + 1, carried instigator), refused follow-ups
#             suppressed, context / ledger accounting, frozen epoch, a freed
#             producer, excess boss roots refused without storage, closed
#             service
#   clock     tick / active_step / assist window / persistent interval
#
# Each section prints "SECTION <name> checks=N"; below its minimum it fails as
# "FAIL: SECTION INCOMPLETE". Summary:
# "ENEMY INTERACTIONS CORE checks=N failures=M sections=K/6"; exit 1 on any
# failure or incomplete section.
# Run: <godot_console.exe> --headless --path . --audio-driver Dummy \
#        --script res://tests/regression/enemy_interactions_core.gd
# ---------------------------------------------------------------------------

const Rules := preload("res://scripts/combat/enemy_effect_rules.gd")
const ChainBudget := preload("res://scripts/combat/enemy_chain_budget.gd")
const EffectContext := preload("res://scripts/combat/enemy_effect_context.gd")
const Interactions := preload("res://scripts/combat/enemy_interactions.gd")
const HitProvenance := preload("res://scripts/combat/hit_provenance.gd")
const DeathContext := preload("res://scripts/combat/death_context.gd")
const TargetPolicy := preload("res://scripts/combat/target_policy.gd")
const CombatTeam := preload("res://scripts/combat/combat_team.gd")
const DamageSource := preload("res://scripts/combat/damage_source.gd")
const RewardEligibility := preload("res://scripts/combat/reward_eligibility.gd")
const SECTION_MINIMUMS := {"rules": 26, "budget": 30, "route": 24, "context": 10, "freeze": 34, "clock": 7}
# TEST-ONLY producer stubs (never production actors): a "boss" exposing the
# attack serial and a "dead enemy" exposing a death context and definition.
const BOSS_STUB := "extends Node3D\n\nvar hazard_attack_serial: int = 0\n"
const DEAD_STUB := "extends Node3D\n\nvar definition: EnemyDefinition = null\nvar death: RefCounted = null\n\n\nfunc get_death_context() -> RefCounted:\n\treturn death\n"

var checks := 0
var failures := 0
var section := ""
var section_counts := {}
var sections_complete := 0


func check(value: bool, label: String) -> void:
	checks += 1
	section_counts[section] = int(section_counts.get(section, 0)) + 1
	if not value:
		failures += 1
		print("FAIL: [", section, "] ", label)


func begin_section(section_name: String) -> void:
	section = section_name
	section_counts[section_name] = 0
	print("SECTION ", section_name)


func end_section() -> void:
	var count := int(section_counts.get(section, 0))
	print("SECTION %s checks=%d" % [section, count])
	if count < int(SECTION_MINIMUMS.get(section, 1)):
		failures += 1
		print("FAIL: SECTION INCOMPLETE %s (%d < %d)" % [section, count, int(SECTION_MINIMUMS.get(section, 1))])
	else:
		sections_complete += 1


func _initialize() -> void:
	run.call_deferred()


func run() -> void:
	begin_section("rules")
	_test_rules()
	end_section()
	begin_section("budget")
	_test_budget()
	end_section()
	begin_section("route")
	_test_route()
	end_section()
	begin_section("context")
	_test_context()
	end_section()
	begin_section("freeze")
	_test_freeze()
	end_section()
	begin_section("clock")
	_test_clock()
	end_section()
	print("ENEMY INTERACTIONS CORE checks=%d failures=%d sections=%d/%d" % [checks, failures, sections_complete,
		SECTION_MINIMUMS.size()])
	quit(0 if failures == 0 and sections_complete == SECTION_MINIMUMS.size() else 1)


# ------------------------------------------------------------------ rules --

func _test_rules() -> void:
	check(Rules.POISON_DPS == 25.0 and Rules.POISON_CAP_PER_PUDDLE == 100.0, "confirmed poison 25 HP/s, 100 HP per puddle")
	check(Rules.BOSS_HIT_DAMAGE == 100.0 and Rules.PERSISTENT_INTERVAL_SECONDS == 1.0, "confirmed boss 100 HP, 1 s interval")
	check(Rules.ASSIST_WINDOW_SECONDS == 5.0, "confirmed assist window 5 s")
	check(Rules.MAX_FOLLOW_UP_GENERATIONS == 4 and Rules.MAX_CHAIN_EFFECTS_PER_STEP == 32
		and Rules.MAX_EFFECTS_PER_ROOT == 64, "confirmed chain bounds 4 / 32 / 64")
	var boss_ids: Array[StringName] = [&"boss_slam", &"boss_pulse", &"abomination_quake", &"saint_pool", &"pursuer_cleave",
		&"pursuer_furrow", &"pursuer_ring"]
	check(Rules.OPT_INS.size() == 8, "exactly eight opted-in ids (poison + seven boss fields)")
	for id in boss_ids:
		check(Rules.mode_for(id, Rules.PRODUCER_BOSS) != Rules.MODE_NONE and Rules.mode_for(id, Rules.PRODUCER_DEATH) == Rules.MODE_NONE,
			"%s: boss producer only" % id)
	check(Rules.mode_for(&"saint_pool", Rules.PRODUCER_BOSS) == Rules.MODE_PERSISTENT, "the Weeping Pool is persistent")
	check(Rules.mode_for(&"boss_slam", Rules.PRODUCER_BOSS) == Rules.MODE_DISCRETE, "the slam is discrete")
	check(Rules.mode_for(&"infectious_puddle", Rules.PRODUCER_DEATH) == Rules.MODE_EXPOSURE
		and Rules.mode_for(&"infectious_puddle", Rules.PRODUCER_BOSS) == Rules.MODE_NONE, "poison: death producer only")
	for foreign: StringName in [&"bloated_spit", &"walker_flesh", &"boss_charge", &"jackal_charge", &"test_foreign_puddle", &""]:
		check(Rules.mode_for(foreign, Rules.PRODUCER_BOSS) == Rules.MODE_NONE and not Rules.is_opted_in(foreign),
			"negative: %s is never opted in" % foreign)
	var policy := Rules.field_policy() as TargetPolicy
	check(policy != null and policy.frozen and policy == Rules.field_policy(), "one shared frozen field policy")
	check(policy.permits(CombatTeam.ENEMY, 11, CombatTeam.ENEMY, 22, CombatTeam.EFFECT_DAMAGE), "positive: enemy DAMAGE on another enemy")
	check(not policy.permits(CombatTeam.ENEMY, 11, CombatTeam.ENEMY, 11, CombatTeam.EFFECT_DAMAGE), "negative: never self")
	check(not policy.permits(CombatTeam.ENEMY, 11, CombatTeam.ENEMY, 22, CombatTeam.EFFECT_PUSH)
		and not policy.permits(CombatTeam.ENEMY, 11, CombatTeam.ENEMY, 22, CombatTeam.EFFECT_STATUS), "no push / status")
	check(not policy.permits(CombatTeam.UNKNOWN, 11, CombatTeam.ENEMY, 22, CombatTeam.EFFECT_DAMAGE), "unknown source fails closed")
	var default_enemy := TargetPolicy.default_for_team(CombatTeam.ENEMY) as TargetPolicy
	check(not default_enemy.permits(CombatTeam.ENEMY, 11, CombatTeam.ENEMY, 22, CombatTeam.EFFECT_DAMAGE),
		"negative control: the DEFAULT enemy policy (spit, flesh, melee) still refuses enemies")
	check(Rules.poison_owed(0.0) == 0.0 and Rules.poison_owed(0.2499) == 0.0, "no quantum before 0.25 s (no entry burst)")
	check(is_equal_approx(Rules.poison_owed(0.25), 6.25) and is_equal_approx(Rules.poison_owed(1.0), 25.0),
		"0.25 s -> 6.25 HP, 1 s -> 25 HP")
	var sum := 0.0
	for index in range(15):
		sum += 1.0 / 60.0
	check(is_equal_approx(Rules.poison_owed(sum), 6.25), "15 fixed 60 Hz steps are exactly one quantum")
	check(Rules.poison_owed(4.0) == 100.0 and Rules.poison_owed(400.0) == 100.0, "the per-puddle cap is exactly 100")
	check(Rules.poison_owed(NAN) == 0.0 and Rules.poison_owed(INF) == 0.0 and Rules.poison_owed(-1.0) == 0.0,
		"invalid exposure owes nothing")
	check(Rules.steps_for_seconds(5.0, 60) == 300 and Rules.steps_for_seconds(1.0, 60) == 60
		and Rules.steps_for_seconds(0.0, 60) == 1, "step conversion (60 Hz)")
	_test_exposure_records()


func _exposure_timeline(inside: Array[bool], sweep_every: int, exit_after_confirm: bool) -> Dictionary:
	# Drives the REAL EnemyEffectRules record helpers exactly as the service
	# does each ACTIVE step: the acquisition sweep reaches this target only
	# every `sweep_every` steps (paging at density) and fully confirms it when
	# it is inside (else it breaks the membership); then the per-step member
	# pass observes it. `inside` is the ACTUAL position per step; with
	# `exit_after_confirm` the adversary leaves for the ONE step right after
	# every confirmation (the independent short-exit probe). The oracle counts
	# actual inside steps independently of the record.
	var step := 1.0 / 60.0
	var record := Rules.new_exposure_record()
	var actual_inside := 0
	var credited_outside := 0
	var leave_next := false
	var seconds := 0.0
	for index in range(inside.size()):
		seconds += step
		var here: bool = inside[index] and not leave_next
		leave_next = false
		if here:
			actual_inside += 1
		var before := float(record[0])
		if index % sweep_every == 0:
			if here:
				Rules.exposure_confirm(record, step, index, seconds, floori(float(index) / float(sweep_every)))
				leave_next = exit_after_confirm
			else:
				Rules.exposure_break(record)
		Rules.exposure_observe(record, step, index, here)
		if not here and float(record[0]) > before:
			credited_outside += 1
	return {"record": record, "inside": actual_inside, "credited_outside": credited_outside}


func _known_timeline(inside: Array[bool], sweep_every: int, exit_after_confirm: bool) -> Dictionary:
	# Step 9 Fix05: the SAME adversarial timeline as _exposure_timeline, but the
	# per-step pass is the service's KNOWN-RECORD pass (exposure_awaits_known /
	# exposure_observe_known): after the sweep, every known uncapped record not
	# yet credited this step is observed with its CURRENT inside fact. The
	# oracle counts actual inside steps, credited outside steps, credited inside
	# steps and how often index 2 (confirmed_at) changed, independently of the
	# record.
	var step := 1.0 / 60.0
	var record := Rules.new_exposure_record()
	var actual_inside := 0
	var raw_inside := 0
	var credited_outside := 0
	var credited_inside := 0
	var confirmations := 0
	var stamp_changes := 0
	var known := false
	var leave_next := false
	var seconds := 0.0
	for index in range(inside.size()):
		seconds += step
		var here: bool = inside[index] and not leave_next
		leave_next = false
		var before := float(record[0])
		var stamp_before := float(record[2])
		if index % sweep_every == 0:
			if here:
				Rules.exposure_confirm(record, step, index, seconds, floori(float(index) / float(sweep_every)))
				confirmations += 1
				known = true
				leave_next = exit_after_confirm
			else:
				Rules.exposure_break(record)
		if Rules.exposure_awaits_known(record, index):
			Rules.exposure_observe_known(record, step, index, here, floori(float(index) / float(sweep_every)))
		if float(record[2]) != stamp_before:
			stamp_changes += 1
		var grew := float(record[0]) > before
		if here:
			raw_inside += 1
		if here and known:
			actual_inside += 1
			if grew:
				credited_inside += 1
		elif grew:
			# Outside, or inside before the first discovery: never creditable.
			credited_outside += 1
	return {"record": record, "inside": actual_inside, "raw_inside": raw_inside, "credited_outside": credited_outside,
		"credited_inside": credited_inside, "confirmations": confirmations, "stamp_changes": stamp_changes}


func _test_known_rules(step: float) -> void:
	# Step 9 Fix05 KNOWN-RECORD PASS: the record's existence is the KNOWN fact,
	# membership only the CURRENT one. A known target is observed in EVERY step
	# (also after an outside / blocked step) and credited for every inside step
	# with current clear sight, without a new paged confirmation; index 2 stays
	# the last full paged confirmation. The old member-only helpers keep their
	# contract (checked above, unchanged).
	var member := Rules.new_exposure_record()
	Rules.exposure_confirm(member, step, 5, 1.0, 2)
	var capped := Rules.new_exposure_record()
	Rules.exposure_confirm(capped, step, 5, 1.0, 2)
	capped[1] = Rules.POISON_CAP_PER_PUDDLE
	var broken := Rules.new_exposure_record()
	Rules.exposure_confirm(broken, step, 5, 1.0, 2)
	Rules.exposure_break(broken)
	check(Rules.exposure_awaits_known(member, 6) and not Rules.exposure_awaits_known(member, 5)
		and Rules.exposure_awaits_known(broken, 6) and not Rules.exposure_awaits_known(broken, 5)
		and not Rules.exposure_awaits_known(capped, 6) and not Rules.exposure_awaits_known(null, 6)
		and not Rules.exposure_awaits_known([0.0, 0.0, 0.0, 0], 6),
		"known pre-filter: a member AND a broken (known, temporarily outside) record await the next step; a credited step, a capped, missing or malformed record does not")
	check(not Rules.exposure_awaits_observation(broken, 6) and Rules.exposure_awaits_known(broken, 6),
		"KNOWN vs MEMBER: the old member-only pre-filter skips the broken record, the known pre-filter observes it")
	var exposure_before := float(broken[0])
	check(Rules.exposure_observe_known(broken, step, 6, true, 7) == step and Rules.exposure_is_member(broken)
		and int(broken[3]) == 7 and int(broken[4]) == 6 and is_equal_approx(float(broken[0]), exposure_before + step)
		and float(broken[2]) == 1.0,
		"positive: a KNOWN non-member observed inside with clear sight is credited THIS step (one delta, no backpay), is a member again (sweep 7) and index 2 keeps the last paged confirmation")
	check(Rules.exposure_observe_known(broken, step, 6, true, 8) == 0.0 and int(broken[3]) == 7
		and is_equal_approx(float(broken[0]), exposure_before + step),
		"one step is credited at most ONCE; a membership that holds keeps its sweep number")
	check(Rules.exposure_observe_known(broken, step, 7, false, 7) == 0.0 and not Rules.exposure_is_member(broken)
		and is_equal_approx(float(broken[0]), exposure_before + step) and float(broken[2]) == 1.0,
		"negative: an outside / blocked observation of a known target credits nothing and ends only the CURRENT membership")
	check(Rules.exposure_awaits_known(broken, 8) and Rules.exposure_observe_known(broken, step, 8, true, 7) == step
		and is_equal_approx(float(broken[0]), exposure_before + 2.0 * step) and float(broken[2]) == 1.0,
		"rapid re-entry: the very next inside step of the same known target is credited again (no wait for a sweep)")
	check(Rules.exposure_observe_known(capped, step, 6, true, 2) == 0.0 and float(capped[1]) == Rules.POISON_CAP_PER_PUDDLE
		and is_equal_approx(float(capped[0]), step),
		"a capped known record integrates nothing more (no cap bypass)")
	var invalid := Rules.new_exposure_record()
	Rules.exposure_confirm(invalid, step, 1, 0.5, 0)
	Rules.exposure_break(invalid)
	check(Rules.exposure_observe_known(invalid, 0.0, 2, true, 0) == 0.0 and Rules.exposure_observe_known(invalid, NAN, 3, true, 0) == 0.0
		and Rules.exposure_observe_known(invalid, -step, 4, true, 0) == 0.0 and is_equal_approx(float(invalid[0]), step)
		and Rules.exposure_observe_known([1.0, 0.0, 0.0, 0], step, 5, true, 0) == 0.0,
		"invalid deltas and a malformed record are never credited by the known pass")
	# The independent short-exit adversary of the frozen rate probe: leaves for
	# ONE step right after every confirmation, the sweep reaches it every 3rd
	# step. With the known pass EVERY actual inside step after discovery is
	# credited (lower bound) and no outside step is (upper bound).
	var adversary: Array[bool] = []
	for index in range(180):
		adversary.append(true)
	var probe := _known_timeline(adversary, 3, true)
	var credited_steps := roundi(float(probe["record"][0]) / step)
	check(int(probe["credited_outside"]) == 0 and int(probe["credited_inside"]) == int(probe["inside"])
		and credited_steps == int(probe["inside"]) and int(probe["inside"]) >= 110 and int(probe["inside"]) < 180,
		"KNOWN short exits: every actual inside step credited, no outside step (credited %d == inside %d of 180)" % [
		credited_steps, int(probe["inside"])])
	check(absf(Rules.poison_owed(float(probe["record"][0])) - float(probe["inside"]) / 60.0 * Rules.POISON_DPS)
		<= Rules.POISON_QUANTUM_SECONDS * Rules.POISON_DPS + 0.000001,
		"KNOWN short exits: owed HP equals the inside time at 25 HP/s within one quantum (both bounds)")
	check(int(probe["stamp_changes"]) == int(probe["confirmations"]) and int(probe["confirmations"]) >= 12,
		"index 2 changes ONLY with a full paged confirmation (%d changes, %d confirmations), never by the known pass" % [
		int(probe["stamp_changes"]), int(probe["confirmations"])])
	# A real exit and re-entry (in 20, out 10, in 30; sweep every 4th step): the
	# old member-only pass missed up to one sweep after re-entry; the known pass
	# misses nothing.
	var mixed: Array[bool] = []
	for index in range(60):
		mixed.append(index < 20 or index >= 30)
	var walked := _known_timeline(mixed, 4, false)
	check(int(walked["credited_outside"]) == 0 and int(walked["credited_inside"]) == int(walked["inside"])
		and int(walked["inside"]) == 50,
		"KNOWN exit / re-entry: all 50 inside steps credited, none of the 10 outside steps (%d / %d)" % [
		int(walked["credited_inside"]), int(walked["inside"])])
	# Initial discovery stays paged: outside for steps 0..2, inside from step 3,
	# the sweep reaches the target only at steps 0, 8, 16. A fresh record is not
	# KNOWN, so steps 3..7 (before the first confirmation at step 8) are NOT
	# credited (the documented initial-discovery lag, < one sweep); steps 8..18
	# are all credited.
	check(not Rules.exposure_awaits_known(Rules.new_exposure_record(), 0)
		and Rules.exposure_observe_known(Rules.new_exposure_record(), step, 0, true, 0) == 0.0,
		"a fresh, never-confirmed record is NOT known: the known pass never discovers a target itself")
	var late: Array[bool] = []
	for index in range(19):
		late.append(index >= 3)
	var discovered := _known_timeline(late, 8, false)
	check(int(discovered["raw_inside"]) == 16 and int(discovered["confirmations"]) == 2
		and int(discovered["credited_outside"]) == 0 and int(discovered["credited_inside"]) == 11
		and roundi(float(discovered["record"][0]) / step) == 11,
		"initial discovery: only the 5 steps before the first paged confirmation are missed, every later step is credited (%d of %d)"
		% [roundi(float(discovered["record"][0]) / step), int(discovered["raw_inside"])])


func _test_exposure_records() -> void:
	# Fix02 EXPOSURE RECORD: only OBSERVED inside steps are ever credited (the
	# Fix01 0.75 s bracket, which billed unseen exits, is gone).
	var step := 1.0 / 60.0
	var fresh := Rules.new_exposure_record()
	check(fresh.size() == Rules.EXPOSURE_RECORD_SIZE and fresh.size() >= 4 and float(fresh[0]) == 0.0 and float(fresh[1]) == 0.0
		and not Rules.exposure_is_member(fresh) and int(fresh[4]) == -1,
		"a new record: no exposure, nothing dealt, not a member, nothing credited")
	check(Rules.exposure_observe(fresh, step, 1, true) == 0.0 and float(fresh[0]) == 0.0,
		"negative: a NON-member observed inside is never credited (acquisition needs a full confirmation)")
	check(Rules.exposure_confirm(fresh, step, 5, 2.5, 3) == step and Rules.exposure_is_member(fresh)
		and float(fresh[2]) == 2.5 and int(fresh[3]) == 3 and int(fresh[4]) == 5 and is_equal_approx(float(fresh[0]), step),
		"positive: a full confirmation credits exactly THIS step (no entry burst) and stamps index 2 with its time")
	check(Rules.exposure_observe(fresh, step, 5, true) == 0.0 and Rules.exposure_confirm(fresh, step, 5, 2.5, 3) == 0.0
		and is_equal_approx(float(fresh[0]), step), "one step is credited at most ONCE (confirmation + member pass)")
	check(Rules.exposure_observe(fresh, step, 6, true) == step and is_equal_approx(float(fresh[0]), 2.0 * step)
		and float(fresh[2]) == 2.5, "a member observed inside the next step: one more delta; index 2 keeps the confirmation time")
	check(Rules.exposure_observe(fresh, step, 7, false) == 0.0 and not Rules.exposure_is_member(fresh)
		and is_equal_approx(float(fresh[0]), 2.0 * step), "an outside observation credits nothing and ends the membership")
	var held := float(fresh[0])
	for index in range(8, 40):
		Rules.exposure_observe(fresh, step, index, true)
	check(float(fresh[0]) == held, "no inference: steps inside after an exit are NOT credited before a new confirmation")
	check(Rules.exposure_confirm(fresh, step, 40, 9.0, 4) == step and is_equal_approx(float(fresh[0]), held + step),
		"re-entry: the new confirmation credits only its own step (no backpay of the gap)")
	check(Rules.exposure_observe(fresh, 0.0, 41, true) == 0.0 and Rules.exposure_observe(fresh, NAN, 42, true) == 0.0
		and Rules.exposure_observe(fresh, -step, 43, true) == 0.0 and Rules.exposure_confirm(fresh, INF, 44, 9.5, 4) == 0.0
		and is_equal_approx(float(fresh[0]), held + step), "invalid deltas credit nothing")
	var capped := Rules.new_exposure_record()
	Rules.exposure_confirm(capped, step, 1, 1.0, 0)
	capped[1] = Rules.POISON_CAP_PER_PUDDLE
	check(Rules.exposure_observe(capped, step, 2, true) == 0.0 and Rules.exposure_break(capped) and not Rules.exposure_break(capped)
		and float(capped[1]) == Rules.POISON_CAP_PER_PUDDLE and is_equal_approx(float(capped[0]), step),
		"a capped record integrates nothing more; a break keeps exposure and dealt (re-entry never resets the cap)")
	check(not Rules.is_exposure_record([0.0, 0.0, 0.0, 0]) and not Rules.exposure_is_member(null)
		and Rules.exposure_observe([1.0, 0.0, 0.0, 0], step, 1, true) == 0.0, "a malformed record is never credited")
	# Stationary positive control: 25 HP/s INDEPENDENT of density. Reached by the
	# sweep every step (sparse) or only every 8th step (240 bodies, 32 per page):
	# the member pass credits the same per-step time.
	var always: Array[bool] = []
	for index in range(60):
		always.append(true)
	var sparse := _exposure_timeline(always, 1, false)
	var dense := _exposure_timeline(always, 8, false)
	check(is_equal_approx(float(sparse["record"][0]), 1.0) and is_equal_approx(float(dense["record"][0]), 1.0)
		and Rules.poison_owed(float(dense["record"][0])) == Rules.POISON_DPS,
		"positive: 60 stationary steps = 1 s = 25 HP, sparse or paged every 8th step")
	var long_stay: Array[bool] = []
	for index in range(400):
		long_stay.append(true)
	check(Rules.poison_owed(float(_exposure_timeline(long_stay, 8, false)["record"][0])) == Rules.POISON_CAP_PER_PUDDLE,
		"positive: a paged stationary target reaches exactly the 100 HP cap")
	# The independent short-exit adversary: leaves for one step right after every
	# confirmation, while the sweep reaches it only every 3rd step.
	var adversary: Array[bool] = []
	for index in range(180):
		adversary.append(true)
	var probe := _exposure_timeline(adversary, 3, true)
	var credited_steps := roundi(float(probe["record"][0]) / step)
	check(int(probe["credited_outside"]) == 0 and credited_steps <= int(probe["inside"]) and int(probe["inside"]) < 180,
		"negative: unseen short exits are never billed (credited %d <= inside %d of 180 steps)" % [credited_steps,
		int(probe["inside"])])
	check(float(probe["record"][0]) * Rules.POISON_DPS <= float(probe["inside"]) / 60.0 * Rules.POISON_DPS + 0.000001
		and credited_steps > 0, "boundary: the credited HP never exceeds the actual inside time at 25 HP/s (and is positive)")
	# Mixed path: in for 20, out for 10 (sweep every 4th step), in for 30.
	var mixed: Array[bool] = []
	for index in range(60):
		mixed.append(index < 20 or index >= 30)
	var walked := _exposure_timeline(mixed, 4, false)
	check(int(walked["credited_outside"]) == 0 and roundi(float(walked["record"][0]) / step) <= int(walked["inside"])
		and roundi(float(walked["record"][0]) / step) >= int(walked["inside"]) - 4,
		"a real exit and re-entry: outside steps never credited; only the steps before the re-acquiring sweep are missed")
	_test_observation_rules(step)
	_test_known_rules(step)
	check(Rules.MAX_HITS_PER_STEP <= Rules.MAX_CHECKS_PER_STEP and Rules.MAX_CANDIDATES_PER_FIELD <= Rules.MAX_CHECKS_PER_STEP
		and Rules.MAX_MEMBER_CHECKS_PER_STEP >= 6 * Rules.MAX_TARGETS_PER_LEDGER
		and Rules.MAX_TARGETS_PER_LEDGER >= 240, "implementation bounds are consistent (pages fit the step; six full puddles fit the member pass)")
	check(Rules.MEMBERSHIP_BROKEN < 0 and Rules.EXPOSURE_RECORD_SIZE >= 4, "the record keeps index 2 (confirmation time) and index 3 (membership)")


func _test_observation_rules(step: float) -> void:
	# Step 9 Fix04: the member pass's one-call pre-filter is EXACTLY the former
	# three-part test (member, not capped, this step not yet credited), and the
	# service's per-resolve observation slots are invalidated by a generation
	# renewal (the physics / damage-callback controls are in the gameplay suite).
	var samples: Array = [null, [0.0, 0.0, 0.0, 0], Rules.new_exposure_record()]
	var member := Rules.new_exposure_record()
	Rules.exposure_confirm(member, step, 5, 1.0, 0)
	samples.append(member)
	var capped_member := Rules.new_exposure_record()
	Rules.exposure_confirm(capped_member, step, 5, 1.0, 0)
	capped_member[1] = Rules.POISON_CAP_PER_PUDDLE
	samples.append(capped_member)
	var broken := Rules.new_exposure_record()
	Rules.exposure_confirm(broken, step, 5, 1.0, 0)
	Rules.exposure_break(broken)
	samples.append(broken)
	var agree := 0
	var total := 0
	for sample: Variant in samples:
		for at_step: int in [4, 5, 6]:
			total += 1
			var former := Rules.exposure_is_member(sample) and not (float(sample[1]) >= Rules.POISON_CAP_PER_PUDDLE) \
				and int(sample[4]) != at_step
			if Rules.exposure_awaits_observation(sample, at_step) == former:
				agree += 1
	check(total == 18 and agree == total,
		"the member pre-filter equals the former member / uncapped / not-yet-credited test on all %d cases (%d agree)" % [total, agree])
	check(Rules.exposure_awaits_observation(member, 6) and not Rules.exposure_awaits_observation(member, 5)
		and not Rules.exposure_awaits_observation(capped_member, 6) and not Rules.exposure_awaits_observation(broken, 6)
		and not Rules.exposure_awaits_observation(null, 6),
		"pre-filter: an uncapped member awaits the next step; its credited step, a capped, a broken or a missing record does not")
	check(Rules.MAX_OBSERVATION_MEMO >= Rules.MAX_TARGETS_PER_LEDGER and Rules.MAX_OBSERVATION_MEMO <= 4096,
		"the per-resolve observation slot bound is finite and holds at least one full ledger")
	var service := Interactions.new()
	var info := service.snapshot()
	check(int(info.get("observation_slots", -1)) == Rules.MAX_OBSERVATION_MEMO and int(info.get("sight_rays_cast", -1)) == 0
		and int(info.get("sight_rays_shared", -1)) == 0 and int(info.get("observations_made", -1)) == 0
		and int(info.get("observation_damage_resets", -1)) == 0 and int(info.get("observation_overflows", -1)) == 0,
		"a new service: observation slots preallocated, no ray, reuse or reset yet")
	# Id 0 is never a live instance (unusable): the facts are still memoised.
	var first_slot := service._observe(0)
	var same_slot := service._observe(0)
	var after_pair := service.snapshot()
	service._forget_observations(false)
	var renewed_slot := service._observe(0)
	var after_renewal := service.snapshot()
	check(first_slot == same_slot and renewed_slot == first_slot and int(after_pair["observations_made"]) == 1
		and int(after_pair["observations_reused"]) == 1 and int(after_renewal["observations_made"]) == 2
		and int(after_renewal["observations_reused"]) == 1,
		"same generation: one read, then reuse; after a generation renewal the SAME slot is read again (never reused)")
	service._forget_observations(true)
	var dropped_slot := service._observe(0)
	check(dropped_slot == 0 and int(service.snapshot()["observations_made"]) == 3,
		"a resolve boundary drops the whole index: the next read starts a fresh slot table")


# ----------------------------------------------------------------- budget --

func _test_budget() -> void:
	var budget := ChainBudget.new()
	check(budget.is_valid() and budget.max_generation == 4 and budget.max_per_step == 32 and budget.max_per_root == 64
		and budget.max_roots == 32, "defaults equal the confirmed values")
	# (The local is chain_root, never `root`: SceneTree.root must not be shadowed.)
	var chain_root := budget.open_root(1)
	check(chain_root > 0 and budget.is_tracked(chain_root) and budget.effects_of(chain_root) == 1, "a root is one effect")
	for generation in range(1, 5):
		check(budget.admit(chain_root, generation, 1) == ChainBudget.ADMITTED, "generation %d admitted" % generation)
	check(budget.admit(chain_root, 5, 1) == ChainBudget.REFUSED_GENERATION, "generation 5 refused (4 follow-ups max)")
	check(budget.admit(chain_root, -1, 1) == ChainBudget.REFUSED_INVALID and budget.admit(0, 1, 1) == ChainBudget.REFUSED_INVALID,
		"invalid ids refused")
	# Step budget: 5 used in step 1; fill to 32.
	var used := budget.step_used()
	check(used == 5, "five effects in this step so far")
	for index in range(32 - used):
		budget.admit(chain_root, 1, 1)
	check(budget.admit(chain_root, 1, 1) == ChainBudget.REFUSED_STEP_BUDGET, "the 33rd effect of one step is refused")
	check(budget.admit(chain_root, 1, 1) == ChainBudget.REFUSED_STEP_BUDGET and budget.step_used() == 32,
		"a nested call with the SAME serial never resets the step")
	check(budget.open_root(1) == 0 and budget.last_code == ChainBudget.REFUSED_STEP_BUDGET, "roots count towards the step budget")
	check(budget.admit(chain_root, 1, 0) == ChainBudget.REFUSED_STEP_BUDGET, "an OLDER serial never resets either")
	check(budget.admit(chain_root, 1, 2) == ChainBudget.ADMITTED, "a newer step admits again")
	# Root budget 64 including the root.
	var serial := 3
	while budget.effects_of(chain_root) < 64:
		budget.admit(chain_root, 2, serial)
		serial += 1
	check(budget.effects_of(chain_root) == 64, "the root reached exactly 64 effects")
	check(budget.admit(chain_root, 1, serial + 1) == ChainBudget.REFUSED_ROOT_BUDGET, "the 65th effect of one root is refused")
	# Release and never reopen.
	budget.retain_only({})
	check(not budget.is_tracked(chain_root) and budget.admit(chain_root, 1, serial + 2) == ChainBudget.REFUSED_RELEASED,
		"a released root is refused (no resurrection)")
	# Roots full: 32 tracked roots, the 33rd refused, a release makes room.
	var tokens: Array[int] = []
	for index in range(32):
		tokens.append(budget.open_root(1000 + index))
	check(not tokens.has(0) and budget.root_count() == 32, "32 roots tracked at once")
	check(budget.open_root(2000) == 0 and budget.last_code == ChainBudget.REFUSED_ROOTS_FULL, "the 33rd simultaneous root is refused")
	var keep := {}
	for index in range(31):
		keep[tokens[index]] = true
	check(budget.retain_only(keep) == 1 and budget.root_count() == 31, "releasing one root frees one slot")
	check(budget.open_root(2001) > 0, "a new root fits again after the release")
	# NO permanent saturation: hundreds of released roots later, new roots still open.
	budget.retain_only({})
	var opened := 0
	for index in range(300):
		var token := budget.open_root(3000 + index)
		if token > 0:
			opened += 1
		budget.retain_only({})
	check(opened == 300, "300 sequential released roots: every new root still opens (no saturation)")
	check(budget.admit(tokens[0], 1, 4000) == ChainBudget.REFUSED_RELEASED, "an old released token still never reopens")
	var tokens_before := budget.next_token()
	var live := budget.open_root(5000)
	budget.clear()
	check(budget.admit(live, 1, 5001) == ChainBudget.REFUSED_RELEASED and budget.next_token() == tokens_before + 1,
		"clear(): a new epoch, old roots refused, tokens never reused")
	budget.close()
	check(budget.open_root(6000) == 0 and budget.last_code == ChainBudget.REFUSED_CLOSED, "closed refuses roots")
	budget.reopen()
	check(budget.open_root(6001) > 0, "reopen accepts again")
	check(not ChainBudget.new(4, 0, 64, 32).is_valid() and not ChainBudget.new(17, 32, 64, 32).is_valid()
		and ChainBudget.new(4, 0, 64, 32).open_root(1) == 0, "invalid configuration refuses everything")
	# Fix01 completion: boundaries and refusal order on fresh budgets.
	var fresh := ChainBudget.new()
	var fresh_root := fresh.open_root(10)
	check(fresh.admit(fresh_root, 4, 10) == ChainBudget.ADMITTED and fresh.admit(fresh_root, 5, 10) == ChainBudget.REFUSED_GENERATION
		and fresh.effects_of(fresh_root) == 2, "boundary: generation 4 admitted, generation 5 refused and never counted")
	check(fresh.admit(fresh_root, 0, 10) == ChainBudget.ADMITTED and fresh.effects_of(fresh_root) == 3,
		"positive: a further generation-0 piece of a tracked root is one more effect, not a new root")
	check(fresh.admit(fresh.next_token(), 1, 10) == ChainBudget.REFUSED_RELEASED and fresh.root_count() == 1,
		"negative: a never-issued token is refused like a released one")
	var admitted_before := fresh.admitted
	fresh.close()
	check(fresh.admit(fresh_root, 1, 11) == ChainBudget.REFUSED_CLOSED and fresh.admitted == admitted_before
		and not fresh.is_tracked(fresh_root), "closed: the closed code wins first and close() dropped the root")
	var epoch_closed := fresh.epoch()
	fresh.reopen()
	check(fresh.epoch() == epoch_closed + 1 and fresh.admit(fresh_root, 1, 12) == ChainBudget.REFUSED_RELEASED,
		"reopen: a new epoch, the pre-close root stays released")
	var tight := ChainBudget.new(4, 2, 64, 32)
	var first_tight := tight.open_root(1)
	var second_tight := tight.open_root(1)
	check(first_tight > 0 and second_tight > first_tight and tight.open_root(1) == 0
		and tight.last_code == ChainBudget.REFUSED_STEP_BUDGET, "boundary: a step budget of 2 admits exactly 2 roots in one step")
	check(tight.open_root(2) > 0 and tight.root_count() == 3, "positive: the next step admits again")
	var described := tight.diagnostics()
	described["roots"] = 99
	check(int(tight.diagnostics()["roots"]) == tight.root_count(), "diagnostics() hands out a new dictionary")


# ------------------------------------------------------------------ route --

func _provenance(team: int, source: int, instigator_team: int, instigator_id: int) -> HitProvenance:
	return HitProvenance.new(team, source, DamageSource.NONE, &"", Rules.ATTACK_KEY_POISON, 0, 0, instigator_team,
		instigator_id, 7, 0, Rules.field_policy() as TargetPolicy, false)


func _test_route() -> void:
	var legacy_none := HitProvenance.legacy(DamageSource.NONE) as HitProvenance
	var legacy_melee := HitProvenance.legacy(DamageSource.MELEE) as HitProvenance
	check(RewardEligibility.pipeline_route(null) == RewardEligibility.ROUTE_LEGACY, "no killing hit (fixture notice) -> legacy")
	check(RewardEligibility.pipeline_route(legacy_none) == RewardEligibility.ROUTE_LEGACY
		and RewardEligibility.pipeline_route(legacy_none, true) == RewardEligibility.ROUTE_LEGACY,
		"legacy NONE keeps today's pipeline (assist input ignored)")
	check(RewardEligibility.pipeline_route(legacy_melee) == RewardEligibility.ROUTE_LEGACY, "legacy melee -> legacy")
	var player_shot := HitProvenance.new(CombatTeam.PLAYER, 5, DamageSource.PROJECTILE, &"pistol", &"primary_shot", 1, 9,
		CombatTeam.PLAYER, 5, 9, 0)
	var anonymous_shot := HitProvenance.new(CombatTeam.PLAYER, 0, DamageSource.PROJECTILE, &"", &"", 0, 0, CombatTeam.PLAYER, 0)
	check(RewardEligibility.pipeline_route(player_shot) == RewardEligibility.ROUTE_LEGACY, "a migrated player shot -> legacy")
	check(RewardEligibility.pipeline_route(anonymous_shot) == RewardEligibility.ROUTE_LEGACY,
		"an anonymous PLAYER-team shot keeps today's pipeline (unchanged contract)")
	var causal := _provenance(CombatTeam.ENEMY, 40, CombatTeam.PLAYER, 5)
	var pure := _provenance(CombatTeam.ENEMY, 40, CombatTeam.ENEMY, 40)
	var anonymous_causal := _provenance(CombatTeam.ENEMY, 40, CombatTeam.PLAYER, 0)
	var environment := _provenance(CombatTeam.ENVIRONMENT, 40, CombatTeam.ENVIRONMENT, 40)
	check(RewardEligibility.pipeline_route(causal) == RewardEligibility.ROUTE_CAUSAL, "enemy source + player instigator -> causal")
	check(RewardEligibility.pipeline_route(causal, true) == RewardEligibility.ROUTE_CAUSAL, "causal wins over an assist")
	check(RewardEligibility.pipeline_route(pure) == RewardEligibility.ROUTE_NONE, "pure enemy -> none")
	check(RewardEligibility.pipeline_route(pure, true) == RewardEligibility.ROUTE_ASSIST, "pure enemy + frozen assist -> assist")
	check(RewardEligibility.pipeline_route(anonymous_causal) == RewardEligibility.ROUTE_NONE,
		"an anonymous player instigator fails closed (never invents credit)")
	check(RewardEligibility.pipeline_route(anonymous_causal, true) == RewardEligibility.ROUTE_ASSIST, "... but a real assist still counts")
	check(RewardEligibility.pipeline_route(environment) == RewardEligibility.ROUTE_NONE
		and RewardEligibility.pipeline_route(environment, true) == RewardEligibility.ROUTE_ASSIST, "environment source: none / assist")
	var causal_decision := RewardEligibility.decide(causal, true, false, false)
	check(bool(causal_decision["xp_and_drops"]) and bool(causal_decision["kill_credit"]), "causal: XP / drops and kill credit")
	check(not bool(causal_decision["coin_drop_eligible"]) and not bool(causal_decision["ultimate_charge"])
		and not bool(causal_decision["weapon_procs"]) and not bool(causal_decision["coin_credit"]), "causal: no Coin, charge or proc")
	var assist_decision := RewardEligibility.decide(pure, true, false, false, true)
	check(StringName(assist_decision["kill_class"]) == RewardEligibility.CLASS_ASSIST and bool(assist_decision["xp_and_drops"])
		and bool(assist_decision["assist_credit"]), "assist: XP / drops and assist credit")
	check(not bool(assist_decision["kill_credit"]) and not bool(assist_decision["coin_drop_eligible"])
		and not bool(assist_decision["ultimate_charge"]) and not bool(assist_decision["weapon_procs"]),
		"assist: NO kill credit, Coin, charge or proc")
	var none_decision := RewardEligibility.decide(pure, true, false, false)
	check(not bool(none_decision["xp_and_drops"]) and not bool(none_decision["kill_credit"])
		and not bool(none_decision["assist_credit"]) and not bool(none_decision["coin_drop_eligible"]), "none: nothing at all")
	var direct := RewardEligibility.decide(player_shot, true, false, false)
	check(bool(direct["coin_drop_eligible"]) and bool(direct["ultimate_charge"]), "positive control: a direct regular kill keeps its rules")
	check(DamageSource.is_player_attributed(DamageSource.NONE) == false, "the killing kind NONE is never player-attributed (no economy)")
	check(not DamageSource.may_detonate_mark(DamageSource.NONE) and not DamageSource.may_spread_bleed(DamageSource.NONE)
		and not DamageSource.counts_for_soul_harvest(DamageSource.NONE) and not DamageSource.is_direct_weapon(DamageSource.NONE),
		"NONE kills fire no weapon proc and no charge")
	check(causal.permits(CombatTeam.ENEMY, 41, CombatTeam.EFFECT_DAMAGE) and not causal.permits(CombatTeam.ENEMY, 40,
		CombatTeam.EFFECT_DAMAGE), "the frozen field provenance: other enemies yes, its own owner never")
	check(not causal.legacy_bridge and causal.damage_kind == DamageSource.NONE and causal.is_player_instigated()
		and not causal.is_player_source(), "the poison is enemy-owned damage with explicit player credit")
	# Fix01 (proc boundary): an enemy-owned positive identity that carries a
	# player WEAPON kind under the explicit same-team DAMAGE policy.
	var enemy_melee := HitProvenance.new(CombatTeam.ENEMY, 777, DamageSource.MELEE, &"unknown", &"independent_control", 901, 902,
		CombatTeam.ENEMY, 777, 902, 0, Rules.field_policy() as TargetPolicy)
	check(enemy_melee.is_valid() and RewardEligibility.pipeline_route(enemy_melee) == RewardEligibility.ROUTE_NONE
		and RewardEligibility.pipeline_route(enemy_melee, true) == RewardEligibility.ROUTE_ASSIST,
		"negative: an enemy-owned MELEE kill takes the enemy-field branch (none / assist), never the legacy proc pipeline")
	var enemy_melee_decision := RewardEligibility.decide(enemy_melee, true, false, false)
	check(DamageSource.counts_for_soul_harvest(DamageSource.MELEE) and not bool(enemy_melee_decision["weapon_procs"])
		and not bool(enemy_melee_decision["soul_harvest"]) and not bool(enemy_melee_decision["powder_mark"])
		and not bool(enemy_melee_decision["bleed_spread"]), "negative: a weapon kind on an enemy-owned hit grants no proc")
	var player_melee := HitProvenance.new(CombatTeam.PLAYER, 5, DamageSource.MELEE, &"scythe", &"swing", 2, 10,
		CombatTeam.PLAYER, 5, 10, 0)
	var player_melee_decision := RewardEligibility.decide(player_melee, true, false, false)
	check(RewardEligibility.pipeline_route(player_melee) == RewardEligibility.ROUTE_LEGACY
		and bool(player_melee_decision["soul_harvest"]) and bool(player_melee_decision["weapon_procs"]),
		"positive control: a PLAYER MELEE kill keeps the legacy route and its Soul Harvest proc")


# ---------------------------------------------------------------- context --

func _test_context() -> void:
	var hit := _provenance(CombatTeam.ENEMY, 40, CombatTeam.PLAYER, 5)
	var context := EffectContext.new(3, &"infectious_puddle", Rules.MODE_EXPOSURE, 40, "p:3", 7, 0, 1, hit)
	check(context.frozen and context.is_valid() and context.is_player_caused(), "a valid frozen context")
	context.set("root_token", 99)
	context.ledger_key = "p:4"
	context.provenance = null
	check(context.root_token == 7 and context.ledger_key == "p:3" and context.provenance == hit and context.writes_refused == 3,
		"every later write is refused and counted")
	check(not EffectContext.new(0, &"x", 1, 1, "k", 1, 0, 1, hit).is_valid() and not EffectContext.new(1, &"x", 1, 1, "", 1, 0, 1, hit).is_valid()
		and not EffectContext.new(1, &"x", 1, 1, "k", 1, 0, 1, null).is_valid(), "invalid contexts are recognised")
	var described := context.describe()
	described["root_token"] = 1
	check(context.root_token == 7, "describe() hands out a new dictionary")
	var death := DeathContext.new(12, Vector3.ONE, DamageSource.NONE, &"walker", hit, true)
	check(death.player_assist_qualified() and death.get_killing_hit() == hit, "the assist fact is frozen with the context")
	death.set("_player_assist", false)
	check(death.player_assist_qualified(), "the assist fact cannot be rewritten")
	check(not DeathContext.new(12, Vector3.ONE, DamageSource.NONE).player_assist_qualified(), "the default is no assist")
	var keys := death.describe().keys()
	keys.sort()
	check(keys == ["cause", "definition_id", "frozen", "position", "victim_id"], "DeathContext.describe() keeps its 5 golden keys")
	check(hit.frozen and hit.policy == Rules.field_policy(), "the provenance carries the explicit field policy")
	check(context.describe().has("provenance") and (context.describe()["provenance"] as Dictionary).get("instigator_id") == 5,
		"diagnostics describe the frozen instigator")


# ----------------------------------------------------------------- freeze --

func _stub(source: String) -> Node3D:
	var script := GDScript.new()
	script.source_code = source
	script.reload()
	var node := Node3D.new()
	node.set_script(script)
	root.add_child(node)
	return node


func _poison_definition() -> EnemyDefinition:
	var enemy_definition := EnemyDefinition.new()
	var puddle := HazardDefinition.new()
	enemy_definition.death_hazard = puddle
	return enemy_definition


func _dead(killing: HitProvenance, enemy_definition: EnemyDefinition) -> Node3D:
	var node := _stub(DEAD_STUB)
	node.set("definition", enemy_definition)
	node.set("death", DeathContext.new(node.get_instance_id(), Vector3.ZERO, DamageSource.NONE, &"bloated", killing))
	return node


func _test_freeze() -> void:
	var service := Interactions.new()
	service.player_id = 4242
	var slam := HazardDefinition.new()
	slam.id = &"boss_slam"
	var pulse := HazardDefinition.new()
	pulse.id = &"boss_pulse"
	var foreign := HazardDefinition.new()
	foreign.id = &"test_foreign_puddle"
	var boss := _stub(BOSS_STUB)
	boss.add_to_group(&"bosses")
	boss.set("hazard_attack_serial", 3)
	# Gates.
	check((service.freeze_request(null, boss.get_instance_id())["context"]) == null, "null definition: no context")
	check((service.freeze_request(slam, 0)["context"]) == null, "anonymous source: no context")
	check((service.freeze_request(foreign, boss.get_instance_id())["context"]) == null, "a non-opted id: no context")
	var plain := _stub("extends Node3D\n")
	check((service.freeze_request(slam, plain.get_instance_id())["context"]) == null,
		"a listed boss id from a non-boss producer: no context")
	var not_boss := _stub(BOSS_STUB)
	check((service.freeze_request(slam, not_boss.get_instance_id())["context"]) == null, "the serial alone is not a boss")
	# Boss attack identity.
	var first := service.freeze_request(slam, boss.get_instance_id())["context"] as EffectContext
	var second := service.freeze_request(pulse, boss.get_instance_id())["context"] as EffectContext
	check(first != null and second != null and first.is_valid() and second.is_valid(), "slam centre and pulse are frozen")
	check(first.ledger_key == second.ledger_key and first.root_token == second.root_token and first.effect_id != second.effect_id,
		"pieces of ONE attack share ledger and root, each piece has its own id")
	check(first.mode == Rules.MODE_DISCRETE and first.generation == 0 and first.owner_id == boss.get_instance_id(),
		"discrete, generation 0, owned by the boss")
	check(not first.is_player_caused() and first.provenance.instigator_team == CombatTeam.ENEMY
		and first.provenance.attack_key == Rules.ATTACK_KEY_BOSS_GROUND and first.provenance.attack_id == 3,
		"a boss attack credits the boss, never the player")
	check(service.budget.effects_of(first.root_token) == 2, "two root effects counted")
	boss.set("hazard_attack_serial", 4)
	var later := service.freeze_request(slam, boss.get_instance_id())["context"] as EffectContext
	check(later != null and later.ledger_key != first.ledger_key and later.root_token != first.root_token,
		"a genuine later attack (new serial) gets a new ledger and root")
	boss.set("hazard_attack_serial", 3)
	# Death roots.
	var bloated_definition := _poison_definition()
	var by_melee := _dead(HitProvenance.legacy(DamageSource.MELEE) as HitProvenance, bloated_definition)
	var melee_root := service.freeze_request(bloated_definition.death_hazard, by_melee.get_instance_id())
	var melee_context := melee_root["context"] as EffectContext
	check(melee_context != null and not bool(melee_root["suppress"]) and melee_context.mode == Rules.MODE_EXPOSURE,
		"a legacy melee kill leaves a poison root")
	check(melee_context.provenance.instigator_team == CombatTeam.PLAYER and melee_context.provenance.instigator_id == 4242
		and service.legacy_player_conversions == 1, "DELIBERATE conversion: the legacy player family names the actual run player")
	check(melee_context.provenance.source_team == CombatTeam.ENEMY and melee_context.provenance.source_id == by_melee.get_instance_id()
		and melee_context.provenance.damage_kind == DamageSource.NONE, "the poison stays enemy-owned (DamageSource.NONE)")
	check(melee_context.ledger_key.begins_with("p:") and melee_context.generation == 0, "one INDIVIDUAL puddle ledger, generation 0")
	var by_none := _dead(HitProvenance.legacy(DamageSource.NONE) as HitProvenance, bloated_definition)
	var none_context := service.freeze_request(bloated_definition.death_hazard, by_none.get_instance_id())["context"] as EffectContext
	check(none_context != null and none_context.provenance.instigator_team == CombatTeam.ENEMY
		and not none_context.is_player_caused(), "negative: a legacy NONE (hazard / debug) kill never invents player credit")
	var shot := HitProvenance.new(CombatTeam.PLAYER, 4242, DamageSource.PROJECTILE, &"pistol", &"primary_shot", 1, 77,
		CombatTeam.PLAYER, 4242, 77, 0)
	var by_shot := _dead(shot, bloated_definition)
	var shot_context := service.freeze_request(bloated_definition.death_hazard, by_shot.get_instance_id())["context"] as EffectContext
	check(shot_context != null and shot_context.is_player_caused() and shot_context.provenance.instigator_id == 4242
		and shot_context.provenance.chain_root_id == shot_context.root_token, "a migrated player shot: causal root with the shooter id")
	var anonymous := HitProvenance.new(CombatTeam.PLAYER, 0, DamageSource.PROJECTILE, &"", &"", 0, 0, CombatTeam.PLAYER, 0)
	var by_anonymous := _dead(anonymous, bloated_definition)
	var anonymous_context := service.freeze_request(bloated_definition.death_hazard, by_anonymous.get_instance_id())["context"] as EffectContext
	check(anonymous_context != null and not anonymous_context.is_player_caused(), "an anonymous player hit never invents credit")
	var wrong_definition := EnemyDefinition.new()
	wrong_definition.death_hazard = HazardDefinition.new()
	var foreign_death := _dead(shot, wrong_definition)
	check((service.freeze_request(bloated_definition.death_hazard, foreign_death.get_instance_id())["context"]) == null,
		"another enemy's death hazard definition is not this producer's own")
	var alive := _stub(DEAD_STUB)
	alive.set("definition", bloated_definition)
	check((service.freeze_request(bloated_definition.death_hazard, alive.get_instance_id())["context"]) == null,
		"a LIVE enemy (no death context) never produces a poison root")
	# Follow-ups.
	var child_killer := shot_context.provenance
	var by_poison := _dead(child_killer, bloated_definition)
	var child := service.freeze_request(bloated_definition.death_hazard, by_poison.get_instance_id())
	var child_context := child["context"] as EffectContext
	check(child_context != null and not bool(child["suppress"]) and child_context.generation == 1
		and child_context.root_token == shot_context.root_token, "a poison kill leaves a generation-1 follow-up of the same root")
	check(child_context.is_player_caused() and child_context.provenance.instigator_id == 4242
		and child_context.provenance.source_id == by_poison.get_instance_id(), "the causal instigator is CARRIED explicitly")
	check(service.descendants_admitted == 1, "one follow-up admitted")
	var deep_hit := HitProvenance.new(CombatTeam.ENEMY, 50, DamageSource.NONE, &"", Rules.ATTACK_KEY_POISON, 0, 0,
		CombatTeam.PLAYER, 4242, shot_context.root_token, 4, Rules.field_policy() as TargetPolicy)
	var deep := service.freeze_request(bloated_definition.death_hazard, _dead(deep_hit, bloated_definition).get_instance_id())
	check(deep["context"] == null and bool(deep["suppress"]), "a generation-5 follow-up is refused: NO descendant field")
	var stale_hit := HitProvenance.new(CombatTeam.ENEMY, 50, DamageSource.NONE, &"", Rules.ATTACK_KEY_POISON, 0, 0,
		CombatTeam.PLAYER, 4242, 999999, 1, Rules.field_policy() as TargetPolicy)
	var stale := service.freeze_request(bloated_definition.death_hazard, _dead(stale_hit, bloated_definition).get_instance_id())
	check(stale["context"] == null and bool(stale["suppress"]), "an unknown / released root never reopens")
	var boss_kill := first.provenance
	var by_slam := service.freeze_request(bloated_definition.death_hazard, _dead(boss_kill, bloated_definition).get_instance_id())
	var slam_child := by_slam["context"] as EffectContext
	check(slam_child != null and slam_child.generation == 1 and slam_child.root_token == first.root_token
		and not slam_child.is_player_caused(), "a slam-killed Bloated: a pure enemy follow-up of the boss root")
	check(service.descendants_suppressed == 2, "two follow-ups suppressed")
	# Fix01 completion. Nine contexts were frozen over eight ledgers: the slam
	# centre and the pulse share ONE attack ledger; every refusal added none.
	check(service.contexts_frozen == 9 and service.ledger_count() == 8,
		"nine frozen contexts, eight ledgers (two pieces of one attack share one); refusals store nothing")
	check(first.epoch == service.budget.epoch() and later.epoch == first.epoch and melee_context.epoch == first.epoch,
		"every context froze the current epoch")
	# The producer may be freed at once: the context holds values only.
	var melee_owner := by_melee.get_instance_id()
	by_melee.free()
	check(melee_context.is_valid() and melee_context.owner_id == melee_owner
		and melee_context.provenance.source_id == melee_owner, "a freed producer leaves its frozen context intact")
	# Boundary: further boss attacks stop at a budget bound and every refused
	# attack creates neither a context nor a ledger (the field keeps its old,
	# player-only behaviour).
	var ledgers_before := service.ledger_count()
	var refused_before := service.roots_refused
	var opened := 0
	for index in range(40):
		boss.set("hazard_attack_serial", 100 + index)
		if service.freeze_request(slam, boss.get_instance_id())["context"] != null:
			opened += 1
	check(opened > 0 and opened < 40 and service.roots_refused == refused_before + 40 - opened
		and service.ledger_count() == ledgers_before + opened, "boundary: excess boss roots are refused safely, nothing stored")
	check(service.budget.step_used() <= Rules.MAX_CHAIN_EFFECTS_PER_STEP and service.budget.root_count() <= Rules.MAX_TRACKED_ROOTS,
		"the confirmed per-step bound and the tracked-root bound both hold")
	boss.set("hazard_attack_serial", 3)
	# Closed.
	service.close()
	var closed := service.freeze_request(bloated_definition.death_hazard, by_shot.get_instance_id())
	check(closed["context"] == null and not bool(closed["suppress"]), "closed: no context (a root refusal keeps the old hazard)")
	check(service.is_closed() and service.ledger_count() == 0, "closed drops every ledger")
	check(service.budget.is_closed(), "closed budget")
	for node in root.get_children():
		if node is Node3D:
			node.queue_free()


# ------------------------------------------------------------------ clock --

func _test_clock() -> void:
	var service := Interactions.new()
	var rate := int(Engine.physics_ticks_per_second)
	check(service.active_step() == 0 and service.active_seconds() == 0.0, "the clock starts at zero")
	check(service.assist_window_steps() == Rules.steps_for_seconds(5.0, rate), "assist window = 5 s of physics steps")
	check(service.persistent_interval_steps() == Rules.steps_for_seconds(1.0, rate), "persistent interval = 1 s")
	for index in range(10):
		service.tick(1.0 / float(rate))
	check(service.active_step() == 10, "ten ticks, ten steps")
	check(is_equal_approx(service.active_seconds(), 10.0 / float(rate)), "active seconds integrate the deltas")
	service.tick(NAN)
	check(service.active_step() == 11 and is_finite(service.active_seconds()), "an invalid delta still counts the step, never NaN")
	service.resolve(1.0 / 60.0)
	check(service.hits_offered == 0, "without a hazard field nothing is resolved")
