extends SceneTree

# ---------------------------------------------------------------------------
# ENEMY AI CORE (package 4b): the shared enemy AI building blocks as pure
# models and in their REAL composition with the Bloated. Headless.
# Worker-written WITHOUT an engine; the coordinator imports and executes it.
#
#   band         RangeBand sanitizing (defaults, NaN / INF, inverted, tiny
#                hysteresis, per-actor copy) and the fit into a spit range
#   intent       RangeIntent: memory-less classification, every hysteresis
#                transition, no zigzag at either threshold (oscillating and
#                creeping distances), zero / NaN / INF distance, pressures
#                (CHASE, CLOSE_IN with its own hysteresis), cornered
#                fallback timing, reset / `changed`
#   phase        AttackPhase: READY -> WINDUP -> fire event -> COOLDOWN ->
#                READY with ONE advance per step, retry, idempotent finish /
#                abort, reentrant start refused, invalid delta, priming; the
#                fire event is published ONCE per windup (zero / extra /
#                invalid steps before finish() never repeat it; only a new
#                windup or a legacy prime_windup(true) re-arms it)
#   context      EnemyAIContext: target facts by id, change by id / jump,
#                away direction at zero distance (last valid, deterministic
#                seed), active time and continuous visibility, line memory,
#                service states
#   composition  a REAL Bloated (scene + data loaded at RUNTIME, after the
#                autoloads) in a bare physics sandbox: legacy chase without
#                a service (exact old velocity), ranged APPROACH / HOLD /
#                RETREAT with the stub service (tests/fixtures/
#                hostile_service_stub.gd), steering kinds, legacy property
#                adapters, frozen / closed service, zero distance, target
#                change, reentrant cancel / close / death, source contracts;
#                a MOVING body with a closed / freed / frozen service (no
#                motion, no decision, frozen clocks, knockback still works);
#                a retreat 1.35 m from the player into a finite rear wall
#                (navigates around it with the shared terrain steering)
#   cost         informational: the per-update cost of context + intent
#                (pure maths, prints "info: ai_core_update_usec=..."); no
#                frame-rate promise
#
# Production Node scripts are LOADED at runtime (never preloaded by this
# SceneTree main script): enemy.gd references autoloads (GameAudio), and a
# compile before their registration fails (the 4a lesson). The pure models
# below have no autoload reference and are preloaded.
# Summary: "ENEMY AI CORE checks=N failures=M sections=K/6"; exit 1 on any
# failure.
# Run: <godot_console.exe> --headless --path . --audio-driver Dummy \
#          --script res://tests/regression/enemy_ai_core.gd
# ---------------------------------------------------------------------------

const AttackPhase := preload("res://scripts/enemies/ai/attack_phase.gd")
const RangeIntent := preload("res://scripts/enemies/ai/range_intent.gd")
const EnemyAIContext := preload("res://scripts/enemies/ai/enemy_ai_context.gd")
const RangeBand := preload("res://scripts/definitions/range_band.gd")
const BLOATED := "res://data/enemies/bloated.tres"
const STUB_PATH := "res://tests/fixtures/hostile_service_stub.gd"
const BLOATED_SOURCE := "res://scripts/enemies/bloated_enemy.gd"
const ENEMY_SOURCE := "res://scripts/enemies/enemy.gd"
const STEERING_SOURCE := "res://scripts/enemies/terrain_steering.gd"
const AI_SOURCES := ["res://scripts/enemies/ai/attack_phase.gd", "res://scripts/enemies/ai/range_intent.gd",
	"res://scripts/enemies/ai/enemy_ai_context.gd"]
const KIND_NONE := 0
const KIND_PURSUIT := 1
const KIND_AUTHORED := 2
const EPS := 0.0001
# phase / composition minimums were raised by the QA fix pass (F2 one-time
# fire event; F3 inactive-service motion; F4 near-player rear wall).
const SECTION_MINIMUMS := {"band": 12, "intent": 30, "phase": 50, "context": 20, "composition": 60, "cost": 2}

var checks := 0
var failures := 0
var section := ""
var section_counts := {}
var sections_complete := 0
var sandbox: Node3D
var hero: Node3D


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
	begin_section("band")
	_test_band()
	end_section()
	begin_section("intent")
	_test_intent()
	end_section()
	begin_section("phase")
	_test_phase()
	end_section()
	begin_section("context")
	_test_context()
	end_section()
	begin_section("composition")
	await _test_composition()
	end_section()
	begin_section("cost")
	_test_cost()
	end_section()
	if sandbox != null and is_instance_valid(sandbox):
		sandbox.queue_free()
	await process_frame
	print("ENEMY AI CORE checks=%d failures=%d sections=%d/%d" % [checks, failures, sections_complete, SECTION_MINIMUMS.size()])
	quit(0 if failures == 0 and sections_complete == SECTION_MINIMUMS.size() else 1)


func near(a: float, b: float, tolerance: float = EPS) -> bool:
	return absf(a - b) <= tolerance


func flat(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()


# ------------------------------------------------------------------ band --

func _test_band() -> void:
	var shipped := (load(BLOATED) as EnemyDefinition).range_band
	check(shipped != null and shipped.get_script() == RangeBand, "bloated.tres ships a RangeBand")
	if shipped != null:
		check(near(float(shipped.get(&"preferred_min")), 4.2) and near(float(shipped.get(&"preferred_max")), 5.8)
			and near(float(shipped.get(&"hysteresis")), 0.3), "shipped band 4.2 .. 5.8 m, hysteresis 0.3 m")
		var copy: Resource = shipped.call(&"sanitized")
		check(copy != shipped and near(float(copy.get(&"preferred_min")), 4.2), "sanitized() returns a COPY with the same values")
	var defaults: Resource = RangeBand.new().call(&"sanitized")
	check(near(float(defaults.get(&"preferred_min")), RangeBand.DEFAULT_MIN) and near(float(defaults.get(&"preferred_max")), RangeBand.DEFAULT_MAX)
		and near(float(defaults.get(&"hysteresis")), RangeBand.DEFAULT_HYSTERESIS), "defaults survive sanitizing")
	var broken := RangeBand.new()
	broken.preferred_min = NAN
	broken.preferred_max = INF
	broken.hysteresis = NAN
	var fixed: Resource = broken.call(&"sanitized")
	check(near(float(fixed.get(&"preferred_min")), RangeBand.DEFAULT_MIN) and near(float(fixed.get(&"preferred_max")), RangeBand.DEFAULT_MAX)
		and near(float(fixed.get(&"hysteresis")), RangeBand.DEFAULT_HYSTERESIS), "NaN / INF fall back to the defaults")
	check(is_nan(broken.preferred_min), "the source resource is never written")
	var inverted := RangeBand.new()
	inverted.preferred_min = 8.0
	inverted.preferred_max = 3.0
	var ordered: Resource = inverted.call(&"sanitized")
	check(float(ordered.get(&"preferred_max")) >= float(ordered.get(&"preferred_min")), "an inverted band is ordered (max >= min)")
	var tiny := RangeBand.new()
	tiny.hysteresis = 0.0
	check(float(tiny.call(&"sanitized").get(&"hysteresis")) >= RangeBand.MIN_HYSTERESIS, "a zero hysteresis is raised (never jitter)")
	var low := RangeBand.new()
	low.preferred_min = 0.0
	low.hysteresis = 1.0
	var lifted: Resource = low.call(&"sanitized")
	check(float(lifted.get(&"preferred_min")) - float(lifted.get(&"hysteresis")) >= RangeBand.MIN_DISTANCE - EPS,
		"the retreat threshold stays a positive distance")
	# The fit inside a spit range (3..7 m) through RangeIntent.configure.
	var model := RangeIntent.new()
	model.configure(shipped, 3.0, 7.0)
	check(near(model.preferred_min, 4.2) and near(model.preferred_max, 5.8) and near(model.hysteresis, 0.3),
		"the shipped band already lies inside 3..7 m: unchanged")
	check(model.preferred_min - model.hysteresis >= 3.0 - EPS and model.preferred_max + model.hysteresis <= 7.0 + EPS,
		"both hysteresis thresholds (3.9 / 6.1 m) lie inside the spit range")
	var wide := RangeBand.new()
	wide.preferred_min = 1.5
	wide.preferred_max = 12.0
	model.configure(wide, 3.0, 7.0)
	check(near(model.preferred_min, 3.3) and near(model.preferred_max, 6.7), "a band wider than the spit range is fitted (3.3 .. 6.7 m)")
	var outside := RangeBand.new()
	outside.preferred_min = 9.0
	outside.preferred_max = 11.0
	model.configure(outside, 3.0, 7.0)
	check(near(model.preferred_min, 6.7) and near(model.preferred_max, 6.7), "a band beyond the range collapses to its nearest usable edge")
	model.configure(null)
	check(near(model.preferred_min, 4.2) and near(model.preferred_max, 5.8), "a missing band uses the defaults")
	var foreign := Resource.new()
	model.configure(foreign, 3.0, 7.0)
	check(near(model.preferred_min, 4.2), "a resource of another type is ignored (defaults)")


# ---------------------------------------------------------------- intent --

func _fresh_intent() -> RangeIntent:
	var model := RangeIntent.new()
	model.configure(null)
	return model


func _test_intent() -> void:
	var model := _fresh_intent()
	var none := RangeIntent.PRESSURE_NONE
	check(model.update(10.0, none, 0.016) == RangeIntent.APPROACH and model.changed, "far: APPROACH (fresh decision)")
	model.reset()
	check(model.update(5.0, none, 0.016) == RangeIntent.HOLD, "inside the band: HOLD")
	model.reset()
	check(model.update(4.0, none, 0.016) == RangeIntent.RETREAT, "a fresh decision at 4.0 m (below the band): RETREAT")
	model.reset()
	check(model.update(0.0, none, 0.016) == RangeIntent.RETREAT, "zero distance: RETREAT")
	model.reset()
	check(model.update(INF, none, 0.016) == RangeIntent.APPROACH, "an infinitely far target: APPROACH")
	var kept := model.intent
	check(model.update(NAN, none, 0.016) == kept and not model.changed, "an unknown (NaN) distance keeps the decision")
	var fresh := _fresh_intent()
	check(fresh.update(NAN, none, 0.016) == RangeIntent.HOLD, "NaN before any decision: HOLD (no motion)")
	# Hysteresis from HOLD.
	model = _fresh_intent()
	model.update(5.0, none, 0.016)
	check(model.update(4.0, none, 0.016) == RangeIntent.HOLD, "HOLD at 4.0 m: inside the 0.3 m hysteresis")
	check(model.update(3.91, none, 0.016) == RangeIntent.HOLD, "HOLD at 3.91 m")
	check(model.update(3.89, none, 0.016) == RangeIntent.RETREAT and model.changed, "RETREAT below 3.9 m")
	check(model.update(4.1, none, 0.016) == RangeIntent.RETREAT, "still RETREAT at 4.1 m (until the band edge)")
	check(model.update(4.2, none, 0.016) == RangeIntent.HOLD, "HOLD again at the band edge 4.2 m")
	check(model.update(6.0, none, 0.016) == RangeIntent.HOLD, "HOLD at 6.0 m (inside the outer hysteresis)")
	check(model.update(6.11, none, 0.016) == RangeIntent.APPROACH, "APPROACH beyond 6.1 m")
	check(model.update(5.9, none, 0.016) == RangeIntent.APPROACH, "still APPROACH at 5.9 m")
	check(model.update(5.8, none, 0.016) == RangeIntent.HOLD, "HOLD at the band edge 5.8 m")
	check(model.update(2.0, none, 0.016) == RangeIntent.RETREAT, "a jump from HOLD straight to RETREAT")
	check(model.update(9.0, none, 0.016) == RangeIntent.APPROACH, "a jump across the whole band from RETREAT to APPROACH")
	check(model.update(1.0, none, 0.016) == RangeIntent.RETREAT, "and back across it to RETREAT")
	# No zigzag at either threshold: jitter of +-0.1 m around 3.9 and 6.1 m.
	for threshold: float in [3.9, 6.1]:
		var jitter := _fresh_intent()
		jitter.update(5.0, none, 0.016)
		var before := jitter.transitions
		for index in range(200):
			jitter.update(threshold + (0.1 if index % 2 == 0 else -0.1), none, 0.016)
		check(jitter.transitions - before <= 1, "+-0.1 m jitter around %.1f m changes the intent at most once (%d)"
			% [threshold, jitter.transitions - before])
	# A creeping retreat (2 cm per step) stops ONCE at the edge, never restarts.
	var creep := _fresh_intent()
	creep.update(3.5, none, 0.016)
	var distance := 3.5
	var retreat_ends := 0
	for index in range(60):
		distance += 0.02
		var before_intent := creep.intent
		creep.update(distance, none, 0.016)
		if before_intent == RangeIntent.RETREAT and creep.intent == RangeIntent.HOLD:
			retreat_ends += 1
	check(retreat_ends == 1 and creep.intent == RangeIntent.HOLD, "a creeping retreat stops exactly once at the band edge")
	# Pressures.
	var chase := _fresh_intent()
	chase.update(5.0, none, 0.016)
	check(chase.update(5.0, RangeIntent.PRESSURE_CHASE, 0.016) == RangeIntent.APPROACH, "CHASE pressure: APPROACH inside the band")
	check(chase.update(3.0, RangeIntent.PRESSURE_CHASE, 0.016) == RangeIntent.APPROACH and chase.band_state == RangeIntent.RETREAT,
		"CHASE overrides even a RETREAT while the band state keeps tracking")
	check(chase.update(3.0, none, 0.016) == RangeIntent.RETREAT, "the band takes over the moment the pressure ends")
	var close_in := _fresh_intent()
	close_in.update(5.5, none, 0.016)
	check(close_in.update(5.5, RangeIntent.PRESSURE_CLOSE_IN, 0.016) == RangeIntent.APPROACH, "CLOSE_IN: a HOLD beyond the inner edge approaches")
	check(close_in.update(4.25, RangeIntent.PRESSURE_CLOSE_IN, 0.016) == RangeIntent.APPROACH, "CLOSE_IN keeps approaching to 4.2 m")
	check(close_in.update(4.2, RangeIntent.PRESSURE_CLOSE_IN, 0.016) == RangeIntent.HOLD, "CLOSE_IN stops at the inner edge")
	check(close_in.update(4.4, RangeIntent.PRESSURE_CLOSE_IN, 0.016) == RangeIntent.HOLD, "CLOSE_IN does not restart within its hysteresis")
	check(close_in.update(4.6, RangeIntent.PRESSURE_CLOSE_IN, 0.016) == RangeIntent.APPROACH, "CLOSE_IN restarts beyond 4.5 m")
	close_in.update(3.5, none, 0.016)
	check(close_in.update(3.5, RangeIntent.PRESSURE_CLOSE_IN, 0.016) == RangeIntent.RETREAT, "CLOSE_IN never suppresses a RETREAT")
	# Cornered fallback: 0.6 s of blocked retreat -> 1.5 s HOLD -> retreat again.
	var cornered := _fresh_intent()
	cornered.update(3.0, none, 1.0 / 60.0)
	var held_at := -1
	var resumed_at := -1
	for index in range(300):
		# A retreat request that never moves (a corner): note, then decide.
		cornered.note_motion(0.02, 0.0, 1.0 / 60.0)
		cornered.update(3.0, none, 1.0 / 60.0)
		if held_at < 0 and cornered.intent == RangeIntent.HOLD:
			held_at = index
		elif held_at >= 0 and resumed_at < 0 and cornered.intent == RangeIntent.RETREAT:
			resumed_at = index
	check(held_at >= 34 and held_at <= 38, "a blocked retreat holds after ~0.6 s (step %d)" % held_at)
	check(resumed_at - held_at >= 88 and resumed_at - held_at <= 92,
		"and tries to retreat again after 1.5 s (%d steps later)" % (resumed_at - held_at))
	check(cornered.cornered_episodes >= 2 and cornered.cornered_episodes <= 3,
		"the fallback repeats at a bounded rate (%d episodes in 5 s)" % cornered.cornered_episodes)
	var moving := _fresh_intent()
	moving.update(3.0, none, 1.0 / 60.0)
	for index in range(120):
		moving.note_motion(0.02, 0.015, 1.0 / 60.0)
		moving.update(3.0, none, 1.0 / 60.0)
	check(moving.cornered_episodes == 0 and moving.intent == RangeIntent.RETREAT, "a retreat that really moves never falls back")
	var holding := _fresh_intent()
	holding.update(5.0, none, 1.0 / 60.0)
	for index in range(120):
		holding.note_motion(0.0, 0.0, 1.0 / 60.0)
		holding.update(5.0, none, 1.0 / 60.0)
	check(holding.cornered_episodes == 0, "a HOLD (no request) is never 'cornered'")
	holding.note_motion(NAN, NAN, NAN)
	check(holding.stall_time == 0.0, "invalid motion numbers are ignored")
	# reset() and `changed`.
	var resettable := _fresh_intent()
	resettable.update(5.0, none, 0.016)
	resettable.update(5.0, none, 0.016)
	check(not resettable.changed, "`changed` is false on a repeated decision")
	resettable.reset()
	check(not resettable.decided and resettable.intent == RangeIntent.HOLD, "reset() forgets the band memory but keeps the last intent")
	check(resettable.update(4.0, none, 0.016) == RangeIntent.RETREAT and resettable.changed,
		"after reset() 4.0 m is decided afresh (RETREAT), `changed` is true")
	check(RangeIntent.intent_name(RangeIntent.APPROACH) == "APPROACH" and RangeIntent.intent_name(RangeIntent.HOLD) == "HOLD"
		and RangeIntent.intent_name(RangeIntent.RETREAT) == "RETREAT", "intent names")


# ----------------------------------------------------------------- phase --

func _test_phase() -> void:
	var clock := AttackPhase.new()
	clock.configure(0.9, 7.0, 0.5)
	check(clock.phase == AttackPhase.READY and clock.can_start(), "a new clock is READY")
	check(clock.try_start() and clock.phase == AttackPhase.WINDUP and near(clock.windup_left(), 0.9), "start: WINDUP 0.9 s")
	check(not clock.try_start() and clock.rejected_starts == 1 and near(clock.windup_left(), 0.9),
		"a reentrant start is refused and changes nothing")
	var steps_to_fire := 0
	var fired := false
	for index in range(120):
		steps_to_fire += 1
		if clock.advance(1.0 / 60.0):
			fired = true
			break
	check(fired and absi(steps_to_fire - 54) <= 1, "the fire event after 0.9 s (%d steps)" % steps_to_fire)
	# QA fix F2: the fire event is ONE-TIME. (The first 4b draft asserted the
	# opposite here, "a due windup keeps reporting until finish()"; that was
	# the bug: a zero or extra step before finish() published a second shot.)
	check(not clock.advance(0.0) and clock.phase == AttackPhase.WINDUP and clock.is_fire_claimed(),
		"a zero step never republishes the claimed fire event (still WINDUP until finish)")
	check(not clock.advance(1.0 / 60.0) and not clock.advance(0.016) and clock.fire_events == 1,
		"further positive steps before finish() never republish it (one event)")
	check(not clock.advance(NAN) and not clock.advance(-1.0) and not clock.advance(INF) and clock.fire_events == 1,
		"non-finite / negative steps never republish it")
	check(near(clock.windup_progress(), 1.0), "progress 1 when due")
	check(clock.finish() and clock.phase == AttackPhase.COOLDOWN and near(clock.cooldown_left(), 7.0), "finish(): 7 s COOLDOWN")
	check(not clock.finish() and clock.finishes == 1 and near(clock.cooldown_left(), 7.0), "a second finish() is a no-op (one cooldown)")
	check(not clock.abort() and clock.phase == AttackPhase.COOLDOWN, "abort() outside a windup is a no-op")
	check(not clock.can_start() and not clock.try_start(), "no start during the cooldown")
	clock.advance(3.0)
	check(near(clock.cooldown_left(), 4.0), "ONE advance decrements the cooldown once (4 s left)")
	clock.advance(4.0)
	check(clock.phase == AttackPhase.READY and clock.cooldown_left() == 0.0, "cooldown over: READY in the same advance")
	clock.refuse()
	check(near(clock.retry_left, 0.5) and not clock.can_start(), "refuse(): 0.5 s retry")
	clock.advance(0.25)
	check(near(clock.retry_left, 0.25), "the retry counts down once per advance")
	clock.advance(0.3)
	check(clock.retry_left == 0.0 and clock.can_start(), "retry over: may start")
	check(not clock.advance(-1.0) and not clock.advance(NAN) and clock.phase == AttackPhase.READY, "invalid deltas change nothing")
	clock.try_start()
	check(clock.abort() and clock.phase == AttackPhase.READY and clock.cooldown_left() == 0.0, "abort(): READY without a cooldown")
	check(not clock.abort() and clock.aborts == 1, "a second abort() is a no-op")
	clock.try_start()
	clock.refuse()
	check(clock.retry_left == 0.0, "refuse() during a windup does nothing")
	clock.advance(0.45)
	check(near(clock.windup_progress(), 0.5, 0.01), "progress 0.5 halfway")
	# Priming (the Bloated's legacy property adapters).
	var primed := AttackPhase.new()
	primed.configure(0.9, 7.0, 0.5)
	primed.prime_cooldown(5.0)
	check(primed.phase == AttackPhase.COOLDOWN and near(primed.cooldown_left(), 5.0), "prime_cooldown(5): COOLDOWN 5 s")
	primed.prime_cooldown(0.0)
	check(primed.phase == AttackPhase.READY, "prime_cooldown(0): READY")
	primed.prime_windup(true)
	check(primed.phase == AttackPhase.WINDUP and near(primed.windup_left(), 0.9) and primed.starts == 0,
		"prime_windup(true): WINDUP with the full time, no counted start")
	primed.prime_windup_left(0.01)
	check(near(primed.windup_left(), 0.01), "prime_windup_left during a windup")
	primed.prime_cooldown(5.0)
	check(primed.phase == AttackPhase.WINDUP, "a cooldown prime during a windup is ignored")
	primed.prime_windup(false)
	check(primed.phase == AttackPhase.READY, "prime_windup(false): READY")
	primed.prime_windup_left(3.0)
	check(primed.windup_left() == 0.0, "prime_windup_left outside a windup is ignored")
	primed.prime_cooldown(4.0)
	primed.prime_windup(false)
	check(primed.phase == AttackPhase.COOLDOWN and near(primed.cooldown_left(), 4.0), "prime_windup(false) keeps a cooldown")
	primed.prime_retry(NAN)
	check(primed.retry_left == 0.0, "a NaN retry prime is 0")
	var bounded := AttackPhase.new()
	bounded.configure(NAN, -5.0, INF)
	check(near(bounded.windup_seconds, 0.9) and bounded.cooldown_seconds == 0.0 and near(bounded.retry_seconds, 0.5),
		"configure() sanitizes non-finite / negative data")
	bounded.try_start()
	bounded.finish()
	check(bounded.phase == AttackPhase.READY, "a zero cooldown returns straight to READY")
	_test_phase_once()


func _test_phase_once() -> void:
	# QA fix F2: exactly one fire event per windup, safe reentry, reset only
	# by a genuinely new windup (try_start or legacy prime_windup(true)).
	var once := AttackPhase.new()
	once.configure(0.9, 7.0, 0.5)
	once.try_start()
	check(not once.advance(0.5), "0.5 s into a 0.9 s windup: not due")
	check(once.advance(0.5) and once.fire_events == 1, "the step that makes it due publishes ONE event")
	check(not once.advance(0.0), "advance(0.0) after the event: nothing")
	check(not once.advance(0.016), "advance(0.016) before finish(): nothing")
	check(once.phase == AttackPhase.WINDUP and once.windup_left() <= 0.0, "still a due WINDUP until the owner finishes it")
	check(once.finish() and not once.finish() and once.finishes == 1, "finish() once, a second finish() is a no-op")
	check(not once.abort() and once.aborts == 0, "abort() after finish() is a no-op")
	check(not once.is_fire_claimed() and once.phase == AttackPhase.COOLDOWN, "the claim ends with the windup")
	once.advance(7.0)
	check(once.try_start() and not once.advance(0.4) and once.advance(0.6) and once.fire_events == 2,
		"a NEW windup has its own single event")
	check(not once.advance(0.016) and once.fire_events == 2, "which is claimed again (no repeat)")
	once.abort()
	# A zero cooldown: a fresh try_start straight after finish() is a new windup.
	var instant := AttackPhase.new()
	instant.configure(0.9, 0.0, 0.0)
	instant.try_start()
	check(instant.advance(1.0) and instant.finish() and instant.phase == AttackPhase.READY, "fire + finish with no cooldown")
	check(instant.try_start() and not instant.advance(0.0) and instant.advance(1.0) and instant.fire_events == 2,
		"the next windup (no cooldown) fires once again; a zero step created nothing")
	# Legacy priming: a primed windup with no time left fires ONCE on the next
	# POSITIVE step, never on a zero / invalid step.
	var primed := AttackPhase.new()
	primed.configure(0.9, 7.0, 0.5)
	primed.prime_windup(true)
	primed.prime_windup_left(0.0)
	check(not primed.advance(0.0) and not primed.advance(NAN) and primed.fire_events == 0,
		"a primed due windup: a zero / NaN step creates no event")
	check(primed.advance(1.0 / 60.0) and primed.fire_events == 1, "the next positive step publishes it once")
	check(not primed.advance(1.0 / 60.0), "and never again")
	primed.prime_windup_left(0.5)
	check(not primed.advance(1.0) and primed.fire_events == 1,
		"re-priming the time of the SAME windup never re-arms a claimed event")
	primed.prime_windup(true)
	check(primed.is_fire_claimed(), "prime_windup(true) on a running windup keeps it (and its claim)")
	primed.prime_windup(false)
	check(primed.phase == AttackPhase.READY and not primed.is_fire_claimed(), "prime_windup(false) ends the windup and its claim")
	primed.prime_windup(true)
	primed.prime_windup_left(0.0)
	check(primed.advance(1.0 / 60.0) and primed.fire_events == 2, "a NEW primed windup (legacy fixtures) fires once")
	var shape: Dictionary = primed.snapshot()
	check(bool(shape.get("fire_claimed", false)) and int(shape.get("fire_events", 0)) == 2, "the snapshot reports the claim")


# --------------------------------------------------------------- context --

func _test_context() -> void:
	var facts := EnemyAIContext.new(1234)
	check(not facts.has_target and facts.target_distance == INF and facts.service_state == EnemyAIContext.SERVICE_NONE,
		"a new context knows nothing")
	check(facts.observe_target(77, Vector3.ZERO, Vector3(3.0, 0.5, 4.0)) and facts.has_target, "the first sighting is a change")
	check(near(facts.target_distance, 5.0) and facts.to_target.y == 0.0, "flat distance 5 m (height ignored)")
	check(not facts.observe_target(77, Vector3.ZERO, Vector3(3.1, 0.0, 4.0)), "the same target moving a little is no change")
	check(facts.observe_target(78, Vector3.ZERO, Vector3(3.1, 0.0, 4.0)) and facts.target_changes == 2, "another id is a change")
	check(facts.observe_target(78, Vector3.ZERO, Vector3(10.0, 0.0, 4.0)), "a jump of more than 3 m is a change")
	var away := facts.away_direction()
	check(near(away.length(), 1.0) and away.x < 0.0, "the away direction points from the target")
	check(near(facts.toward_direction().dot(away), -1.0, 0.001), "toward is the opposite of away")
	facts.observe_target(78, Vector3(10.0, 0.0, 4.0), Vector3(10.0, 0.0, 4.0))
	check(facts.target_distance < EnemyAIContext.ZERO_DISTANCE and facts.away_direction().is_equal_approx(away),
		"zero distance: the LAST valid away direction")
	check(facts.toward_direction() == Vector3.ZERO, "zero distance: no toward direction")
	var blank := EnemyAIContext.new(90)
	blank.observe_target(5, Vector3.ZERO, Vector3.ZERO)
	var seeded := blank.away_direction()
	check(near(seeded.length(), 1.0) and seeded.is_equal_approx(Vector3(cos(PI * 0.5), 0.0, sin(PI * 0.5))),
		"zero distance without history: a deterministic per-instance direction")
	check(EnemyAIContext.new(90).away_direction().is_equal_approx(seeded), "the same seed gives the same direction")
	check(facts.observe_target(0, Vector3.ZERO, Vector3.ONE) and not facts.has_target, "id 0: the target is lost (a change)")
	check(not facts.observe_target(5, Vector3.ZERO, Vector3(NAN, 0.0, 0.0)) and not facts.has_target,
		"a non-finite position is no target")
	# Active time and continuous visibility.
	facts.advance_active(0.5, true)
	facts.advance_active(0.25, true)
	check(near(facts.active_age, 0.75) and near(facts.visible_time, 0.75), "active time and continuous on-screen time add up")
	facts.advance_active(0.1, false)
	check(near(facts.active_age, 0.85) and facts.visible_time == 0.0 and not facts.on_screen, "off screen resets the continuous time")
	facts.advance_active(NAN, true)
	facts.advance_active(-1.0, true)
	check(near(facts.active_age, 0.85), "invalid deltas never advance")
	# Line memory.
	facts.observe_target(9, Vector3.ZERO, Vector3(4.0, 0.0, 0.0))
	facts.note_line(false)
	check(facts.is_line_blocked() and near(facts.line_blocked_left, EnemyAIContext.LINE_BLOCKED_MEMORY), "a blocked line is remembered")
	facts.advance_active(1.0, true)
	check(facts.is_line_blocked(), "still remembered after 1 s")
	facts.advance_active(0.6, true)
	check(not facts.is_line_blocked(), "forgotten after 1.5 s of active time")
	facts.note_line(false)
	facts.note_line(true)
	check(not facts.is_line_blocked() and facts.line_reports_clear == 1 and facts.line_reports_blocked == 2,
		"a clear report ends the memory at once")
	facts.note_line(false)
	facts.observe_target(10, Vector3.ZERO, Vector3(4.0, 0.0, 0.0))
	check(not facts.is_line_blocked(), "a new target forgets the old line")
	facts.set_service(99)
	check(facts.service_state == EnemyAIContext.SERVICE_CLOSED and not facts.is_service_live(), "service states are clamped")
	facts.set_service(EnemyAIContext.SERVICE_LIVE)
	check(facts.is_service_live(), "SERVICE_LIVE")


# ----------------------------------------------------------- composition --

func _build_sandbox() -> void:
	sandbox = Node3D.new()
	sandbox.name = "EnemyAICoreSandbox"
	root.add_child(sandbox)
	sandbox.global_position = Vector3(5000.0, 0.0, 5000.0)
	var floor_body := StaticBody3D.new()
	floor_body.collision_layer = 1
	floor_body.collision_mask = 0
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(200.0, 1.0, 200.0)
	shape.shape = box
	floor_body.add_child(shape)
	sandbox.add_child(floor_body)
	floor_body.position = Vector3(0.0, -0.5, 0.0)
	hero = Node3D.new()
	hero.name = "StandInPlayer"
	sandbox.add_child(hero)
	hero.position = Vector3.ZERO


func spawn(offset: Vector3, service: Node, speed: float = -1.0) -> CharacterBody3D:
	var definition := load(BLOATED) as EnemyDefinition
	var body := definition.scene.instantiate() as CharacterBody3D
	body.set("definition", definition)
	body.set("player", hero)
	body.set("screen_check_override", 1)
	if service != null:
		body.call("bind_hostile_projectiles", service)
	sandbox.add_child(body)
	body.global_position = hero.global_position + offset
	if speed >= 0.0:
		body.set("movement_speed", speed)
	return body


func physics(count: int) -> void:
	for index in range(maxi(count, 0)):
		await physics_frame


func flat_velocity(body: Node3D) -> Vector3:
	var value: Vector3 = body.get("velocity")
	return Vector3(value.x, 0.0, value.z)


func intent_of(body: Node) -> int:
	return int((body.call("ai_snapshot") as Dictionary).get("intent", -1))


func _test_composition() -> void:
	_build_sandbox()
	await physics(2)
	var stub_script := load(STUB_PATH) as GDScript
	check(stub_script != null and stub_script.can_instantiate(), "the service stub loads at runtime")
	var stub: Node = stub_script.new()
	sandbox.add_child(stub)
	# 1. Source contracts: the Bloated composes the models, owns no physics
	# step, and the models stay pure.
	var bloated_text := FileAccess.get_file_as_string(BLOATED_SOURCE)
	check(bloated_text.contains("preload(\"res://scripts/enemies/ai/attack_phase.gd\")")
		and bloated_text.contains("preload(\"res://scripts/enemies/ai/range_intent.gd\")")
		and bloated_text.contains("preload(\"res://scripts/enemies/ai/enemy_ai_context.gd\")"), "bloated_enemy.gd composes all three models")
	check(not bloated_text.contains("func _physics_process") and not bloated_text.contains("move_and_slide("),
		"bloated_enemy.gd owns no physics step (one movement loop in enemy.gd)")
	check(FileAccess.get_file_as_string(ENEMY_SOURCE).contains("func notify_locomotion_intent_changed")
		and FileAccess.get_file_as_string(STEERING_SOURCE).contains("func cancel_detour"), "the generic intent hook exists")
	for path: String in AI_SOURCES:
		var text := FileAccess.get_file_as_string(path)
		var pure := text.begins_with("extends RefCounted")
		for token in ["get_tree", "Engine.", "GameAudio", "GameProgress", "Node3D", "get_nodes_in_group", "add_child",
				"get_world_3d", "intersect_", "randf", "randi("]:
			pure = pure and not text.contains(token)
		check(pure, "%s is a pure RefCounted model (no tree, world, autoload, RNG)" % path.get_file())
	# 2. Legacy chase without a service: the exact old velocity.
	var legacy := spawn(Vector3(10.0, 0.0, 0.0), null)
	await physics(10)
	var to_hero := hero.global_position - legacy.global_position
	to_hero.y = 0.0
	var expected := to_hero.normalized() * float(legacy.call("pursuit_speed"))
	check(flat_velocity(legacy).distance_to(expected) < 0.01, "no service: the inherited straight chase (%s)" % str(flat_velocity(legacy)))
	check(not bool(legacy.call("uses_range_intent")) and int(legacy.get("intent_changes")) == 0, "no service: no range intent")
	check(near(float((legacy.get("mesh") as Node3D).rotation.y), 0.0), "no service: no facing change")
	legacy.global_position = hero.global_position + Vector3(2.0, 0.0, 0.0)
	await physics(4)
	check(flat_velocity(legacy).x < 0.0, "no service at 2 m: still chases (legacy), never retreats")
	check(int(legacy.call("_terrain_kind_now")) == KIND_PURSUIT, "no service: KIND_PURSUIT steering")
	check(not bool(legacy.call("_terrain_observes_near_player", KIND_PURSUIT))
		and not bool(legacy.call("_terrain_observes_near_player", KIND_AUTHORED)),
		"no service: the default near-player terrain rule (hook false for every kind)")
	legacy.queue_free()
	# 3. Ranged APPROACH / HOLD / RETREAT with a live stub (warnings refused).
	stub.set("grant", false)
	var far := spawn(Vector3(10.0, 0.0, 0.0), stub)
	await physics(10)
	check(bool(far.call("uses_range_intent")) and intent_of(far) == RangeIntent.APPROACH, "10 m: APPROACH")
	var far_expected := (hero.global_position - far.global_position)
	far_expected.y = 0.0
	check(flat_velocity(far).distance_to(far_expected.normalized() * float(far.call("pursuit_speed"))) < 0.01,
		"APPROACH is exactly the inherited chase velocity")
	check(int(far.call("_terrain_kind_now")) == KIND_PURSUIT, "APPROACH steers as KIND_PURSUIT")
	far.queue_free()
	# East of the player: facing it means a quarter turn from the spawn yaw.
	var holder := spawn(Vector3(5.0, 0.0, 0.0), stub)
	await physics(4)
	var held_at := holder.global_position
	await physics(60)
	check(intent_of(holder) == RangeIntent.HOLD and flat(holder.global_position, held_at) < 0.01, "5 m: HOLD, the body stays")
	check(flat_velocity(holder).length() < 0.001, "HOLD: zero voluntary velocity")
	var facing := float((holder.get("mesh") as Node3D).rotation.y)
	var toward_hero := (hero.global_position - holder.global_position).normalized()
	check(absf(wrapf(facing - atan2(-toward_hero.x, -toward_hero.z), -PI, PI)) < 0.1, "HOLD: the belly faces the player")
	holder.queue_free()
	var nearby := spawn(Vector3(-2.5, 0.0, 0.0), stub)
	await physics(10)
	check(intent_of(nearby) == RangeIntent.RETREAT, "2.5 m: RETREAT")
	var away_velocity := flat_velocity(nearby)
	check(away_velocity.x < 0.0 and away_velocity.length() <= float(nearby.call("pursuit_speed")) + 0.001,
		"RETREAT moves AWAY at no more than pursuit_speed (%.3f m/s)" % away_velocity.length())
	check(int(nearby.call("_terrain_kind_now")) == KIND_AUTHORED, "RETREAT steers as KIND_AUTHORED (its own direction)")
	var retreat_frames := 0
	while intent_of(nearby) == RangeIntent.RETREAT and retreat_frames < 300:
		retreat_frames += 1
		await physics_frame
	var settled := flat(nearby.global_position, hero.global_position)
	check(intent_of(nearby) == RangeIntent.HOLD and settled >= 4.15 and settled <= 4.35,
		"the retreat ends at the band edge (%.2f m)" % settled)
	var changes := int(nearby.get("intent_changes"))
	await physics(60)
	check(int(nearby.get("intent_changes")) == changes, "and then holds without zigzag")
	nearby.queue_free()
	# 4. Legacy property adapters (no second state).
	var adapter := spawn(Vector3(0.0, 0.0, -5.0), stub, 0.0)
	await physics(2)
	var clock: AttackPhase = adapter.get("spit_phase")
	adapter.set("spit_cooldown", 5.0)
	check(clock.phase == AttackPhase.COOLDOWN and near(float(adapter.get("spit_cooldown")), 5.0)
		and int(adapter.get("spit_state")) == 0, "spit_cooldown = 5 primes the model; spit_state stays READY")
	adapter.set("spit_state", 1)
	check(clock.phase == AttackPhase.WINDUP and int(adapter.get("spit_state")) == 1 and near(float(adapter.get("spit_warning_left")), 0.9),
		"spit_state = SPIT_WARNING primes a full windup")
	adapter.set("spit_warning_left", 0.3)
	check(near(clock.windup_left(), 0.3), "spit_warning_left writes the windup time")
	adapter.set("spit_state", 0)
	check(clock.phase == AttackPhase.READY and float(adapter.get("spit_warning_left")) == 0.0, "spit_state = SPIT_READY ends the prime")
	adapter.set("spit_retry", 0.4)
	adapter.set("spit_age", 10.0)
	adapter.set("spit_visible_time", 5.0)
	var facts: EnemyAIContext = adapter.get("ai_context")
	check(near(clock.retry_left, 0.4) and near(facts.active_age, 10.0) and near(facts.visible_time, 5.0),
		"spit_retry / spit_age / spit_visible_time delegate to the models")
	check(int(stub.get("begun")) == 0, "priming never reserves a slot")
	# 5. A real warning through the stub: reentrant cancel / close / death.
	stub.set("grant", true)
	adapter.set("spit_retry", 0.0)
	adapter.set("spit_cooldown", 0.0)
	var started := false
	for index in range(30):
		await physics_frame
		if int(adapter.get("spit_state")) == 1:
			started = true
			break
	check(started and int(stub.get("begun")) == 1 and int(adapter.get("spit_warnings")) == 1, "a real windup through the service")
	adapter.call("cancel_spit_warning")
	adapter.call("cancel_spit_warning")
	check(int(adapter.get("spit_cancels")) == 1 and clock.finishes == 1 and near(float(adapter.get("spit_cooldown")), 7.0, 0.05),
		"two cancels: ONE cancel, ONE cooldown")
	check(not bool(stub.call("holds_warning", adapter)) and not bool(adapter.call("is_spit_warning_visible")), "slot released, visuals hidden")
	adapter.set("spit_cooldown", 0.0)
	await physics(3)
	check(int(adapter.get("spit_state")) == 1, "the next windup starts")
	stub.call("close")
	stub.call("close")
	check(int(adapter.get("spit_state")) == 0 and int(adapter.get("spit_cancels")) == 2 and int(stub.get("cancels_sent")) == 1,
		"close cancels AT ONCE and a second close is idempotent")
	var begun_after_close := int(stub.get("begun"))
	adapter.set("spit_cooldown", 0.0)
	var age_before := float(adapter.get("spit_age"))
	await physics(20)
	check(int(stub.get("begun")) == begun_after_close and int(adapter.get("spit_warnings")) == 2,
		"a CLOSED service never starts a new action")
	check(near(float(adapter.get("spit_age")), age_before) and facts.service_state == EnemyAIContext.SERVICE_CLOSED,
		"a closed service freezes the action clocks (context: CLOSED)")
	check(bool(adapter.call("uses_range_intent")), "a closed service is still ranged mode (not the legacy chase)")
	adapter.queue_free()
	# 6. Frozen service (bound, not PLAYING): no clock advances.
	var frozen_stub: Node = stub_script.new()
	sandbox.add_child(frozen_stub)
	frozen_stub.set("live", false)
	var frozen := spawn(Vector3(0.0, 0.0, 5.0), frozen_stub, 0.0)
	frozen.set("spit_age", 1.0)
	await physics(20)
	check(near(float(frozen.get("spit_age")), 1.0) and int(frozen_stub.get("begun")) == 0, "a frozen service: no time passes, nothing starts")
	frozen_stub.set("live", true)
	await physics(6)
	check(float(frozen.get("spit_age")) > 1.0, "live again: the clocks resume without catch-up")
	check(float(frozen.get("spit_age")) < 1.0 + 7.0 / 60.0 + 0.001, "exactly the resumed steps (no catch-up)")
	frozen.queue_free()
	await _test_inactive_service_motion(stub_script)
	# 7. Zero distance and a target change.
	var stub_two: Node = stub_script.new()
	sandbox.add_child(stub_two)
	var overlap := spawn(Vector3.ZERO, stub_two)
	await physics(3)
	var escape := flat_velocity(overlap)
	check(intent_of(overlap) == RangeIntent.RETREAT and escape.is_finite() and escape.length() > 0.5,
		"zero distance: RETREAT along a finite fallback direction")
	await physics(30)
	check(flat(overlap.global_position, hero.global_position) > 0.3, "and really leaves the target")
	var other_hero := Node3D.new()
	sandbox.add_child(other_hero)
	other_hero.global_position = overlap.global_position + Vector3(9.0, 0.0, 0.0)
	var context_two: EnemyAIContext = overlap.get("ai_context")
	var target_changes := context_two.target_changes
	var resets := (overlap.get("range_intent") as RangeIntent).resets
	overlap.set("player", other_hero)
	await physics(3)
	check(context_two.target_changes == target_changes + 1 and (overlap.get("range_intent") as RangeIntent).resets == resets + 1,
		"a new target: one change, the band decision restarts")
	check(intent_of(overlap) == RangeIntent.APPROACH and context_two.target_id == other_hero.get_instance_id(),
		"9 m from the new target: APPROACH it")
	# 8. Death during a windup: no later fire, slot released.
	stub_two.set("grant", true)
	stub_two.set("launch_result", true)
	var doomed := spawn(Vector3(0.0, 0.0, 5.0), stub_two, 0.0)
	doomed.set("spit_age", 10.0)
	doomed.set("spit_visible_time", 5.0)
	await physics(3)
	check(int(doomed.get("spit_state")) == 1, "a windup before the death")
	var launches_before := int(stub_two.get("launches"))
	doomed.call("take_hit", 1.0e9)
	check(int(doomed.get("spit_state")) == 0 and not bool(stub_two.call("holds_warning", doomed)), "death ends the windup AT ONCE")
	await physics(70)
	check(int(stub_two.get("launches")) == launches_before, "a dead Bloated never fires later")
	overlap.queue_free()
	other_hero.queue_free()
	await physics(2)
	await _test_near_player_rear_wall(stub_script)


func _test_inactive_service_motion(stub_script: GDScript) -> void:
	# QA fix F3: a BOUND service that is CLOSED, FREED or FROZEN stops every
	# voluntary AI action of a MOVING Bloated (shipped speed, not pinned):
	# no motion, no intent decision, no active / fallback clock. Physical
	# knockback still moves it. Movement and clocks are measured, not only
	# the warning count.
	var closing_stub: Node = stub_script.new()
	sandbox.add_child(closing_stub)
	var mover := spawn(Vector3(8.0, 0.0, 0.0), closing_stub)
	await physics(10)
	check(intent_of(mover) == RangeIntent.APPROACH and flat_velocity(mover).length() > 0.5,
		"8 m with a LIVE service: APPROACH really moves the body")
	closing_stub.call("close")
	var model: RangeIntent = mover.get("range_intent")
	var facts: EnemyAIContext = mover.get("ai_context")
	var closed_at := mover.global_position
	var updates := model.updates
	var age := facts.active_age
	var stall := model.stall_time
	var cornered := model.cornered_left
	await physics(120)
	var drift := flat(mover.global_position, closed_at)
	check(drift < 0.01 and flat_velocity(mover).length() < 0.001,
		"CLOSED at 8 m: 120 steps without voluntary motion (%.3f m)" % drift)
	check(model.updates == updates and near(facts.active_age, age),
		"CLOSED: no intent decision and no active clock ages")
	check(near(model.stall_time, stall) and near(model.cornered_left, cornered),
		"CLOSED: the cornered-fallback clocks are frozen")
	check(bool(mover.call("uses_range_intent")) and facts.service_state == EnemyAIContext.SERVICE_CLOSED,
		"CLOSED is still ranged mode (never the legacy chase)")
	var knocked_from := mover.global_position
	mover.call("apply_knockback", Vector3.RIGHT, 8.0)
	await physics(4)
	check(flat(mover.global_position, knocked_from) > 0.02, "CLOSED: a physical knockback still moves it (one movement loop)")
	mover.queue_free()
	# A bound service that is FREED counts as CLOSED.
	var freed_stub: Node = stub_script.new()
	sandbox.add_child(freed_stub)
	var orphan := spawn(Vector3(-8.0, 0.0, 0.0), freed_stub)
	await physics(10)
	check(intent_of(orphan) == RangeIntent.APPROACH and flat_velocity(orphan).length() > 0.5, "8 m, LIVE: the second body approaches")
	freed_stub.free()
	var orphan_at := orphan.global_position
	await physics(60)
	var orphan_facts: EnemyAIContext = orphan.get("ai_context")
	check(flat(orphan.global_position, orphan_at) < 0.01 and orphan_facts.service_state == EnemyAIContext.SERVICE_CLOSED,
		"a FREED service is CLOSED: no voluntary motion (%.3f m)" % flat(orphan.global_position, orphan_at))
	check(bool(orphan.call("uses_range_intent")) and int(orphan.get("spit_warnings")) == 0,
		"a freed service keeps ranged mode and starts nothing")
	orphan.queue_free()
	# FROZEN (bound, not PLAYING): no motion and no decision; live again it
	# moves exactly the resumed steps (no catch-up).
	var frozen_stub: Node = stub_script.new()
	sandbox.add_child(frozen_stub)
	frozen_stub.set("live", false)
	var still := spawn(Vector3(0.0, 0.0, -8.0), frozen_stub)
	await physics(2)
	var still_at := still.global_position
	var still_model: RangeIntent = still.get("range_intent")
	await physics(60)
	check(flat(still.global_position, still_at) < 0.01 and still_model.updates == 0
		and float(still.get("spit_age")) == 0.0, "FROZEN at 8 m: no motion, no intent decision, no active age")
	frozen_stub.set("live", true)
	await physics(10)
	var resumed := flat(still.global_position, still_at)
	check(intent_of(still) == RangeIntent.APPROACH and resumed > 0.05, "live again: it approaches (%.3f m)" % resumed)
	check(resumed <= float(still.call("pursuit_speed")) * 10.0 / 60.0 + 0.01, "only the resumed steps of motion (no catch-up)")
	still.queue_free()
	await physics(2)


func _wall_overlap(point: Vector3, center: Vector3, half_x: float, half_z: float, radius: float) -> bool:
	# Does a body of `radius` at `point` overlap an axis-aligned wall box
	# (beyond a small solver tolerance)?
	var dx := absf(point.x - center.x)
	var dz := absf(point.z - center.z)
	var reach := radius - 0.1
	return (dz < half_z and dx < half_x + reach) or (dx < half_x and dz < half_z + reach)


func _test_near_player_rear_wall(stub_script: GDScript) -> void:
	# QA fix F4: the player at the origin, the Bloated 1.35 m away (+x), a
	# FINITE static wall right behind it (centre x = 2.30 m, size 0.4 x 3 x 3,
	# both ends open). The retreat lies inside enemy.gd's near-player terrain
	# zone; it must still navigate around the wall with the shared steering
	# (no permanent HOLD: this wall is passable), never through it, never
	# faster, with bounded probes.
	var wall_stub: Node = stub_script.new()
	sandbox.add_child(wall_stub)
	var wall_center := hero.global_position + Vector3(2.30, 0.0, 0.0)
	var wall := StaticBody3D.new()
	wall.name = "NearPlayerRearWall"
	wall.collision_layer = 1
	wall.collision_mask = 0
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(0.4, 3.0, 3.0)
	shape.shape = box
	wall.add_child(shape)
	sandbox.add_child(wall)
	wall.global_position = wall_center + Vector3.UP * 1.5
	await physics(2)
	var body := spawn(Vector3(1.35, 0.0, 0.0), wall_stub)
	await physics(3)
	var radius := float(body.call("get_body_radius"))
	check(intent_of(body) == RangeIntent.RETREAT and int(body.call("_terrain_kind_now")) == KIND_AUTHORED,
		"1.35 m: RETREAT, steered by its own direction")
	check(bool(body.call("_terrain_observes_near_player", KIND_AUTHORED))
		and not bool(body.call("_terrain_observes_near_player", KIND_PURSUIT)),
		"only the retreat may judge scenery next to the player")
	var pursuit := float(body.call("pursuit_speed"))
	var fastest := 0.0
	var overlap := false
	var finite := true
	for index in range(12 * 60):
		await physics_frame
		fastest = maxf(fastest, flat_velocity(body).length())
		overlap = overlap or _wall_overlap(body.global_position, wall_center, 0.2, 1.5, radius)
		finite = finite and body.global_position.is_finite()
		if intent_of(body) == RangeIntent.HOLD and flat(body.global_position, hero.global_position) >= 4.0:
			break
	var end_distance := flat(body.global_position, hero.global_position)
	check(end_distance >= 4.0, "it gets around the finite rear wall to the band (%.2f m, x=%.3f z=%.3f)"
		% [end_distance, body.global_position.x - hero.global_position.x, body.global_position.z - hero.global_position.z])
	check(not overlap and finite, "never into or through the wall, finite positions")
	check(fastest <= pursuit + 0.002, "never faster than pursuit_speed (%.3f)" % fastest)
	var steering: Object = body.call("get_terrain_steering")
	var snap: Dictionary = steering.call("snapshot") if steering != null else {}
	check(steering != null and int(snap.get("detours", 0)) >= 1, "the shared terrain steering made the detour")
	check(int(snap.get("casts", 0)) <= 40, "bounded probes (%d)" % int(snap.get("casts", 0)))
	body.queue_free()
	wall.queue_free()
	wall_stub.queue_free()
	await physics(2)


# ------------------------------------------------------------------ cost --

func _test_cost() -> void:
	# Informational: the pure per-step decision cost (context + intent).
	var facts := EnemyAIContext.new(7)
	var model := _fresh_intent()
	var iterations := 20000
	var start := Time.get_ticks_usec()
	for index in range(iterations):
		var offset := Vector3(4.0 + sin(float(index) * 0.01) * 2.5, 0.0, 1.0)
		facts.observe_target(11, Vector3.ZERO, offset)
		model.update(facts.target_distance, RangeIntent.PRESSURE_NONE, 1.0 / 60.0)
		model.note_motion(0.016, 0.016, 1.0 / 60.0)
	var per_update := float(Time.get_ticks_usec() - start) / float(iterations)
	print("info: ai_core_update_usec=%.3f (context + intent + motion note, pure GDScript)" % per_update)
	check(per_update > 0.0, "the decision cost was measured")
	check(model.transitions > 0 and model.transitions * 20 < iterations, "oscillating input stays bounded by the hysteresis (%d transitions)"
		% model.transitions)
