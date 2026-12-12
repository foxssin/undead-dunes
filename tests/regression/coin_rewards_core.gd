extends SceneTree

# ---------------------------------------------------------------------------
# COIN REWARDS CORE: the Coin Rewards package (docs/COIN_REWARDS.md) WITHOUT
# gameplay scenes. Headless. NOT RUN by the author (no engine access); the
# coordinator runs it.
#
#   rules        no automatic kill / time / boss Coins (points unchanged), the
#                legacy coin_seconds remainder stays inert, the fixed claim
#                amounts (pickup n x 20, boss chest 100), invalid sources and
#                amounts, the wallet ceiling (whole claim or nothing), the
#                receipt shares, the unchanged Cistern 100 / +2 claim
#   rng          the independent Coin stream (derive_seed, never the
#                Resonance seed), EXACTLY one draw per roll, a replicated
#                deterministic sequence (no Monte Carlo assertion), the
#                controller drawing nothing for ineligible / refused /
#                duplicate / boss deaths, a positioned stream producing one
#                exact drop
#   ledger       CoinDropModel: merge radius, floors, new / merge / aggregate
#                at the 128 cap (position kept), the area bound, refusals,
#                exact conservation, erase-first collection, the 1.75 m /
#                Resonance radius, sanitized radii, vertical tolerance, area
#                isolation, travel settling, NO expiry, the step bound
#   entitlement  ProgressRun: one roll per accepted kill token, issue / merge
#                / claim once, boss-chest entitlements (eligible, untainted,
#                exact key, forged keys never burn), the one-shot claim
#                serial, the SECURED reward window (open, Coin claims only,
#                close, never reopened), a refusing sink consumes once
#   service      GameProgress under leases: verified claims credit the wallet
#                and the receipt; forged payloads, foreign / stale / closed /
#                tainted runs pay 0; the reward window survives RESULT only
#                for Coin claims and closes at begin_run and lease
#                boundaries; wallet ceiling; accepted-pending-save (pickups
#                ride the checkpoint cadence, boss chests save), save failure
#                retry without double credit, read-only in memory; the
#                Cistern claim is never paid again as a Coin claim
#   chest        RewardChestModel: boss Coin claims (Coins-only chests,
#                malformed values refused), exact merges keep every claim
#                identity, handed out once by the first payout
#
# Each section prints "SECTION <name>" and "SECTION <name> checks=N"; a section
# below its minimum fails as "FAIL: SECTION INCOMPLETE". The summary is
# "COIN REWARDS CORE checks=N failures=M sections=K/6".
#
# Run: <godot_console.exe> --headless --path . --audio-driver Dummy \
#          --script res://tests/regression/coin_rewards_core.gd
# All four persistence leases are taken first; the real input/locale/audio/
# progress files are compared by SHA-256. Every store is in memory.
# ---------------------------------------------------------------------------

const EconomyRules := preload("res://scripts/economy/meta_economy_rules.gd")
const Economy := preload("res://scripts/progression/profiles/profile_economy.gd")
const CoinModel := preload("res://scripts/coins/coin_drop_model.gd")
const CoinController := preload("res://scripts/coins/coin_drop_controller.gd")
const CoinArt := preload("res://scripts/coins/coin_art.gd")
const FaultyStore := preload("res://tests/fixtures/faulty_memory_profile_store.gd")
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
# Exactly the unconditional checks of each section (no section may pass short).
const SECTION_MINIMUMS := {"rules": 20, "rng": 13, "ledger": 32, "entitlement": 32, "service": 35, "chest": 15}
const GUN := &"gunslinger"
const HOME := &"home"
const CISTERN := &"cistern"

var checks := 0
var failures := 0
var section := ""
var section_counts := {}
var sections_complete := 0
var gi: Node
var gl: Node
var ga: Node
var gp: Node
var local: ProfileOwner
# Pure-sink bookkeeping (see _pure_sink).
var refuse_coin_claims := false
var sink_claims: Array[Dictionary] = []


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
	_run_suite.call_deferred()


func _run_suite() -> void:
	gi = root.get_node("GameInput")
	gl = root.get_node("GameLocale")
	ga = root.get_node("GameAudio")
	gp = root.get_node("GameProgress")
	local = ProfileOwner.local_owner()
	var stamps := _file_stamps()
	gi.begin_debug_lease()
	gl.begin_debug_lease()
	ga.debug_persistence_leases += 1
	gp.begin_debug_lease()
	begin_section("rules")
	_test_rules()
	end_section()
	begin_section("rng")
	await _test_rng()
	end_section()
	begin_section("ledger")
	_test_ledger()
	end_section()
	begin_section("entitlement")
	_test_entitlement()
	end_section()
	begin_section("service")
	await _test_service()
	end_section()
	begin_section("chest")
	_test_chest()
	end_section()
	gp.end_debug_lease()
	gl.end_debug_lease()
	gi.end_debug_lease()
	ga.debug_persistence_leases = maxi(0, int(ga.debug_persistence_leases) - 1)
	section = "teardown"
	check(_file_stamps() == stamps, "the real input/locale/audio/progress files are byte-identical (SHA-256)")
	await create_timer(0.2, true, false, true).timeout
	print("COIN REWARDS CORE checks=%d failures=%d sections=%d/%d" % [checks, failures, sections_complete,
		SECTION_MINIMUMS.size()])
	quit(0 if failures == 0 and sections_complete == SECTION_MINIMUMS.size() else 1)


func _file_stamps() -> Dictionary:
	var result := {}
	for path: String in PERSISTED:
		result[path] = FileAccess.get_sha256(path) if FileAccess.file_exists(path) else "missing"
	return result


func frames(count: int) -> void:
	for index in range(count):
		await process_frame


func _pure_sink(run: ProgressRun, kind: StringName, payload: Dictionary) -> bool:
	# A minimal stand-in for the service: it reads every Coin claim back through
	# the one-shot serial (exactly like GameProgress) and records it.
	if kind != ProgressRun.KIND_COIN_CLAIM:
		return true
	if refuse_coin_claims:
		return false
	var claim: Dictionary = run.take_coin_claim(int(payload.get("claim", 0)))
	if claim.is_empty():
		return false
	sink_claims.append(claim)
	payload["result"] = {"ok": true, "coins": int(claim.coins), "source": claim.source}
	return true


func _pure_run(eligible: bool = true) -> ProgressRun:
	var facts := {"character_id": GUN, "mode": &"endless", "eligible": eligible}
	if not eligible:
		facts["taint_reason"] = "debug_fixture"
	return ProgressRun.new(1, facts, _pure_sink)


# ------------------------------------------------------------------ rules --

func _test_rules() -> void:
	check(EconomyRules.COIN_DROP_PERCENT == 5 and EconomyRules.COIN_DROP_VALUE == 20 and EconomyRules.BOSS_CHEST_COINS == 100,
		"the confirmed balance: 5 % x 20 Coins per pickup, 100 per boss chest")
	check(EconomyRules.COIN_DROP_PERCENT * EconomyRules.COIN_DROP_VALUE == 100,
		"the mean stays 1 Coin per eligible kill (5 % x 20 = 100 per 100 kills)")
	var preview := EconomyRules.preview(300, 300, 1)
	check(int(preview.coins) == 0 and int(preview.points) == 5, "kills, time and a boss mint no Coins; points unchanged (5)")
	check(int(EconomyRules.preview(150, 0, 0).points) == 1 and int(EconomyRules.preview(0, 180, 0).points) == 1
		and int(EconomyRules.preview(0, 0, 1).points) == 2, "Skill Point rates unchanged (150 kills / 180 s / +2 per boss)")
	# The legacy remainder is inert: never read, never written, never paid.
	var legacy := Economy.new()
	legacy.coin_seconds = 5
	var mark := {}
	EconomyRules.apply_runtime(legacy, GUN, {"economy_kills": 10, "qualified_seconds": 601, "economy_bosses": 2}, mark)
	check(legacy.coins == 0 and legacy.coin_seconds == 5, "a legacy 5 s remainder plus 601 s never mints a Coin (still 5)")
	check(int(EconomyRules.receipt(mark).coins) == 0 and int(EconomyRules.receipt(mark).seconds) == 601,
		"the settlement receipt records the seconds but no Coins")
	# Claim validation (fixed amounts only).
	var valid_pickup := EconomyRules.is_valid_coin_claim(EconomyRules.CLAIM_PICKUP, 20) \
		and EconomyRules.is_valid_coin_claim(EconomyRules.CLAIM_PICKUP, 60)
	check(valid_pickup, "pickup claims of 20 and of merged 3 x 20 are valid")
	check(not EconomyRules.is_valid_coin_claim(EconomyRules.CLAIM_PICKUP, 30)
		and not EconomyRules.is_valid_coin_claim(EconomyRules.CLAIM_PICKUP, 0)
		and not EconomyRules.is_valid_coin_claim(EconomyRules.CLAIM_PICKUP, -20)
		and not EconomyRules.is_valid_coin_claim(EconomyRules.CLAIM_PICKUP, EconomyRules.MAX_PICKUP_CLAIM + 20),
		"odd, zero, negative and oversized pickup amounts are refused")
	check(EconomyRules.is_valid_coin_claim(EconomyRules.CLAIM_BOSS_CHEST, 100)
		and not EconomyRules.is_valid_coin_claim(EconomyRules.CLAIM_BOSS_CHEST, 200)
		and not EconomyRules.is_valid_coin_claim(EconomyRules.CLAIM_BOSS_CHEST, 20), "a boss chest claim is exactly 100")
	check(not EconomyRules.is_valid_coin_claim(&"cistern_trial", 100) and not EconomyRules.is_valid_coin_claim(&"kill", 1)
		and not EconomyRules.is_valid_coin_claim(&"", 20), "unknown sources (incl. the Cistern trial id) are never a Coin claim")
	var wallet := Economy.new()
	var claim_mark := {}
	var refused := EconomyRules.credit_coin_claim(wallet, EconomyRules.CLAIM_PICKUP, 30, claim_mark)
	check(not bool(refused.ok) and int(refused.coins) == 0 and wallet.coins == 0 and claim_mark.is_empty(),
		"an invalid claim changes nothing (wallet, receipt)")
	var paid := EconomyRules.credit_coin_claim(wallet, EconomyRules.CLAIM_PICKUP, 40, claim_mark)
	check(bool(paid.ok) and int(paid.coins) == 40 and wallet.coins == 40 and wallet.coins_earned == 40,
		"a valid merged pickup credits exactly 40")
	EconomyRules.credit_coin_claim(wallet, EconomyRules.CLAIM_BOSS_CHEST, 100, claim_mark)
	var trial := EconomyRules.credit_trial_reward(wallet, GUN, EconomyRules.TRIAL_CISTERN, claim_mark)
	var receipt := EconomyRules.receipt(claim_mark)
	check(bool(trial.ok) and int(trial.coins) == 100 and int(trial.points) == 2, "the Cistern claim is unchanged: 100 Coins + 2 points")
	check(int(receipt.coins) == 240 and int(receipt.pickup_coins) == 40 and int(receipt.boss_coins) == 100
		and int(receipt.trial_coins) == 100 and int(receipt.trial_points) == 2 and int(receipt.points) == 2,
		"the receipt names every share exactly (40 + 100 + 100)")
	check(wallet.coins == 240 and wallet.points(GUN) == 2, "the wallet equals the receipt")
	# Wallet ceiling: the whole claim or nothing (never truncated).
	var full := Economy.new()
	full.coins = Economy.MAX_VALUE - 10
	full.coins_earned = Economy.MAX_VALUE
	var capped := EconomyRules.credit_coin_claim(full, EconomyRules.CLAIM_PICKUP, 20, {})
	check(not bool(capped.ok) and full.coins == Economy.MAX_VALUE - 10, "a wallet 10 below its ceiling refuses a 20 claim unchanged")
	check(not bool(EconomyRules.credit_coin_claim(full, EconomyRules.CLAIM_BOSS_CHEST, 100, {}).ok),
		"the same ceiling refuses a boss chest claim")
	full.coins = Economy.MAX_VALUE - 20
	check(bool(EconomyRules.credit_coin_claim(full, EconomyRules.CLAIM_PICKUP, 20, {}).ok) and full.coins == Economy.MAX_VALUE,
		"a claim that fits exactly is credited whole")
	check(not EconomyRules.can_credit_coins(null, 20) and not EconomyRules.can_credit_coins(Economy.new(), 0),
		"no economy or a zero amount can never be credited")
	var spent := Economy.new()
	spent.coins_earned = Economy.MAX_VALUE
	check(bool(EconomyRules.credit_coin_claim(spent, EconomyRules.CLAIM_PICKUP, 20, {}).ok) and spent.coins == 20,
		"saturated lifetime telemetry never blocks a Coin claim")


# -------------------------------------------------------------------- rng --

func _test_rng() -> void:
	check(CoinController.derive_seed(0) == 0, "loot seed 0 -> a randomized Coin stream (0)")
	check(CoinController.derive_seed(5353) == CoinController.derive_seed(5353) and CoinController.derive_seed(5353) != 0,
		"a fixed loot seed derives the same Coin seed every time")
	check(CoinController.derive_seed(5353) != ResonanceGlandModel.derive_seed(5353),
		"the Coin stream is independent of the Resonance Gland stream (different salt)")
	# Exactly ONE random number per roll.
	var a := RandomNumberGenerator.new()
	var b := RandomNumberGenerator.new()
	a.seed = 777
	b.seed = 777
	var hit := CoinController.roll_hits(a)
	var reference := b.randi_range(1, 100)
	check(a.state == b.state and hit == (reference <= 5), "one roll consumes exactly one draw (randi_range 1..100 <= 5)")
	# A replicated deterministic sequence (no statistical assertion needed).
	var c := RandomNumberGenerator.new()
	var d := RandomNumberGenerator.new()
	c.seed = 9001
	d.seed = 9001
	var same := true
	var hits := 0
	for index in range(2000):
		var rolled := CoinController.roll_hits(c)
		same = same and rolled == (d.randi_range(1, 100) <= EconomyRules.COIN_DROP_PERCENT)
		if rolled:
			hits += 1
	check(same, "2000 rolls equal the replicated sequence one by one")
	check(hits > 0 and hits < 2000, "the fixed sequence holds both hits and misses (%d hits)" % hits)
	# The controller: setup seeds its own stream; refusals draw NOTHING.
	var flow := RunFlow.new()
	var run := _pure_run()
	var coins: Node = CoinController.new()
	root.add_child(coins)
	coins.setup(flow, null, null, null, 5353, run)
	coins.set_area_context(HOME, Rect2(-50.0, -50.0, 100.0, 100.0))
	check(int(coins.seed_value) == CoinController.derive_seed(5353), "the controller seeds its stream from the loot seed")
	var state_before: int = coins.rng.state
	run.record_kill(&"walker", 11)
	check(StringName(coins.on_enemy_killed(Vector3(1.0, 0.0, 1.0), 11, false)) == CoinController.RESULT_INELIGIBLE
		and int(coins.rng.state) == state_before, "an ineligible death draws no random number")
	check(StringName(coins.on_enemy_killed(Vector3(1.0, 0.0, 1.0), 999, true)) == CoinController.RESULT_REFUSED
		and int(coins.rng.state) == state_before, "an unaccepted kill token is refused before the roll")
	run.record_kill(&"dune_abomination", 12)
	run.record_scheduled_boss(12, true)
	check(StringName(coins.on_enemy_killed(Vector3(1.0, 0.0, 1.0), 12, true)) == CoinController.RESULT_REFUSED
		and int(coins.rng.state) == state_before, "a boss token never rolls")
	# Position the stream at a known HIT with a probe (deterministic test
	# randomness), then roll for token 11 exactly once.
	var probe := RandomNumberGenerator.new()
	probe.seed = int(coins.rng.seed)
	probe.state = int(coins.rng.state)
	var positioned := false
	for attempt in range(500):
		var at: int = probe.state
		if probe.randi_range(1, 100) <= EconomyRules.COIN_DROP_PERCENT:
			coins.rng.state = at
			positioned = true
			break
	check(positioned, "a hit position exists within 500 draws of the fixed stream")
	var hit_state: int = coins.rng.state
	check(StringName(coins.on_enemy_killed(Vector3(2.0, 0.0, 2.0), 11, true)) == CoinController.RESULT_DROP
		and int(coins.live_count()) == 1 and run.outstanding_coin_drops() == 1, "the positioned roll drops ONE pickup")
	var after_hit: int = coins.rng.state
	check(after_hit != hit_state and StringName(coins.on_enemy_killed(Vector3(2.0, 0.0, 2.0), 11, true))
		== CoinController.RESULT_REFUSED and int(coins.rng.state) == after_hit,
		"a replayed death of the same token is refused BEFORE any second draw")
	coins.queue_free()
	await frames(2)


# ----------------------------------------------------------------- ledger --

func _test_ledger() -> void:
	var model := CoinModel.new()
	var empty_plan: Dictionary = model.plan_drop(HOME, Vector3.ZERO)
	check(bool(empty_plan.ok) and StringName(empty_plan.kind) == &"new" and int(empty_plan.target) == 0, "an empty area plans a new record")
	var first := model.add_drop(HOME, Vector3.ZERO, 20, 1)
	check(first > 0 and model.live_count() == 1 and model.pending_coins() == 20, "a new record holds exactly 20")
	var near: Dictionary = model.plan_drop(HOME, Vector3(1.0, 0.0, 0.0))
	check(bool(near.ok) and StringName(near.kind) == &"merge" and int(near.target) == first, "a drop 1.0 m away merges")
	check(model.merge_into(first, 20) and int(model.get_record(first).coins) == 40 and model.live_count() == 1,
		"the merge adds the exact value (40) to the same record")
	var far: Dictionary = model.plan_drop(HOME, Vector3(1.3, 0.0, 0.0))
	check(bool(far.ok) and StringName(far.kind) == &"new", "a drop 1.3 m away is a new record (merge radius 1.2 m)")
	var upstairs: Dictionary = model.plan_drop(HOME, Vector3(0.5, 2.0, 0.0))
	check(bool(upstairs.ok) and StringName(upstairs.kind) == &"new", "a drop on another floor never merges")
	# Refusals.
	check(model.add_drop(HOME, Vector3(5.0, 0.0, 0.0), 0, 2) == 0 and model.add_drop(HOME, Vector3(5.0, 0.0, 0.0), 20, 0) == 0
		and model.add_drop(HOME, Vector3(5.0, 0.0, 0.0), 20, 1) == 0, "zero value, no entitlement and a duplicate entitlement are refused")
	check(model.add_drop(&"", Vector3(5.0, 0.0, 0.0), 20, 3) == 0 and model.add_drop(HOME, Vector3(NAN, 0.0, 0.0), 20, 3) == 0
		and not bool(model.plan_drop(HOME, Vector3(INF, 0.0, 0.0)).ok), "no area and non-finite points are refused")
	check(not model.merge_into(9999, 20) and not model.merge_into(first, 0) and not model.merge_into(first, -20),
		"merging into nothing or a non-positive value is refused")
	check(model.is_conserved() and model.dropped_coins == 40 and model.live_count() == 1, "the ledger is exactly conserved")
	# The 128-record cap: aggregation keeps the target's position.
	var capped := CoinModel.new()
	var drop_id := 100
	for index in range(CoinModel.MAX_RECORDS_PER_AREA):
		drop_id += 1
		capped.add_drop(HOME, Vector3(float(index % 16) * 2.0, 0.0, floorf(float(index) / 16.0) * 2.0), 20, drop_id)
	check(capped.area_count(HOME) == CoinModel.MAX_RECORDS_PER_AREA, "128 records fill one area")
	var over: Dictionary = capped.plan_drop(HOME, Vector3(100.0, 0.0, 100.0))
	check(bool(over.ok) and StringName(over.kind) == &"aggregate" and int(over.target) > 0, "the next far drop aggregates (never refused)")
	var target_before: Vector3 = capped.get_record(int(over.target)).home
	check(capped.merge_into(int(over.target), 20, true) and capped.area_count(HOME) == CoinModel.MAX_RECORDS_PER_AREA
		and (capped.get_record(int(over.target)).home as Vector3) == target_before and int(capped.get_record(int(over.target)).coins) == 40,
		"the aggregated value joins an existing record at ITS position (no teleport, count stays 128)")
	check(capped.add_drop(HOME, Vector3(200.0, 0.0, 200.0), 20, 9001) == 0, "a direct 129th record is refused")
	check(capped.add_drop(CISTERN, Vector3(0.0, 0.0, 0.0), 20, 9002) > 0, "another area still takes its own records")
	check(capped.aggregations == 1 and capped.is_conserved() and capped.pending_coins() == 130 * 20,
		"aggregation is exact: 130 drops = 2600 Coins pending")
	# The area bound (only areas that really received drops; at most 8).
	var areas := CoinModel.new()
	for index in range(CoinModel.MAX_AREAS):
		areas.add_drop(StringName("area_%d" % index), Vector3.ZERO, 20, 500 + index)
	var ninth: Dictionary = areas.plan_drop(&"area_x", Vector3.ZERO)
	check(not bool(ninth.ok) and StringName(ninth.reason) == &"areas" and areas.areas().size() == CoinModel.MAX_AREAS,
		"a 9th area is refused before any entitlement is issued")
	check(bool(areas.plan_drop(&"area_0", Vector3(9.0, 0.0, 0.0)).ok), "a known area still accepts drops")
	# Collection: radius, floors, erase-first, area isolation.
	var pick := CoinModel.new()
	var at := pick.add_drop(HOME, Vector3(1.74, 0.0, 0.0), 20, 1)
	var outside := pick.add_drop(HOME, Vector3(-1.8, 0.0, 0.0), 20, 2)
	var high := pick.add_drop(HOME, Vector3(0.0, 1.3, 1.0), 20, 3)
	var elsewhere := pick.add_drop(CISTERN, Vector3(0.5, 0.0, 0.0), 20, 4)
	var none: Array = pick.advance(0.0, Vector3.ZERO, HOME)
	check(none.is_empty() and int(pick.get_record(at).state) == CoinModel.State.ATTRACT
		and int(pick.get_record(outside).state) == CoinModel.State.GROUND, "1.74 m starts the pickup, 1.80 m does not (1.75 m)")
	check(int(pick.get_record(high).state) == CoinModel.State.GROUND, "a Coin 1.3 m above the feet is on another floor: not collected")
	check(int(pick.get_record(elsewhere).state) == CoinModel.State.GROUND, "another area's Coin is never touched")
	var got: Array = pick.advance(0.3, Vector3.ZERO, HOME)
	check(got.size() == 1 and int((got[0] as Dictionary).drop) == 1 and int((got[0] as Dictionary).coins) == 20
		and pick.get_record(at).is_empty(), "the flight completes in model time and the record is ERASED before it is returned")
	check(pick.advance(0.3, Vector3.ZERO, HOME).is_empty() and pick.collected_coins == 20 and pick.is_conserved(),
		"a repeated step collects nothing twice")
	var wide: Array = pick.advance(0.0, Vector3.ZERO, HOME, ResonanceGlandModel.BUFF_RADIUS)
	check(wide.is_empty() and int(pick.get_record(outside).state) == CoinModel.State.ATTRACT
		and int(pick.get_record(high).state) == CoinModel.State.GROUND, "the Resonance radius (7 m) reaches it; floors still apply")
	check(CoinModel.sanitized_radius(NAN) == CoinModel.PICKUP_RADIUS and CoinModel.sanitized_radius(-3.0) == CoinModel.PICKUP_RADIUS
		and CoinModel.sanitized_radius(100.0) == CoinModel.MAX_PICKUP_RADIUS, "invalid radii fall back to 1.75 m, huge ones clamp to 8 m")
	check(CoinModel.PICKUP_RADIUS == MutationShardModel.PICKUP_RADIUS and CoinModel.PICKUP_RADIUS == 1.75,
		"the base radius is the existing shard / Resonance source (1.75 m)")
	# Travel: flights of the area left fall back to their ground point.
	check(pick.settle_area_change(CISTERN) == 1 and int(pick.get_record(outside).state) == CoinModel.State.GROUND
		and (pick.get_record(outside).pos as Vector3) == (pick.get_record(outside).home as Vector3),
		"leaving the area lands its flight back on the ground (no collection)")
	# Invalid steps change nothing; no expiry by any amount of time.
	var still := CoinModel.new()
	var lone := still.add_drop(HOME, Vector3(30.0, 0.0, 0.0), 20, 7)
	check(still.advance(NAN, Vector3.ZERO, HOME).is_empty() and still.advance(-1.0, Vector3.ZERO, HOME).is_empty()
		and still.advance(0.1, Vector3(NAN, 0.0, 0.0), HOME).is_empty() and int(still.get_record(lone).state) == CoinModel.State.GROUND,
		"NaN / negative steps and a non-finite player collect nothing")
	for index in range(4000):
		still.advance(0.25, Vector3.ZERO, HOME)
	check(not still.get_record(lone).is_empty() and still.pending_coins() == 20, "1000 active seconds later the Coin is still there (no expiry)")
	var step_model := CoinModel.new()
	var distant := step_model.add_drop(HOME, Vector3(6.0, 0.0, 0.0), 20, 8)
	step_model.advance(10.0, Vector3.ZERO, HOME, 7.0)
	check(not step_model.get_record(distant).is_empty() and is_equal_approx(float(step_model.get_record(distant).t), CoinModel.MAX_STEP),
		"one long hitch advances a flight by at most MAX_STEP (0.25 s)")
	still.close()
	check(not bool(still.plan_drop(HOME, Vector3.ZERO).ok) and still.add_drop(HOME, Vector3.ZERO, 20, 99) == 0
		and still.advance(1.0, Vector3(30.0, 0.0, 0.0), HOME).is_empty() and still.pending_coins() == 20,
		"a closed ledger (RESULT) drops and collects nothing; the value stays unpaid")
	check(CoinArt.is_well_formed() and CoinArt.tier_count() == 3 and CoinArt.tier_of(20) == 0 and CoinArt.tier_of(40) == 1
		and CoinArt.tier_of(100) == 2, "three well-formed art tiers by value (20 / 40+ / 100+)")


# ------------------------------------------------------------ entitlement --

func _test_entitlement() -> void:
	sink_claims.clear()
	refuse_coin_claims = false
	var run := _pure_run()
	check(not run.begin_coin_roll(0) and not run.begin_coin_roll(41), "no roll without an accepted kill token")
	run.record_kill(&"walker", 41)
	check(run.begin_coin_roll(41) and not run.begin_coin_roll(41) and run.coin_rolls == 1, "exactly ONE roll per accepted kill token")
	check(run.issue_coin_drop(42) == 0, "no entitlement for a token that never rolled")
	var drop := run.issue_coin_drop(41)
	check(drop > 0 and run.coin_drop_value(drop) == 20 and run.issue_coin_drop(41) == 0, "one fixed 20-Coin entitlement per rolled token")
	run.record_kill(&"walker", 43)
	run.begin_coin_roll(43)
	check(run.issue_coin_drop(43, 9999) == 0 and run.coin_drop_value(drop) == 20, "merging into an unknown entitlement is refused")
	check(run.issue_coin_drop(43, drop) == drop and run.coin_drop_value(drop) == 40 and run.outstanding_coin_drops() == 1,
		"a merged pickup keeps ONE entitlement (40)")
	var claim := run.claim_coin_drop(drop)
	check(bool(claim.ok) and int(claim.coins) == 40 and sink_claims.size() == 1
		and StringName(sink_claims[0].source) == EconomyRules.CLAIM_PICKUP and int(sink_claims[0].coins) == 40,
		"the claim pays the server-owned value through the serial (40)")
	var again := run.claim_coin_drop(drop)
	check(not bool(again.ok) and StringName(again.reason) == &"unknown" and sink_claims.size() == 1, "a replayed claim pays nothing")
	check(not bool(run.claim_coin_drop(0).ok) and not bool(run.claim_coin_drop(-3).ok), "invented ids pay nothing")
	check(run.take_coin_claim(1).is_empty() and run.take_coin_claim(0).is_empty(), "no serial can be read outside a delivery")
	# Boss-chest entitlements.
	run.record_kill(&"dune_abomination", 50)
	run.record_scheduled_boss(50, true)
	run.record_kill(&"dune_abomination", 51)
	run.record_scheduled_boss(51, false)
	check(run.has_boss_coin_entitlement(50) and not run.has_boss_coin_entitlement(51),
		"only a currency-eligible boss owes chest Coins")
	check(not run.begin_coin_roll(50), "a boss token never rolls a ground Coin")
	var forged := run.claim_boss_coins(50, "boss:5000")
	check(not bool(forged.ok) and StringName(forged.reason) == &"unverified" and run.has_boss_coin_entitlement(50),
		"a forged chest key is refused and does NOT burn the genuine entitlement")
	check(not bool(run.claim_boss_coins(51, "boss:51").ok) and not bool(run.claim_boss_coins(777, "boss:777").ok),
		"an ineligible or unknown boss token pays nothing")
	var boss_paid := run.claim_boss_coins(50, "hunter:50")
	check(bool(boss_paid.ok) and int(boss_paid.coins) == 100 and StringName(sink_claims[sink_claims.size() - 1].source)
		== EconomyRules.CLAIM_BOSS_CHEST, "the genuine key pays the fixed 100 once")
	var boss_again := run.claim_boss_coins(50, "boss:50")
	check(not bool(boss_again.ok) and StringName(boss_again.reason) == &"claimed" and not run.has_boss_coin_entitlement(50),
		"the second chest key of the same kill finds it claimed")
	check(ProgressRun.is_boss_chest_key(7, "boss:7") and ProgressRun.is_boss_chest_key(7, "hunter:7")
		and ProgressRun.is_boss_chest_key(7, "timed_finale:7"), "the three boss chest key forms are accepted")
	check(not ProgressRun.is_boss_chest_key(7, "boss:07") and not ProgressRun.is_boss_chest_key(7, "boss:7x")
		and not ProgressRun.is_boss_chest_key(0, "boss:0") and not ProgressRun.is_boss_chest_key(7, "encounter:cistern_trial_cleared"),
		"padded, suffixed, zero and foreign keys are refused")
	# Tainted runs own nothing.
	var tainted := _pure_run(false)
	tainted.record_kill(&"walker", 60)
	tainted.record_kill(&"dune_abomination", 61)
	tainted.record_scheduled_boss(61, true)
	check(not tainted.begin_coin_roll(60) and not tainted.has_boss_coin_entitlement(61) and not tainted.claims_open(),
		"a tainted run never rolls, owes or claims")
	# Ended runs: no window -> nothing; with the window -> Coin claims only.
	var ended := _pure_run()
	ended.record_kill(&"walker", 70)
	ended.begin_coin_roll(70)
	var ended_drop := ended.issue_coin_drop(70)
	ended.finish({"victory": false})
	var late := ended.claim_coin_drop(ended_drop)
	check(not ended.claims_open() and not bool(late.ok) and StringName(late.reason) == &"closed"
		and ended.coin_drop_value(ended_drop) == 20, "a finished run WITHOUT a window refuses before consuming")
	var secured := _pure_run()
	secured.record_kill(&"walker", 80)
	secured.begin_coin_roll(80)
	var walk_drop := secured.issue_coin_drop(80)
	secured.record_kill(&"dune_abomination", 81)
	secured.record_scheduled_boss(81, true)
	check(secured.finish({"victory": true}, true) and secured.has_reward_window() and secured.claims_open(),
		"the secured finale's result opens the reward window")
	check(not secured.record_kill(&"walker", 82) and not secured.record_milestone(&"cistern_trial_cleared")
		and not secured.record_qualified_seconds(999) and not secured.begin_coin_roll(80),
		"the window reopens no kill, milestone, time or roll")
	check(not bool(secured.claim_trial_reward(&"cistern_trial", "encounter:cistern_trial_cleared").ok),
		"nor the Cistern trial claim")
	check(bool(secured.claim_coin_drop(walk_drop).ok) and bool(secured.claim_boss_coins(81, "timed_finale:81").ok),
		"a collected Coin and the finale chest are claimable during the reward walk")
	check(secured.close_reward_window() and not secured.close_reward_window() and not secured.claims_open()
		and not secured.has_reward_window(), "closing is once and final")
	check(not secured.finish({"victory": true}, true) and not secured.claims_open(), "a finished run can never reopen its window")
	var restarted := _pure_run()
	restarted.finish({"victory": true}, true)
	check(not restarted.abandon() and not restarted.has_reward_window(), "Restart / Title (abandon) closes an open window")
	var tainted_end := _pure_run(false)
	check(not tainted_end.finish({"victory": true}, true) and not tainted_end.has_reward_window(),
		"a tainted finale never opens a window")
	# A refusing service: consumed once, never paid twice.
	var refusing := _pure_run()
	refusing.record_kill(&"walker", 90)
	refusing.begin_coin_roll(90)
	var refused_drop := refusing.issue_coin_drop(90)
	refuse_coin_claims = true
	var no := refusing.claim_coin_drop(refused_drop)
	refuse_coin_claims = false
	check(not bool(no.ok) and StringName(no.reason) == &"refused" and refusing.coin_claims_refused == 1,
		"a refused claim pays nothing")
	check(not bool(refusing.claim_coin_drop(refused_drop).ok) and refusing.coin_drop_value(refused_drop) == 0,
		"its entitlement was consumed before the service ran (no retry, no double)")
	var bounded := _pure_run()
	var issued := 0
	for token in range(1, ProgressRun.MAX_COIN_DROPS + 3):
		bounded.record_kill(&"walker", token)
		bounded.begin_coin_roll(token)
		if bounded.issue_coin_drop(token) > 0:
			issued += 1
	check(issued == ProgressRun.MAX_COIN_DROPS and bounded.outstanding_coin_drops() == ProgressRun.MAX_COIN_DROPS,
		"outstanding pickup entitlements are bounded (%d)" % ProgressRun.MAX_COIN_DROPS)
	var snapshot: Dictionary = secured.snapshot()
	check(snapshot.has("coin_rolls") and snapshot.has("reward_window") and not bool(snapshot.reward_window),
		"the run snapshot exposes the Coin diagnostics")


# ---------------------------------------------------------------- service --

func _lease(store: ProfileStore) -> void:
	gp.end_debug_lease()
	gp.begin_debug_lease({"store": store})


func _coins() -> int:
	return int(gp.get_wallet_view(GUN).coins)


func _drop(run: ProgressRun, token: int) -> int:
	run.record_kill(&"walker", token, true)
	run.begin_coin_roll(token)
	return run.issue_coin_drop(token)


func _test_service() -> void:
	var store := MemoryProfileStore.new(local)
	_lease(store)
	var run: ProgressRun = gp.begin_run({"character_id": GUN, "mode": &"endless", "eligible": true})
	for token in range(1, 4):
		run.record_kill(&"walker", token, true)
	check(_coins() == 0 and int(gp.get_profile().economy.units(GUN)) == 36, "three kills: 36 units, no automatic Coin")
	var drop := _drop(run, 10)
	await frames(3)
	var writes_before: int = store.writes
	var claim := run.claim_coin_drop(drop)
	check(bool(claim.ok) and int(claim.coins) == 20 and _coins() == 20, "a verified pickup credits exactly 20")
	var receipt: Dictionary = gp.get_run_economy(run)
	check(int(receipt.coins) == 20 and int(receipt.pickup_coins) == 20 and int(receipt.boss_coins) == 0,
		"the run receipt names the pickup share")
	check(store.writes == writes_before and bool(gp.dirty), "a pickup is accepted-pending-save (no immediate write)")
	await create_timer(2.5, true, false, true).timeout
	check(store.writes > writes_before and not bool(gp.dirty), "the runtime checkpoint cadence saves it (no per-pickup write)")
	# Forged payloads and foreign / stale runs.
	var paid_before: int = gp.coin_claims_paid
	check(not bool(gp._on_run_fact(run, ProgressRun.KIND_COIN_CLAIM, {"claim": 77, "coins": 1000000, "source": &"boss_chest"}))
		and _coins() == 20, "a forged claim payload (made-up serial and amount) pays nothing")
	var foreign := ProgressRun.new(999, {"character_id": GUN, "mode": &"endless", "eligible": true},
		Callable(gp, "_on_run_fact"))
	var foreign_drop := _drop(foreign, 20)
	check(not bool(foreign.claim_coin_drop(foreign_drop).ok) and _coins() == 20, "a run the service never started pays nothing")
	var stale_drop := _drop(run, 21)
	var newer: ProgressRun = gp.begin_run({"character_id": GUN, "mode": &"endless", "eligible": true})
	check(not bool(run.claim_coin_drop(stale_drop).ok) and _coins() == 20, "a replaced (abandoned) run pays nothing")
	check(int(gp.coin_claims_paid) == paid_before, "no refused claim was counted as paid")
	# The boss chest: verified once, saved at once.
	newer.record_kill(&"dune_abomination", 30, false)
	newer.record_scheduled_boss(30, true)
	await frames(3)
	writes_before = store.writes
	check(bool(newer.claim_boss_coins(30, "boss:30").ok) and _coins() == 120, "the boss chest credits exactly 100")
	await frames(3)
	check(store.writes > writes_before, "a boss chest claim is saved like the trial claim (batched, same frame)")
	check(int(gp.get_wallet_view(GUN).points) == 2, "the boss still pays its unchanged +2 points")
	# SECURED reward window through the real service.
	var drop_walk := _drop(newer, 31)
	newer.record_kill(&"dune_abomination", 32, false)
	newer.record_scheduled_boss(32, true)
	var results_before: int = gp.results_committed
	check(newer.finish({"victory": true, "survival_requirement_met": true}, true) and int(gp.results_committed) == results_before + 1,
		"the secured result is committed once, at once (not delayed)")
	check(bool(gp.has_reward_window(newer)) and gp.get_active_run() == null, "the window is open while no run is active")
	check(bool(newer.claim_coin_drop(drop_walk).ok) and bool(newer.claim_boss_coins(32, "timed_finale:32").ok) and _coins() == 240,
		"reward-walk Coins (a pickup and the finale chest) are credited after the result")
	var walk_receipt: Dictionary = gp.get_run_economy(newer)
	check(int(walk_receipt.coins) == 220 and int(walk_receipt.pickup_coins) == 20 and int(walk_receipt.boss_coins) == 200,
		"the receipt the result screen reads includes the reward walk")
	check(not newer.record_kill(&"walker", 33, true) and int(gp.results_committed) == results_before + 1,
		"no kill or second result is reopened by the window")
	var late_drop := newer.issue_coin_drop(31)
	newer.close_reward_window()
	check(late_drop == 0 and not bool(gp.has_reward_window(newer)), "RESULT closes the window (no issue after the result)")
	check(not bool(gp._on_run_fact(newer, ProgressRun.KIND_COIN_CLAIM, {"claim": 1})) and _coins() == 240,
		"a closed window refuses even a direct claim fact")
	# begin_run and lease boundaries close an open window.
	var walk: ProgressRun = gp.begin_run({"character_id": GUN, "mode": &"survival", "eligible": true})
	var walk_drop := _drop(walk, 40)
	walk.finish({"victory": true}, true)
	var next_run: ProgressRun = gp.begin_run({"character_id": GUN, "mode": &"endless", "eligible": true})
	check(not walk.has_reward_window() and not bool(walk.claim_coin_drop(walk_drop).ok) and _coins() == 240,
		"a newer run closes the old window; its late claim pays nothing")
	next_run.abandon()
	var leased: ProgressRun = gp.begin_run({"character_id": GUN, "mode": &"survival", "eligible": true})
	var leased_drop := _drop(leased, 41)
	leased.finish({"victory": true}, true)
	gp.begin_debug_lease()
	check(not leased.has_reward_window() and not bool(leased.claim_coin_drop(leased_drop).ok),
		"a lease boundary closes the window before the swap")
	gp.end_debug_lease()
	check(_coins() == 240, "nothing leaked across the lease boundary")
	var plain: ProgressRun = gp.begin_run({"character_id": GUN, "mode": &"endless", "eligible": true})
	var plain_drop := _drop(plain, 42)
	plain.finish({"victory": false})
	check(not bool(plain.claim_coin_drop(plain_drop).ok) and not bool(gp.has_reward_window(plain)),
		"an ordinary result keeps NO window (late callbacks pay nothing)")
	# Tainted runs.
	var tainted: ProgressRun = gp.begin_run({"character_id": GUN, "eligible": false, "taint_reason": "debug_fixture"})
	tainted.record_kill(&"walker", 50, true)
	check(not tainted.begin_coin_roll(50) and _coins() == 240, "a tainted run never rolls or pays")
	tainted.abandon()
	# The wallet ceiling: refused whole, entitlement consumed, no double later.
	var ceiling: ProgressRun = gp.begin_run({"character_id": GUN, "mode": &"endless", "eligible": true})
	var ceiling_drop := _drop(ceiling, 60)
	var economy: Economy = gp.get_profile().economy
	var saved_coins := economy.coins
	var saved_earned := economy.coins_earned
	economy.coins = Economy.MAX_VALUE - 10
	economy.coins_earned = Economy.MAX_VALUE
	var refused_before: int = gp.coin_claims_refused
	check(not bool(ceiling.claim_coin_drop(ceiling_drop).ok) and economy.coins == Economy.MAX_VALUE - 10
		and int(gp.coin_claims_refused) == refused_before + 1, "a wallet at its ceiling refuses the claim unchanged")
	economy.coins = saved_coins
	economy.coins_earned = saved_earned
	check(not bool(ceiling.claim_coin_drop(ceiling_drop).ok) and _coins() == 240,
		"the refused entitlement is gone: freeing the wallet never pays it twice")
	ceiling.abandon()
	# The Cistern chest stays its own claim (100 Coins + 2 points), never also a Coin claim.
	var cistern: ProgressRun = gp.begin_run({"character_id": GUN, "mode": &"endless", "eligible": true})
	cistern.record_milestone(&"cistern_trial_cleared")
	var points_before: int = gp.get_wallet_view(GUN).points
	var trial := cistern.claim_trial_reward(&"cistern_trial", "encounter:cistern_trial_cleared")
	check(bool(trial.ok) and int(trial.coins) == 100 and int(trial.points) == 2 and _coins() == 340
		and int(gp.get_wallet_view(GUN).points) == points_before + 2, "the Cistern chest pays exactly 100 Coins + 2 points")
	check(not bool(cistern.claim_boss_coins(0, "encounter:cistern_trial_cleared").ok) and _coins() == 340
		and int(gp.get_run_economy(cistern).boss_coins) == 0 and int(gp.get_run_economy(cistern).trial_coins) == 100,
		"the Cistern chest identity can never also claim boss Coins")
	cistern.abandon()
	# Save failure: accepted in memory, retried, never doubled.
	var faulty := FaultyStore.new(local)
	_lease(faulty)
	var failing: ProgressRun = gp.begin_run({"character_id": GUN, "mode": &"endless", "eligible": true})
	failing.record_kill(&"dune_abomination", 70, false)
	failing.record_scheduled_boss(70, true)
	await frames(3)
	faulty.fail_writes = true
	check(bool(failing.claim_boss_coins(70, "boss:70").ok) and _coins() == 100, "the claim is accepted in memory")
	await frames(3)
	check(int(gp.state) == 2 and bool(gp.dirty), "the failed write leaves SAVE_FAILED and the change dirty (retry later)")
	faulty.fail_writes = false
	check(bool(gp.flush_now()) and not bool(gp.dirty), "the retry writes it")
	failing.abandon()
	await frames(2)
	_lease(faulty)
	check(_coins() == 100, "reloading the same store shows 100 Coins exactly once (no double credit)")
	# Read-only (future schema): credited in memory, never written.
	var future_store := MemoryProfileStore.new(local)
	var future_data: Dictionary = JSON.parse_string(ProfileCodec.encode(ProfileData.create(local)))
	future_data.schema_version = ProfileCodec.SCHEMA_VERSION + 1
	future_store.files[future_store.path_of(ProfileStore.Copy.PRIMARY)] = JSON.stringify(future_data, "\t", true) + "\n"
	_lease(future_store)
	check(bool(gp.is_read_only()), "a future-schema profile is read-only")
	var guarded: ProgressRun = gp.begin_run({"character_id": GUN, "mode": &"endless", "eligible": true})
	var guarded_drop := _drop(guarded, 80)
	check(bool(guarded.claim_coin_drop(guarded_drop).ok) and _coins() == 20, "a read-only profile keeps the claim in memory")
	guarded.abandon()
	await create_timer(2.5, true, false, true).timeout
	check(future_store.writes == 0, "a read-only profile is never written")
	_lease(MemoryProfileStore.new(local))


# ------------------------------------------------------------------ chest --

func _test_chest() -> void:
	var model := RewardChestModel.new()
	var origin := Vector3(1.0, 0.0, 1.0)
	var only := model.reserve("timed_finale:500", &"timed_finale", HOME, origin, {"cures": 0, "boss_coins": 500})
	check(only > 0 and model.coin_claims_of(only).size() == 1 and int(model.reward_of(only).cures) == 0,
		"a Coins-only finale chest is a valid reservation (no Cure was earned)")
	check(model.reserve("boss:501", &"scheduled_boss", HOME, origin, {"cures": 0, "levels": 0}) == 0,
		"a chest without any benefit is still refused")
	check(model.reserve("boss:502", &"scheduled_boss", HOME, origin, {"cures": 1, "boss_coins": "502"}) == 0
		and model.reserve("boss:503", &"scheduled_boss", HOME, origin, {"cures": 1, "boss_coins": -503}) == 0
		and model.reserve("boss:504", &"scheduled_boss", HOME, origin, {"cures": 1, "boss_coins": 5.04}) == 0,
		"a string, negative or float boss_coins value refuses the reservation")
	var zero := model.reserve("boss:505", &"scheduled_boss", HOME, origin, {"cures": 1, "boss_coins": 0})
	check(zero > 0 and model.coin_claims_of(zero).is_empty(), "0 means no boss Coins owed")
	var with := model.reserve("boss:506", &"scheduled_boss", HOME, origin,
		{"cures": 1, "levels": 1, "level_source": RunState.CHOICE_SOURCE_BOSS_CHEST, "boss_coins": 506})
	var claims: Array = model.coin_claims_of(with)
	check(with > 0 and claims.size() == 1 and int((claims[0] as Dictionary).token) == 506
		and String((claims[0] as Dictionary).key) == "boss:506", "the claim keeps the boss token AND the reservation key")
	check(int(model.reward_of(with).levels) == 1 and int(model.reward_of(with).cures) == 1,
		"existing chest contents are unchanged by the claim")
	check(model.reserve("boss:506", &"scheduled_boss", HOME, origin, {"cures": 1, "boss_coins": 506}) == 0,
		"a repeated key is refused (no second boss bonus)")
	# Merges at the per-area bound keep every claim identity.
	var full := RewardChestModel.new()
	for index in range(RewardChestModel.MAX_LIVE_PER_AREA):
		full.reserve("filler:%d" % index, &"test", HOME, origin, {"levels": 1})
	var merged := full.reserve("boss:600", &"scheduled_boss", HOME, origin, {"cures": 1, "boss_coins": 600})
	var merged_again := full.reserve("hunter:601", &"hunter_boss", HOME, origin, {"levels": 1, "boss_coins": 601})
	var owed: Array = full.coin_claims_of(merged)
	check(merged > 0 and merged == merged_again and owed.size() == 2 and full.live_count(HOME) == RewardChestModel.MAX_LIVE_PER_AREA,
		"two boss rewards merged into one chest keep BOTH claims (bounded chest count)")
	check(String((owed[0] as Dictionary).key) == "boss:600" and String((owed[1] as Dictionary).key) == "hunter:601"
		and int((owed[1] as Dictionary).token) == 601, "each original key and token survives the merge exactly")
	# Payout: handed out ONCE, before any effect, by the first opening.
	full.mark_placed(merged, origin)
	var payout: Dictionary = full.begin_open(merged)
	check((payout.get("coin_claims", []) as Array).size() == 2 and full.coin_claims_of(merged).is_empty()
		and int(full.coin_claims_paid) == 2, "the first payout hands out every claim and removes them in the same step")
	var second: Dictionary = full.begin_open(merged)
	check(second.is_empty() or (second.get("coin_claims", []) as Array).is_empty(), "a later payout never hands them out again")
	model.mark_placed(only, origin)
	var coin_payout: Dictionary = model.begin_open(only)
	check((coin_payout.get("coin_claims", []) as Array).size() == 1 and not bool(coin_payout.get("remaining", true))
		and int(model.get_record(only).state) == RewardChestModel.State.OPENED,
		"a Coins-only chest is fully paid (OPENED) by its one payout")
	check(model.begin_open(only).is_empty(), "an opened chest pays nothing again")
	var snap: Dictionary = full.snapshot()
	check(int(snap.coin_claims_paid) == 2 and (snap.records as Array).size() > 0
		and (snap.records[0] as Dictionary).has("coin_claims"), "the chest snapshot exposes the claims")
	check(RewardChestModel.is_benefitless({"cures": 0, "levels": 0}) and not RewardChestModel.is_benefitless({"cures": 1})
		and not RewardChestModel.is_benefitless({"levels": "0"}), "benefitless means well-formed zero levels and Cures")
