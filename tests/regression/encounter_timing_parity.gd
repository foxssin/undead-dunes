extends SceneTree

# ---------------------------------------------------------------------------
# Encounter timing parity: the Caravan appearance, regular oasis
# opportunities and Quicksand (Cistern portal) discovery run on the shared
# EncounterTimingPolicy / EncounterTimer, and the default-shaped (Insight)
# timer is unchanged. Every parity section drives the PRODUCTION model and a
# verbatim copy of the pre-migration arithmetic (the Legacy* inner classes
# below) with the SAME calls, frame by frame, over fixed seeds and frame
# patterns (60 Hz, jitter, zero / NaN deltas, multi-second hitches, skipped
# frames, area and presence changes, declined placements, debug forcing),
# and requires bit-identical results: events, clocks, counters, chances and
# RNG stream states. Fully deterministic (fixed seeds only).
#
#   policy     shipped values of the three derived policies; default-shaped
#              policies (factories, Insight rules) report no shape options;
#              shape sanitizing (CALLER horizon, tolerance, fallbacks)
#   insight    a default-shaped EncounterTimer.tick() equals the historical
#              tick (returns, status, failures, rolls, RNG state, snapshot
#              dictionary incl. its exact key set) on the shipped Insight
#              policies and edge policies
#   hooks      adopt_rng (no reseed, refused after start), force_accept,
#              decline, rearm, tick_clock on a non-finite clock, max-step
#              credit, threshold tolerance, shaped snapshot round trip
#   oasis      OasisModel vs the historical model (eligible time, carried
#              check interval, 0.25 s credit cap, chance growth and cap,
#              one draw per roll, decline re-roll, lifetime, cooldown)
#   quicksand  AreaTravelModel vs the historical discovery (home-area clock,
#              Cistern time never counts, missed-roll odds and cap, no
#              guarantee, one draw per roll, decline without re-roll,
#              forcing, placement, retirement, disabled travel)
#   caravan    the appearance timer vs "clock >= appear_at" (no tolerance,
#              area eligibility, blockers, placement retries, one
#              consumption, no random draw)
#   wiring     a REAL arena: the production owners hold the timers, adopt
#              their shipped streams, publish consistent mirrors through
#              real frames, the caravan's appear_at contract re-arms and a
#              real reveal consumes once; pause never ticks
#
# Run (from the project root, after a fresh import so the new UID sidecar is
# registered):
#   <godot_console.exe> --headless --path . --audio-driver Dummy \
#       --script res://tests/regression/encounter_timing_parity.gd
# Prints "ENCOUNTER TIMING PARITY checks=N failures=M sections=7/7"; exits 1
# on any failure or an incomplete section.
# ---------------------------------------------------------------------------

const ARENA_SCENE := "res://scenes/run/arena.tscn"
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const OASIS_RULES := "res://data/run/standard_oasis_rules.tres"
const QUICKSAND_RULES := "res://data/run/standard_quicksand_rules.tres"
const CARAVAN_DEFINITION := "res://data/encounters/forgotten_shelter.tres"
const INSIGHT_RULES := "res://data/insight/insight_quest_rules.tres"
# The caravan node script is loaded at RUNTIME only (never named as a class,
# never preloaded): it uses the GameAudio autoload, which a headless --script
# run registers only after this SceneTree script has been compiled.
const IDENTITY_ENCOUNTER_SCRIPT := "res://scripts/challenges/identity_encounter.gd"
const REAL_PROFILE := "user://profiles/local/profile.json"
const SECTIONS: Array[String] = ["policy", "insight", "hooks", "oasis", "quicksand", "caravan", "wiring"]
const FLOW_PAUSED := 1

var checks := 0
var failures := 0
var completed: Array[String] = []
var gi: Node
var gl: Node
var ga: Node
var gp: Node
var session: Node
var _identity_encounter_script: GDScript = null


func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		print("FAIL: ", label)


func done(section: String) -> void:
	completed.append(section)


func frames(count: int = 3) -> void:
	for index in range(count):
		await process_frame


func _identity_encounter() -> GDScript:
	# Runtime load (after initialization, so the autoloads are registered).
	if _identity_encounter_script == null:
		_identity_encounter_script = load(IDENTITY_ENCOUNTER_SCRIPT) as GDScript
	return _identity_encounter_script


func _appearance_policy(seconds: float) -> EncounterTimingPolicy:
	# IdentityEncounter.appearance_policy(seconds), called dynamically on the
	# runtime-loaded script; null when the script or the function is missing.
	var source: GDScript = _identity_encounter()
	if source == null:
		return null
	var result: Variant = source.call(&"appearance_policy", seconds)
	if not (result is EncounterTimingPolicy):
		return null
	var policy: EncounterTimingPolicy = result as EncounterTimingPolicy
	return policy


func _initialize() -> void:
	run.call_deferred()


func run() -> void:
	_test_policy()
	_test_insight()
	_test_hooks()
	_test_oasis()
	_test_quicksand()
	_test_caravan()
	await _test_wiring()
	var all_done := completed.size() == SECTIONS.size()
	for section in SECTIONS:
		all_done = all_done and completed.has(section)
	check(all_done, "every section completed: %s" % [completed])
	print("ENCOUNTER TIMING PARITY checks=", checks, " failures=", failures, " sections=", completed.size(), "/",
		SECTIONS.size())
	quit(1 if failures > 0 or not all_done else 0)


# ------------------------------------------------------------ frame patterns --

func _delta(pattern: RandomNumberGenerator, kind: int) -> float:
	# kind 0: steady 60 Hz; kind 1: hostile mix (jitter, 30 Hz, zero, NaN,
	# multi-second hitches); kind 2: coarse 0.1-0.6 s steps.
	if kind == 0:
		return 1.0 / 60.0
	var roll := pattern.randf()
	if kind == 2:
		return pattern.randf_range(0.1, 0.6)
	if roll < 0.01:
		return 0.0
	if roll < 0.015:
		return NAN
	if roll < 0.03:
		return pattern.randf_range(0.3, 2.5)
	if roll < 0.3:
		return 1.0 / 30.0
	return pattern.randf_range(0.004, 0.05)


static func _usable(delta: float) -> bool:
	return is_finite(delta) and delta > 0.0


# ----------------------------------------------------------------- policy --

func _test_policy() -> void:
	var oasis_rules := (load(OASIS_RULES) as OasisRules).sanitized()
	var oasis := OasisModel.timing_policy(oasis_rules)
	check(oasis.kind == EncounterTimingPolicy.Kind.ODDS and oasis.clock == EncounterTimingPolicy.Clock.CALLER
		and oasis.cadence == EncounterTimingPolicy.Cadence.CARRIED_INTERVAL
		and oasis.chance_growth == EncounterTimingPolicy.ChanceGrowth.PER_ELIGIBLE_SECOND,
		"oasis: eligible-time odds on the run clock with a carried check interval")
	check(oasis.earliest_seconds == 60.0 and oasis.roll_interval_seconds == 10.0 and oasis.base_chance == 0.0
		and oasis.chance_per_eligible_second == 0.0012 and oasis.max_chance == 0.5,
		"oasis: shipped 60 s first check, 10 s interval, 0 + 0.12 %/s, cap 50 %")
	check(oasis.max_step_seconds == OasisModel.MAX_STEP and oasis.max_step_seconds == 0.25 and oasis.draw_every_roll
		and oasis.threshold_tolerance == 0.0 and oasis.guarantee_seconds == -1.0,
		"oasis: 0.25 s credit cap, one draw per roll, exact thresholds, no guarantee")
	var sand_rules := (load(QUICKSAND_RULES) as QuicksandRules).sanitized()
	var sand := AreaTravelModel.discovery_policy(sand_rules)
	check(sand.kind == EncounterTimingPolicy.Kind.ODDS and sand.clock == EncounterTimingPolicy.Clock.CALLER
		and sand.cadence == EncounterTimingPolicy.Cadence.NEXT_ROLL_AT
		and sand.chance_growth == EncounterTimingPolicy.ChanceGrowth.PER_FAILURE,
		"quicksand: missed-roll odds on the home-area clock, absolute next roll")
	check(sand.earliest_seconds == 90.0 and sand.roll_interval_seconds == 30.0 and sand.base_chance == 0.1
		and sand.chance_step == 0.05 and sand.max_chance == 0.4 and sand.guarantee_seconds == -1.0,
		"quicksand: shipped 90 s, every 30 s, 10 % +5 points, cap 40 %, never guaranteed")
	check(sand.draw_every_roll and sand.threshold_tolerance == AreaTravelModel.DISCOVERY_TOLERANCE
		and sand.threshold_tolerance == 0.000001, "quicksand: one draw per roll, the shipped 1e-6 tolerance")
	var caravan_rules := (load(CARAVAN_DEFINITION) as IdentityEncounterDefinition).sanitized()
	check(caravan_rules.appear_chance == 0.45 and caravan_rules.appear_min_seconds == 70.0
		and caravan_rules.appear_max_seconds == 200.0, "caravan: shipped 45 % existence, 70-200 s window")
	var due: EncounterTimingPolicy = _appearance_policy(137.25)
	check(_identity_encounter() != null and due != null,
		"caravan: the IdentityEncounter script loads at runtime and returns an appearance policy")
	check(due != null and due.kind == EncounterTimingPolicy.Kind.DUE_TIME and due.clock == EncounterTimingPolicy.Clock.CALLER
		and due.earliest_seconds == 137.25 and due.threshold_tolerance == 0.0 and not due.draw_every_roll,
		"caravan: deterministic, on the run clock, exact threshold, no draw")
	# Default shapes: nothing changes for existing resources and factories.
	check(not EncounterTimingPolicy.new().sanitized().uses_shape_options()
		and not EncounterTimingPolicy.due_time(45.0).uses_shape_options()
		and not EncounterTimingPolicy.odds(120.0, 30.0, 0.3, 0.15, 240.0).uses_shape_options(),
		"default policies and factories use no shape option")
	var insight := load(INSIGHT_RULES) as InsightQuestRules
	var shaped := 0
	if insight != null:
		var clean := insight.sanitized()
		for station: StringName in [&"trace_1", &"memory_cache", &"echo_shrine", &"thirsting_saint"]:
			if clean.timing_for(station).uses_shape_options():
				shaped += 1
	check(insight != null and shaped == 0, "the shipped Insight policies use no shape option")
	check(oasis.uses_shape_options() and sand.uses_shape_options() and due != null and due.uses_shape_options(),
		"the three migrated policies are shaped")
	# Shape sanitizing.
	var far := EncounterTimingPolicy.new()
	far.earliest_seconds = 50000.0
	check(far.sanitized().earliest_seconds == EncounterTimingPolicy.MAX_SECONDS,
		"a TIMER clock keeps the historical 7200 s horizon")
	far.clock = EncounterTimingPolicy.Clock.CALLER
	check(far.sanitized().earliest_seconds == 50000.0, "a CALLER clock reaches its owner's 100000 s bound")
	far.earliest_seconds = 1.0e9
	check(far.sanitized().earliest_seconds == EncounterTimingPolicy.MAX_CLOCK_SECONDS, "and is clamped there")
	var odd := EncounterTimingPolicy.new()
	odd.set("cadence", 7)
	odd.set("chance_growth", 9)
	odd.set("clock", 5)
	odd.threshold_tolerance = NAN
	odd.max_step_seconds = -3.0
	odd.chance_per_eligible_second = INF
	var clean_odd := odd.sanitized()
	check(clean_odd.cadence == EncounterTimingPolicy.Cadence.ROLL_WAIT
		and clean_odd.chance_growth == EncounterTimingPolicy.ChanceGrowth.PER_FAILURE
		and clean_odd.clock == EncounterTimingPolicy.Clock.TIMER
		and clean_odd.threshold_tolerance == EncounterTimingPolicy.DEFAULT_TOLERANCE
		and clean_odd.max_step_seconds == 0.0 and clean_odd.chance_per_eligible_second == 0.0,
		"malformed shape values fall back to the default shape")
	var grow := EncounterTimingPolicy.new()
	grow.kind = EncounterTimingPolicy.Kind.ODDS
	grow.chance_growth = EncounterTimingPolicy.ChanceGrowth.PER_ELIGIBLE_SECOND
	grow.base_chance = 0.0
	grow.chance_per_eligible_second = 0.0012
	grow.max_chance = 0.5
	grow.chance_step = 0.9
	var g := grow.sanitized()
	check(g.chance_for(50, 100.0) == clampf(0.0 + 0.0012 * 100.0, 0.0, 0.5) and g.chance_for(0, 10000.0) == 0.5,
		"PER_ELIGIBLE_SECOND ignores failures and caps at max_chance")
	done("policy")


# ---------------------------------------------------------------- insight --

class LegacyInsightTimer:
	# The default-shaped EncounterTimer before the shape options (verbatim).
	extends RefCounted
	const EPSILON := 0.0001
	var policy: EncounterTimingPolicy
	var _elapsed := 0.0
	var _roll_wait := 0.0
	var _failures := 0
	var _status := 0
	var _seed := 0
	var _rng := RandomNumberGenerator.new()
	var _started := false
	var rolls := 0
	var guaranteed := false
	var blocked_ticks := 0

	func _init(source: EncounterTimingPolicy, seed_value: int) -> void:
		policy = source.sanitized()
		_seed = seed_value
		_rng.seed = seed_value

	func tick(delta: float, eligible: bool, blocked: bool) -> bool:
		if _status != 0:
			return false
		var step := delta if is_finite(delta) and delta > 0.0 else 0.0
		_started = true
		_elapsed = minf(_elapsed + step, EncounterTimingPolicy.MAX_SECONDS * 4.0)
		if blocked:
			blocked_ticks += 1
			return false
		if not eligible or _elapsed + EPSILON < policy.earliest_seconds:
			return false
		if policy.is_deterministic():
			_status = 1
			return true
		if policy.has_guarantee() and _elapsed + EPSILON >= policy.guarantee_seconds:
			guaranteed = true
			_status = 1
			return true
		_roll_wait -= step
		if _roll_wait > EPSILON:
			return false
		rolls += 1
		var chance := policy.chance_after(_failures)
		if chance >= 1.0 or (chance > 0.0 and _rng.randf() < chance):
			_status = 1
			return true
		_failures += 1
		_roll_wait = policy.roll_interval_seconds
		return false

	func to_snapshot() -> Dictionary:
		return {"version": 1, "elapsed": _elapsed, "roll_wait": _roll_wait, "failures": _failures,
			"status": _status, "seed": _seed, "rng_state": _rng.state, "rolls": rolls, "guaranteed": guaranteed,
			"started": _started}


func _test_insight() -> void:
	var policies: Array[EncounterTimingPolicy] = [
		EncounterTimingPolicy.odds(120.0, 30.0, 0.30, 0.15, 240.0),
		EncounterTimingPolicy.due_time(45.0),
		EncounterTimingPolicy.odds(10.0, 5.0, 0.05, 0.02, -1.0, 0.2),
		EncounterTimingPolicy.odds(5.0, 3.0, 0.0, 0.0),
		EncounterTimingPolicy.odds(5.0, 3.0, 1.0, 0.0),
	]
	var runs := 0
	var mismatches := 0
	var first := ""
	for policy_index in range(policies.size()):
		for seed_value in range(1, 16):
			for kind in range(3):
				var pattern := RandomNumberGenerator.new()
				pattern.seed = 9000 + seed_value * 31 + kind * 7 + policy_index * 1009
				var real := EncounterTimer.new(policies[policy_index], seed_value * 17)
				var old := LegacyInsightTimer.new(policies[policy_index], seed_value * 17)
				var problem := ""
				for frame in range(4000):
					var delta := _delta(pattern, kind)
					var eligible := pattern.randf() > 0.15
					var blocked := pattern.randf() < 0.05
					var a := real.tick(delta, eligible, blocked)
					var b := old.tick(delta, eligible, blocked)
					if a != b or real.status() != old._status or real.failures() != old._failures \
							or real.rolls != old.rolls or real.rng_state() != old._rng.state \
							or real.elapsed() != old._elapsed or real.guaranteed != old.guaranteed \
							or real.blocked_ticks != old.blocked_ticks or real.to_snapshot() != old.to_snapshot():
						problem = "policy %d seed %d kind %d frame %d" % [policy_index, seed_value, kind, frame]
						break
					if real.is_pending():
						real.consume()
						break
				runs += 1
				if not problem.is_empty():
					mismatches += 1
					if first.is_empty():
						first = problem
	check(mismatches == 0, "the default-shaped tick equals the historical tick in %d runs %s" % [runs, first])
	var keys := EncounterTimer.new(EncounterTimingPolicy.odds(120.0, 30.0, 0.3, 0.15, 240.0), 3).to_snapshot().keys()
	keys.sort()
	var legacy_keys := ["elapsed", "failures", "guaranteed", "rng_state", "roll_wait", "rolls", "seed", "started",
		"status", "version"]
	check(keys == legacy_keys, "a default-shaped snapshot keeps exactly the historical keys")
	var diag := EncounterTimer.new(EncounterTimingPolicy.due_time(45.0), 3).snapshot()
	check(diag.size() == legacy_keys.size() + 3 and not diag.has("last_chance") and not diag.has("eligible"),
		"default-shaped diagnostics are unchanged")
	# The shipped first-trace roll times (120/150/180/210 s) at 60 Hz.
	var cadence := EncounterTimer.new(EncounterTimingPolicy.odds(120.0, 30.0, 0.0, 0.0, -1.0), 4)
	var roll_frames := []
	var seen := 0
	for frame in range(1, 60 * 215):
		cadence.tick(1.0 / 60.0, true, false)
		if cadence.rolls != seen:
			seen = cadence.rolls
			roll_frames.append(frame)
	check(roll_frames == [7200, 9000, 10800, 12600], "rolls exactly at 120 / 150 / 180 / 210 s (%s)" % [roll_frames])
	done("insight")


# ------------------------------------------------------------------ hooks --

func _shaped_policy() -> EncounterTimingPolicy:
	var policy := EncounterTimingPolicy.new()
	policy.kind = EncounterTimingPolicy.Kind.ODDS
	policy.clock = EncounterTimingPolicy.Clock.CALLER
	policy.cadence = EncounterTimingPolicy.Cadence.CARRIED_INTERVAL
	policy.chance_growth = EncounterTimingPolicy.ChanceGrowth.PER_ELIGIBLE_SECOND
	policy.earliest_seconds = 10.0
	policy.roll_interval_seconds = 4.0
	policy.base_chance = 0.0
	policy.chance_per_eligible_second = 0.01
	policy.max_chance = 0.5
	policy.max_step_seconds = 0.25
	policy.draw_every_roll = true
	policy.threshold_tolerance = 0.0
	return policy.sanitized()


func _test_hooks() -> void:
	# adopt_rng: the owner's stream, never reseeded.
	var stream := RandomNumberGenerator.new()
	stream.seed = 991
	stream.randf()
	var state := stream.state
	var timer := EncounterTimer.new(_shaped_policy(), 5)
	check(timer.adopt_rng(stream) and stream.state == state and timer.rng_state() == state,
		"an adopted stream keeps its seed and state")
	check(timer.setup(_shaped_policy(), 12345) and stream.state == state and stream.seed == 991,
		"setup never reseeds an adopted stream")
	timer.tick_clock(1.0, 0.1, true, false)
	check(not timer.adopt_rng(RandomNumberGenerator.new()), "adoption is refused after the first tick")
	check(not timer.tick_clock(NAN, 1.0, true, false) and timer.elapsed() == 1.0 and timer.eligible_seconds() == 0.0,
		"a non-finite clock reaches nothing and credits nothing")
	check(not timer.tick_clock(9.999, 1.0, true, false) and timer.eligible_seconds() == 0.0,
		"zero tolerance: 9.999 s is before a 10 s threshold")
	timer.tick_clock(10.0, 5.0, true, false)
	check(timer.eligible_seconds() == 0.25 and timer.carried_seconds() == 0.25 and timer.elapsed() == 10.0,
		"a 5 s frame credits at most max_step_seconds; the clock itself is never capped")
	# Run until the first roll: exactly one draw from the adopted stream.
	var drawn := stream.state
	var clock_value := 10.0
	while timer.rolls == 0 and clock_value < 100.0:
		clock_value += 0.25
		timer.tick_clock(clock_value, 0.25, true, false)
	var reference := RandomNumberGenerator.new()
	reference.seed = 991
	reference.state = drawn
	reference.randf()
	check(timer.rolls == 1 and stream.state == reference.state and timer.last_chance == clampf(0.01 * 4.0, 0.0, 0.5),
		"the first roll after one carried interval draws once at 0.01 x 4 s")
	# force_accept / decline / rearm.
	var hooks := EncounterTimer.new(_shaped_policy(), 7)
	var before := hooks.rng_state()
	check(hooks.force_accept() and hooks.is_pending() and hooks.rng_state() == before and hooks.forced == 1,
		"force_accept: pending without a roll or a draw")
	check(not hooks.force_accept() and hooks.forced == 1, "force_accept only from WAITING")
	check(hooks.decline() and hooks.is_waiting() and hooks.declines == 1 and not hooks.decline(),
		"decline: back to WAITING exactly once")
	for index in range(80):
		hooks.tick_clock(10.0 + 0.25 * float(index + 1), 0.25, true, false)
	var eligible_kept := hooks.eligible_seconds()
	var carried_kept := hooks.carried_seconds()
	var failures_kept := hooks.failures()
	hooks.force_accept()
	hooks.decline()
	check(hooks.eligible_seconds() == eligible_kept and hooks.carried_seconds() == carried_kept
		and hooks.failures() == failures_kept, "decline keeps eligible time, carried time and failures")
	hooks.force_accept()
	check(hooks.consume() and not hooks.consume() and hooks.consume_refusals == 1, "one consumption per occurrence")
	var rolls_kept := hooks.rolls
	var stream_kept := hooks.rng_state()
	hooks.rearm()
	check(hooks.is_waiting() and hooks.eligible_seconds() == 0.0 and hooks.carried_seconds() == 0.0
		and hooks.failures() == 0 and hooks.rolls == rolls_kept and hooks.rng_state() == stream_kept
		and hooks.rearms == 1, "rearm: a fresh occurrence on the continuing stream")
	# The default tolerance still applies to default shapes.
	var tolerant := EncounterTimer.new(EncounterTimingPolicy.due_time(120.0), 1)
	check(tolerant.tick(119.99995, true, false), "default shapes keep the 1e-4 tolerance")
	var exact_policy: EncounterTimingPolicy = _appearance_policy(120.0)
	var exact := EncounterTimer.new(exact_policy, 1)
	check(exact_policy != null and not exact.tick_clock(119.99995, 0.1, true, false)
		and exact.tick_clock(120.0, 0.1, true, false),
		"the caravan's exact threshold: 119.99995 s is early, 120 s is due")
	# Shaped snapshots carry the shape state and continue identically.
	var original := EncounterTimer.new(_shaped_policy(), 42)
	for index in range(30):
		original.tick_clock(10.0 + 0.2 * float(index + 1), 0.2, true, false)
	var data := original.to_snapshot()
	check(data.has("eligible") and data.has("carried") and data.has("next_roll_at"), "shaped snapshots add shape state")
	var copy := EncounterTimer.new(_shaped_policy(), 1)
	check(copy.restore_snapshot(data) and copy.to_snapshot() == data, "a shaped snapshot restores exactly")
	var same := true
	for index in range(400):
		var t := 16.0 + 0.2 * float(index + 1)
		var a := original.tick_clock(t, 0.2, true, false)
		var b := copy.tick_clock(t, 0.2, true, false)
		same = same and a == b and original.to_snapshot() == copy.to_snapshot()
		if original.is_pending():
			break
	check(same, "a restored shaped timer continues identically")
	done("hooks")


# ------------------------------------------------------------------ oasis --

class LegacyOasis:
	# The pre-migration OasisModel opportunity, lifetime and cooldown logic
	# (verbatim; the channel is not part of the timing).
	extends RefCounted
	const MAX_STEP := 0.25
	var rules: OasisRules
	var rng := RandomNumberGenerator.new()
	var state := 0
	var eligible_seconds := 0.0
	var check_timer := 0.0
	var cooldown_remaining := 0.0
	var lifetime_remaining := 0.0
	var appear_pending := false
	var rolls := 0
	var roll_chances: Array[float] = []
	var expiries := 0
	var uses := 0
	var declined := 0

	func _init(source: OasisRules, seed_value: int) -> void:
		rules = source.sanitized()
		rng.seed = seed_value

	func current_chance() -> float:
		return clampf(rules.base_chance + rules.chance_per_eligible_second * eligible_seconds, 0.0, rules.max_chance)

	func advance(delta: float, elapsed: float, rolls_allowed: bool) -> StringName:
		if not is_finite(delta) or delta <= 0.0 or appear_pending:
			return OasisModel.EVENT_NONE
		if state == 0:
			if not rolls_allowed:
				return OasisModel.EVENT_NONE
			if not is_finite(elapsed) or elapsed < rules.first_check_seconds:
				return OasisModel.EVENT_NONE
			var step := minf(delta, MAX_STEP)
			eligible_seconds += step
			check_timer += step
			if check_timer < rules.check_interval_seconds:
				return OasisModel.EVENT_NONE
			check_timer = clampf(check_timer - rules.check_interval_seconds, 0.0, rules.check_interval_seconds * 0.5)
			var chance := current_chance()
			rolls += 1
			roll_chances.append(chance)
			if roll_chances.size() > 256:
				roll_chances.remove_at(0)
			if rng.randf() < chance:
				appear_pending = true
				return OasisModel.EVENT_APPEAR
		elif state == 1:
			lifetime_remaining = maxf(0.0, lifetime_remaining - delta)
			if lifetime_remaining <= 0.0:
				expiries += 1
				_enter_cooldown(rules.cooldown_after_expiry)
				return OasisModel.EVENT_EXPIRED
		else:
			cooldown_remaining = maxf(0.0, cooldown_remaining - delta)
			if cooldown_remaining <= 0.0:
				state = 0
				check_timer = 0.0
		return OasisModel.EVENT_NONE

	func appear() -> void:
		appear_pending = false
		state = 1
		lifetime_remaining = rules.lifetime_seconds
		eligible_seconds = 0.0
		check_timer = 0.0

	func decline_appear() -> void:
		appear_pending = false
		declined += 1

	func complete_used() -> void:
		if state != 1:
			return
		uses += 1
		_enter_cooldown(rules.cooldown_after_use)

	func _enter_cooldown(seconds: float) -> void:
		state = 2
		cooldown_remaining = seconds
		lifetime_remaining = 0.0
		check_timer = 0.0
		if cooldown_remaining <= 0.0:
			state = 0


func _oasis_rule_sets() -> Array[OasisRules]:
	var shipped := (load(OASIS_RULES) as OasisRules).sanitized()
	var fast := OasisRules.new()
	fast.first_check_seconds = 0.0
	fast.check_interval_seconds = 1.0
	fast.base_chance = 0.02
	fast.chance_per_eligible_second = 0.01
	fast.max_chance = 0.3
	fast.cooldown_after_use = 0.0
	fast.cooldown_after_expiry = 3.0
	fast.lifetime_seconds = 5.0
	var never := OasisRules.new()
	never.first_check_seconds = 5.0
	never.check_interval_seconds = 2.0
	never.base_chance = 0.0
	never.chance_per_eligible_second = 0.0
	never.max_chance = 0.0
	var always := OasisRules.new()
	always.first_check_seconds = 3.0
	always.check_interval_seconds = 1.5
	always.base_chance = 1.0
	always.max_chance = 1.0
	always.lifetime_seconds = 5.0
	always.cooldown_after_use = 2.0
	always.cooldown_after_expiry = 2.0
	return [shipped, fast.sanitized(), never.sanitized(), always.sanitized()]


func _oasis_differs(real: OasisModel, old: LegacyOasis) -> bool:
	return int(real.state) != old.state or real.eligible_seconds != old.eligible_seconds \
		or real.check_timer != old.check_timer or real.cooldown_remaining != old.cooldown_remaining \
		or real.lifetime_remaining != old.lifetime_remaining or real.appear_pending != old.appear_pending \
		or real.rolls != old.rolls or real.rng.state != old.rng.state or real.current_chance() != old.current_chance() \
		or real.declined != old.declined or real.uses != old.uses or real.expiries != old.expiries


func _test_oasis() -> void:
	var rule_sets := _oasis_rule_sets()
	var runs := 0
	var mismatches := 0
	var appearances := 0
	var declines := 0
	var first := ""
	for rules_index in range(rule_sets.size()):
		for seed_value in range(1, 13):
			for kind in range(3):
				var pattern := RandomNumberGenerator.new()
				pattern.seed = 4100 + seed_value * 13 + kind * 5 + rules_index * 977
				var real := OasisModel.new(rule_sets[rules_index], seed_value * 101 + 7)
				var old := LegacyOasis.new(rule_sets[rules_index], seed_value * 101 + 7)
				var clock_value := 0.0
				var present := true
				var problem := ""
				for frame in range(9000):
					var delta := _delta(pattern, kind)
					if _usable(delta):
						clock_value += delta
					if pattern.randf() < 0.004:
						present = not present
					# A frame on which the Arena returned before the field:
					# the run clock moved, the oasis was not advanced.
					if pattern.randf() < 0.02:
						continue
					var a := real.advance(delta, clock_value, present)
					var b := old.advance(delta, clock_value, present)
					if a != b:
						problem = "event %s vs %s" % [a, b]
					elif a == OasisModel.EVENT_APPEAR:
						if pattern.randf() < 0.2:
							real.decline_appear()
							old.decline_appear()
							declines += 1
						else:
							real.appear()
							old.appear()
							appearances += 1
					elif real.is_active() and pattern.randf() < 0.01:
						real.complete_used()
						old.complete_used()
					if problem.is_empty() and _oasis_differs(real, old):
						problem = "state"
					if not problem.is_empty():
						problem = "rules %d seed %d kind %d frame %d: %s" % [rules_index, seed_value, kind, frame, problem]
						break
				if problem.is_empty() and real.roll_chances != old.roll_chances:
					problem = "rules %d seed %d kind %d: roll chances" % [rules_index, seed_value, kind]
				if problem.is_empty() and real.opportunity.rng_state() != real.rng.state:
					problem = "rules %d seed %d kind %d: the timer does not draw from the model's stream" % [rules_index,
						seed_value, kind]
				runs += 1
				if not problem.is_empty():
					mismatches += 1
					if first.is_empty():
						first = problem
	check(mismatches == 0, "oasis parity in %d runs %s" % [runs, first])
	check(appearances > 50 and declines > 5, "the oasis runs exercised appearances (%d) and declines (%d)"
		% [appearances, declines])
	# The shipped first roll: one full interval after the 60 s first check.
	var shipped := OasisModel.new(rule_sets[0], 77)
	var first_roll := -1
	var t := 0.0
	for frame in range(1, 60 * 80):
		t += 1.0 / 60.0
		shipped.advance(1.0 / 60.0, t, true)
		if shipped.rolls > 0:
			first_roll = frame
			break
	# Accumulated 1/60 s frames may land one frame either side of 60 s and of
	# the 10 s interval; the chance is then within one frame's credit.
	check(first_roll >= 60 * 70 - 2 and first_roll <= 60 * 70 + 2,
		"the shipped first roll comes 10 s of eligible time after 60 s (frame %d)" % first_roll)
	check(near(shipped.roll_chances[0] if not shipped.roll_chances.is_empty() else -1.0, 0.012, 0.00003),
		"its chance is 0.12 %/s x 10 s = 1.2 %")
	# A hitch credits at most 0.25 s.
	var hitch := OasisModel.new(rule_sets[0], 78)
	hitch.advance(1.0, 61.0, true)
	check(hitch.eligible_seconds == 0.25 and hitch.check_timer == 0.25, "a 1 s hitch credits 0.25 s")
	# Cistern presence: nothing accrues, nothing rolls, nothing is drawn.
	var below := OasisModel.new(rule_sets[0], 79)
	var below_state := below.rng.state
	var c := 0.0
	for frame in range(60 * 200):
		c += 1.0 / 60.0
		below.advance(1.0 / 60.0, c, false)
	check(below.eligible_seconds == 0.0 and below.rolls == 0 and below.rng.state == below_state,
		"no oasis time, roll or draw where oases are not allowed")
	done("oasis")


static func near(a: float, b: float, epsilon: float = 0.000001) -> bool:
	return absf(a - b) <= epsilon


# -------------------------------------------------------------- quicksand --

class LegacyTravel:
	# The pre-migration AreaTravelModel discovery, forming and cooldown logic
	# (verbatim; the channel and travel are not part of the timing).
	extends RefCounted
	var rules: QuicksandRules
	var home_area := &"surface"
	var discovery_elapsed := 0.0
	var discovered := false
	var home_portal_retired := false
	var travel_enabled := true
	var discovery_attempts := 0
	var discovery_next_time := 90.0
	var discovery_rng := RandomNumberGenerator.new()
	var _discovery_won := false
	var _force_discovery := false
	var discovery_pending := false
	var portals: Dictionary = {}
	var cooldown_remaining := 0.0
	var declined_discoveries := 0

	func _init(source: QuicksandRules, seed_value: int) -> void:
		rules = source.sanitized()
		discovery_next_time = rules.first_discovery_seconds
		discovery_rng.seed = seed_value ^ 0x43A17

	func get_discovery_remaining() -> float:
		if discovered:
			return 0.0
		return maxf(0.0, discovery_next_time - discovery_elapsed)

	func get_discovery_chance() -> float:
		return minf(rules.discovery_max_chance, rules.discovery_base_chance + rules.discovery_chance_step * discovery_attempts)

	func advance(delta: float, area_id: StringName) -> StringName:
		if not is_finite(delta) or delta <= 0.0:
			return AreaTravelModel.EVENT_NONE
		cooldown_remaining = maxf(0.0, cooldown_remaining - delta)
		var event := AreaTravelModel.EVENT_NONE
		for key in portals.keys():
			var portal: Dictionary = portals[key]
			if int(portal["state"]) != AreaTravelModel.PortalState.FORMING:
				continue
			portal["forming_remaining"] = maxf(0.0, float(portal["forming_remaining"]) - delta)
			if float(portal["forming_remaining"]) <= 0.0:
				portal["state"] = AreaTravelModel.PortalState.OPEN
				event = AreaTravelModel.EVENT_PORTAL_OPEN
		if travel_enabled and not discovered and not home_portal_retired and not discovery_pending and area_id == home_area:
			discovery_elapsed += delta
			if _force_discovery:
				_discovery_won = true
				_force_discovery = false
			if not _discovery_won and discovery_elapsed + 0.000001 >= discovery_next_time:
				var chance := get_discovery_chance()
				discovery_attempts = mini(discovery_attempts + 1, 1000000)
				discovery_next_time = discovery_elapsed + rules.discovery_roll_seconds
				_discovery_won = discovery_rng.randf() < chance
			if _discovery_won:
				discovery_pending = true
				return AreaTravelModel.EVENT_DISCOVERED
		return event

	func place_portal(area_id: StringName, position_value: Vector3, target: StringName, forming: bool = true) -> bool:
		if not travel_enabled or (area_id == home_area and home_portal_retired) or portals.has(area_id) \
				or not position_value.is_finite():
			return false
		portals[area_id] = {
			"state": AreaTravelModel.PortalState.FORMING if forming else AreaTravelModel.PortalState.OPEN,
			"position": position_value,
			"forming_remaining": rules.forming_seconds if forming else 0.0,
			"target": target,
		}
		if area_id == home_area:
			discovered = true
			discovery_pending = false
		return true

	func decline_discovery() -> void:
		discovery_pending = false
		declined_discoveries += 1

	func force_discovery_due() -> void:
		if travel_enabled and not discovered and not home_portal_retired:
			_force_discovery = true

	func disable_travel() -> void:
		travel_enabled = false
		portals.clear()
		discovery_pending = false
		_discovery_won = false
		_force_discovery = false

	func retire_home_portal() -> void:
		home_portal_retired = true
		discovered = true
		discovery_pending = false
		_force_discovery = false
		portals.erase(home_area)


func _sand_rule_sets() -> Array[QuicksandRules]:
	var shipped := (load(QUICKSAND_RULES) as QuicksandRules).sanitized()
	var fast := QuicksandRules.new()
	fast.first_discovery_seconds = 2.0
	fast.discovery_roll_seconds = 1.0
	fast.discovery_base_chance = 0.03
	fast.discovery_chance_step = 0.01
	fast.discovery_max_chance = 0.12
	var never := QuicksandRules.new()
	never.first_discovery_seconds = 1.0
	never.discovery_roll_seconds = 1.0
	never.discovery_base_chance = 0.0
	never.discovery_chance_step = 0.0
	never.discovery_max_chance = 0.0
	var always := QuicksandRules.new()
	always.first_discovery_seconds = 4.0
	always.discovery_roll_seconds = 2.0
	always.discovery_base_chance = 1.0
	always.discovery_max_chance = 1.0
	return [shipped, fast.sanitized(), never.sanitized(), always.sanitized()]


func _sand_differs(real: AreaTravelModel, old: LegacyTravel) -> bool:
	var old_portal: int = AreaTravelModel.PortalState.HIDDEN
	if old.portals.has(&"surface"):
		old_portal = int((old.portals[&"surface"] as Dictionary)["state"])
	return real.discovery_elapsed != old.discovery_elapsed or real.discovery_attempts != old.discovery_attempts \
		or real.discovery_next_time != old.discovery_next_time or real.discovery_rng.state != old.discovery_rng.state \
		or real.discovery_pending != old.discovery_pending or real.discovered != old.discovered \
		or real.get_discovery_chance() != old.get_discovery_chance() \
		or real.get_discovery_remaining() != old.get_discovery_remaining() \
		or real.get_portal_state(&"surface") != old_portal \
		or real.declined_discoveries != old.declined_discoveries


func _test_quicksand() -> void:
	var rule_sets := _sand_rule_sets()
	var runs := 0
	var mismatches := 0
	var discoveries := 0
	var declines := 0
	var forced := 0
	var first := ""
	for rules_index in range(rule_sets.size()):
		for seed_value in range(1, 13):
			for kind in range(3):
				var pattern := RandomNumberGenerator.new()
				pattern.seed = 7300 + seed_value * 19 + kind * 3 + rules_index * 541
				var real := AreaTravelModel.new(rule_sets[rules_index], &"surface", seed_value * 53 + 1)
				var old := LegacyTravel.new(rule_sets[rules_index], seed_value * 53 + 1)
				var area := &"surface"
				var problem := ""
				var disabled := seed_value == 12 and kind == 2
				if disabled:
					real.disable_travel()
					old.disable_travel()
				for frame in range(9000):
					var delta := _delta(pattern, kind)
					if pattern.randf() < 0.003:
						area = &"cistern" if area == &"surface" else &"surface"
					if pattern.randf() < 0.0015:
						real.force_discovery_due()
						old.force_discovery_due()
						forced += 1
					var a := real.advance(delta, area)
					var b := old.advance(delta, area)
					if a != b:
						problem = "event %s vs %s" % [a, b]
					elif a == AreaTravelModel.EVENT_DISCOVERED:
						discoveries += 1
						if pattern.randf() < 0.35:
							real.decline_discovery()
							old.decline_discovery()
							declines += 1
						else:
							var point := Vector3(float(frame % 7), 0.0, 3.0)
							if real.place_portal(&"surface", point, &"cistern") != old.place_portal(&"surface", point,
									&"cistern"):
								problem = "placement"
					elif old.discovered and not old.home_portal_retired and pattern.randf() < 0.0005:
						real.retire_home_portal()
						old.retire_home_portal()
					if problem.is_empty() and _sand_differs(real, old):
						problem = "state"
					if not problem.is_empty():
						problem = "rules %d seed %d kind %d frame %d: %s" % [rules_index, seed_value, kind, frame, problem]
						break
				if problem.is_empty() and real.discovery_timer.rng_state() != real.discovery_rng.state:
					problem = "rules %d seed %d kind %d: the timer does not draw from discovery_rng" % [rules_index,
						seed_value, kind]
				if problem.is_empty() and disabled and (real.discovery_elapsed != 0.0 or real.discovery_attempts != 0):
					problem = "disabled travel accrued discovery time"
				runs += 1
				if not problem.is_empty():
					mismatches += 1
					if first.is_empty():
						first = problem
	check(mismatches == 0, "quicksand parity in %d runs %s" % [runs, first])
	check(discoveries > 40 and declines > 5 and forced > 5,
		"the runs exercised discoveries (%d), declined placements (%d) and forcing (%d)" % [discoveries, declines, forced])
	# The shipped schedule: rolls exactly at 90 / 120 / 150 s of surface time;
	# Cistern time never counts; never guaranteed.
	var never := AreaTravelModel.new(rule_sets[2], &"surface", 5)
	var shipped := AreaTravelModel.new(rule_sets[0], &"surface", 5)
	var times: Array[float] = []
	var surface := 0.0
	var seen := 0
	for frame in range(60 * 200):
		var where := &"cistern" if frame % 600 < 120 else &"surface"
		if where == &"surface":
			surface += 1.0 / 60.0
		shipped.advance(1.0 / 60.0, where)
		never.advance(1.0 / 60.0, where)
		if shipped.discovery_attempts != seen:
			seen = shipped.discovery_attempts
			times.append(shipped.discovery_elapsed)
		if shipped.discovery_pending:
			shipped.decline_discovery()
	check(times.size() >= 1 and near(times[0], 90.0, 0.02), "the first roll at 90 s of surface time (%s)" % [times])
	check(near(shipped.discovery_elapsed, surface, 0.0001), "only surface frames advance the discovery clock")
	var spaced := true
	for index in range(1, times.size()):
		spaced = spaced and near(times[index] - times[index - 1], 30.0, 0.02)
	check(spaced, "later rolls 30 s of surface time apart")
	check(never.discovery_attempts > 3 and not never.discovery_pending and not never.discovered,
		"failed rolls never force a portal (%d rolls)" % never.discovery_attempts)
	done("quicksand")


# ---------------------------------------------------------------- caravan --

func _test_caravan() -> void:
	var runs := 0
	var mismatches := 0
	var reveals := 0
	var problem_policy := 0
	var first := ""
	for seed_value in range(1, 41):
		for kind in range(3):
			var pattern := RandomNumberGenerator.new()
			pattern.seed = 1300 + seed_value * 23 + kind
			var clock_value := 0.0
			# Thresholds right on, just after and just before frame clocks.
			var appear := pattern.randf_range(70.0, 200.0)
			if seed_value % 3 == 0:
				appear = float(roundi(appear * 60.0)) / 60.0
			elif seed_value % 3 == 1:
				appear += 0.00001
			var appear_policy: EncounterTimingPolicy = _appearance_policy(appear)
			if appear_policy == null:
				problem_policy += 1
			var timer := EncounterTimer.new(appear_policy, 0)
			var timer_stream := timer.rng_state()
			var legacy_attempts := 0
			var legacy_revealed := false
			var attempts := 0
			var revealed := false
			var here := true
			var held := false
			var problem := ""
			for frame in range(60 * 260):
				var delta := _delta(pattern, kind)
				if pattern.randf() < 0.004:
					here = not here
				if pattern.randf() < 0.006:
					held = not held
				var placeable := pattern.randf() < 0.3
				if not _usable(delta):
					continue
				clock_value += delta
				# Historical: "elapsed >= appear_at" then the guarded reveal.
				if not legacy_revealed and clock_value >= appear and here and not held:
					legacy_attempts += 1
					legacy_revealed = placeable
				# Migrated: the timer, then the same guarded reveal.
				if not revealed:
					timer.tick_clock(clock_value, delta, here, here and held)
					if timer.is_pending() and here and not held:
						attempts += 1
						if placeable:
							revealed = true
							timer.consume()
				if attempts != legacy_attempts or revealed != legacy_revealed:
					problem = "seed %d kind %d frame %d" % [seed_value, kind, frame]
					break
				if revealed and legacy_revealed:
					break
			if problem.is_empty() and (timer.rng_state() != timer_stream or timer.rolls != 0
					or timer.is_consumed() != revealed or timer.consume_refusals != 0):
				problem = "seed %d kind %d: draw, roll or consumption" % [seed_value, kind]
			runs += 1
			if revealed:
				reveals += 1
			if not problem.is_empty():
				mismatches += 1
				if first.is_empty():
					first = problem
	check(problem_policy == 0, "caravan: every run got the runtime appearance policy (%d missing)" % problem_policy)
	check(mismatches == 0, "caravan appearance parity in %d runs %s" % [runs, first])
	check(reveals > 60, "the runs exercised reveals (%d)" % reveals)
	done("caravan")


# ----------------------------------------------------------------- wiring --

func _real_profile_stamp() -> String:
	if not FileAccess.file_exists(REAL_PROFILE):
		return "missing"
	return "present:%d" % FileAccess.get_modified_time(REAL_PROFILE)


func _new_arena(area_seed: int) -> Node:
	paused = false
	session.selected_character = 0
	session.selected_mode = 0
	var arena: Node = (load(ARENA_SCENE) as PackedScene).instantiate()
	arena.set("travel_fade_seconds", 0.0)
	arena.set("area_seed", area_seed)
	change_scene_to_node(arena)
	await frames(4)
	arena.director.spawning_enabled = false
	return arena


func _test_wiring() -> void:
	gi = root.get_node("GameInput")
	gl = root.get_node("GameLocale")
	ga = root.get_node("GameAudio")
	gp = root.get_node("GameProgress")
	session = root.get_node("RunSession")
	var real_before := _real_profile_stamp()
	var saved_character: int = session.selected_character
	var saved_mode: int = session.selected_mode
	gi.begin_debug_lease()
	gl.begin_debug_lease()
	ga.debug_persistence_leases += 1
	gp.begin_debug_lease({"store": MemoryProfileStore.new(ProfileOwner.local_owner())})
	gl.set_locale_now("en")
	var arena: Node = await _new_arena(77)
	var oasis: OasisModel = arena.oases.model
	var travel: AreaTravelModel = arena.areas.model
	var shelter: Node = arena.get_node_or_null("Encounters/ForgottenShelter")
	check(oasis != null and oasis.opportunity != null and oasis.opportunity.rng_state() == oasis.rng.state
		and oasis.opportunity.policy.uses_shape_options(),
		"the arena's oasis model owns its shaped timer on its own stream")
	check(oasis != null and oasis.opportunity.policy.earliest_seconds == 60.0
		and oasis.opportunity.policy.cadence == EncounterTimingPolicy.Cadence.CARRIED_INTERVAL,
		"the arena's oasis timer carries the shipped rules")
	check(travel != null and travel.discovery_timer != null
		and travel.discovery_timer.rng_state() == travel.discovery_rng.state
		and travel.discovery_timer.policy.earliest_seconds == 90.0,
		"the arena's travel model owns its discovery timer on discovery_rng")
	var identity_script: GDScript = _identity_encounter()
	var phase_constant: Variant = identity_script.get(&"Phase") if identity_script != null else null
	var phases: Dictionary = phase_constant if phase_constant is Dictionary else {}
	check(phases.has("DORMANT") and phases.has("REVEALED"), "the runtime-loaded caravan script exposes its Phase enum")
	if not check_present(shelter, "the caravan is bound") or phases.is_empty():
		await _wiring_teardown(real_before, saved_character, saved_mode)
		return
	if int(shelter.phase) == int(phases["DORMANT"]):
		var armed: EncounterTimer = shelter.appearance_timer()
		check(armed != null and armed.policy.earliest_seconds == float(shelter.appear_at) and armed.is_waiting(),
			"a present caravan is armed at its seeded time")
	else:
		check(shelter.appearance_timer() == null, "an absent caravan schedules nothing")
	# The appear_at contract: writing it re-arms the timer at that time.
	shelter.phase = int(phases["DORMANT"])
	shelter.appear_at = float(arena.elapsed_time) + 0.5
	var timer: EncounterTimer = shelter.appearance_timer()
	check(timer != null and timer.policy.earliest_seconds == float(shelter.appear_at) and timer.is_waiting(),
		"writing appear_at re-arms the appearance")
	var stream: int = shelter.rng.state
	var attempts: int = shelter.reveal_attempts
	# Pause never ticks.
	arena.toggle_pause()
	await create_timer(0.3, true, false, true).timeout
	check(int(arena.flow_state) == FLOW_PAUSED and timer.elapsed() == 0.0 and not timer.is_started(),
		"pause never ticks the appearance")
	arena.toggle_pause()
	paused = true
	for index in range(3):
		arena.advance_frame(0.1)
	check(timer.is_waiting() and int(shelter.reveal_attempts) == attempts and int(shelter.rng.state) == stream,
		"before the time: no acceptance, no placement draw")
	var frames_used := 0
	while int(shelter.phase) == int(phases["DORMANT"]) and frames_used < 40:
		arena.advance_frame(0.1)
		frames_used += 1
	check(int(shelter.phase) == int(phases["REVEALED"]) and timer.is_consumed() and int(shelter.reveals) >= 1,
		"due: the real placement reveals and consumes the appearance (%d frames)" % frames_used)
	var reveals_now: int = shelter.reveals
	for index in range(10):
		arena.advance_frame(0.1)
	check(int(shelter.reveals) == reveals_now and timer.consume_refusals == 0, "the appearance is consumed once")
	# Oasis and discovery mirrors through real frames past their thresholds.
	for index in range(420):
		if not bool(arena.flow.is_playing()):
			break
		arena.advance_frame(0.25)
	check(oasis.rolls == oasis.opportunity.rolls and oasis.eligible_seconds == oasis.opportunity.eligible_seconds()
		and oasis.check_timer == oasis.opportunity.carried_seconds() and oasis.rng.state == oasis.opportunity.rng_state(),
		"real frames: the oasis mirrors equal its timer (%d rolls)" % oasis.rolls)
	# The first roll needs 60 s of run time plus one 10 s check interval.
	check(float(arena.elapsed_time) < 75.0 or oasis.rolls > 0 or int(oasis.state) != 0,
		"real frames past the first check produced oasis rolls")
	check(travel.discovery_attempts == travel.discovery_timer.rolls
		and travel.discovery_rng.state == travel.discovery_timer.rng_state(),
		"real frames: the discovery mirrors equal its timer (%d rolls)" % travel.discovery_attempts)
	check(travel.discovery_elapsed < 90.0 or travel.discovery_attempts > 0 or travel.discovered,
		"real surface frames past 90 s rolled the discovery")
	paused = false
	await _wiring_teardown(real_before, saved_character, saved_mode)


func check_present(value: Variant, label: String) -> bool:
	check(value != null, label)
	return value != null


func _wiring_teardown(real_before: String, saved_character: int, saved_mode: int) -> void:
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(6)
	session.selected_character = saved_character
	session.selected_mode = saved_mode
	gp.end_debug_lease()
	gl.end_debug_lease()
	gi.end_debug_lease()
	ga.debug_persistence_leases = maxi(0, int(ga.debug_persistence_leases) - 1)
	ga.stop_all_sfx()
	ga.stop_music(0.0)
	await create_timer(0.3, true, false, true).timeout
	check(_real_profile_stamp() == real_before, "the real player profile was neither created nor changed")
	done("wiring")
