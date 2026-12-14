extends SceneTree

# ---------------------------------------------------------------------------
# ENEMY MELEE CORE (package 4c): the shared melee building blocks as pure
# models, the shipped data, the cached art, source contracts and the legacy
# fallback of a never-bound / closed actor in a bare sandbox. Headless.
# Worker-written WITHOUT an engine (no run claimed); the coordinator imports
# and executes it.
#
#   data       MeleeAttack sanitizing (defaults, NaN / INF, windows sorted,
#              clipped, at most two, empty -> one), start_distance bounds
#              (never below touching + slack, never above reach + radius), the
#              four shipped profiles (exact start tuning, explicit infects =
#              true), every other enemy without a module, private copies
#   phase      AttackPhase: the 4b READY / WINDUP / COOLDOWN contract unchanged
#              (constants, one fire event, finish / abort / prime) AND the
#              STRIKE EXTENSION: begin_active only on a claimed windup, the
#              [0, 0] span, one span per advance, the lazy last span, exact
#              recovery / cooldown time, interrupt / abort idempotence from
#              every phase, zero recovery, invalid deltas, prime guards
#   combo      MeleeCombo: fixed aim (flat, zero fallback), window overlap,
#              span ledger (one claim per step, rejected spans consumed, ended
#              combo claims nothing), accepted-hit ledger (once per combo, a
#              new combo resets it), cue ledger, MeleeArc geometry (reach to
#              the capsule SURFACE, arc to the centre, behind, side, height,
#              zero distance), deterministic seeded direction
#   timeline   a 60 Hz simulation of each profile: hit-window spans,
#              Runner two windows but ONE accepted hit, no span outside a
#              window, nothing after the strike
#   art        zone textures: size 2R+3, centre transparent, rim on +X at the
#              reach, nothing outside the arc, cached and bounded; accents
#   sources    contracts: one move_and_slide in enemy.gd, no physics step in
#              the models / service, pure models (executable code only:
#              comments never trip the scan), the judge path, Arena order
#              (cures before the poll), every game spawn through the
#              director's track_enemy path, no register_hit outside the judge
#   fallback   a bare actor with the module but NEVER bound: the exact old
#              chase, no attack, the old contact rule; bound to a service
#              that is then FREED: CLOSED (no attack, no contact infection,
#              NO voluntary motion, frozen clocks), a committed attack
#              cancelled; then a REAL live service (RunFlow PLAYING) made
#              non-live by close() / RunFlow PAUSED without a tree pause /
#              free(), each with a far READY Runner, an idle near Walker and
#              a committed Walker: LIVE positive control, then 60 real ticks
#              without voluntary drift, steering NONE, no clock, no start;
#              FROZEN holds the windup, CLOSED / FREED cancel it (pose reset
#              at once); a real knockback still moves every one of them
#
# Production Node scripts are LOADED at runtime (never preloaded by this
# SceneTree main script): enemy.gd references autoloads (GameAudio), so
# NodeTestFixtures load only after the autoloads registered (4a lesson). The
# pure models have no autoload reference and are preloaded.
# Summary: "ENEMY MELEE CORE checks=N failures=M sections=K/7"; exit 1 on any
# failure.
# Run: <godot_console.exe> --headless --path . --audio-driver Dummy \
#          --script res://tests/regression/enemy_melee_core.gd
# ---------------------------------------------------------------------------

const AttackPhase := preload("res://scripts/enemies/ai/attack_phase.gd")
const MeleeCombo := preload("res://scripts/enemies/ai/melee_combo.gd")
const MeleeAttack := preload("res://scripts/definitions/melee_attack.gd")
const Art := preload("res://scripts/presentation/enemy_melee_art.gd")
const WALKER := "res://data/enemies/walker.tres"
const RUNNER := "res://data/enemies/runner.tres"
const TANK := "res://data/enemies/tank.tres"
const SCARAB := "res://data/enemies/scarab.tres"
const OTHERS := ["res://data/enemies/bloated.tres", "res://data/enemies/jackal.tres",
	"res://data/enemies/carrion_vulture.tres", "res://data/enemies/burrowing_scorpion.tres",
	"res://data/enemies/dune_abomination.tres", "res://data/enemies/thirsting_saint.tres",
	"res://data/enemies/gravebound_pursuer.tres"]
const ENEMY_SCENE := "res://scenes/enemies/enemy.tscn"
const SERVICE_SCRIPT := "res://scripts/combat/enemy_melee_service.gd"
const EPS := 0.0001
const DT := 1.0 / 60.0
const SECTION_MINIMUMS := {"data": 26, "phase": 40, "combo": 30, "timeline": 10, "art": 12, "sources": 15,
	"fallback": 60}

var checks := 0
var failures := 0
var section := ""
var section_counts := {}
var sections_complete := 0
var sandbox: Node3D
var hero: CharacterBody3D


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
	begin_section("data")
	_test_data()
	end_section()
	begin_section("phase")
	_test_phase()
	end_section()
	begin_section("combo")
	_test_combo()
	end_section()
	begin_section("timeline")
	_test_timeline()
	end_section()
	begin_section("art")
	_test_art()
	end_section()
	begin_section("sources")
	_test_sources()
	end_section()
	begin_section("fallback")
	await _test_fallback()
	end_section()
	if sandbox != null and is_instance_valid(sandbox):
		sandbox.queue_free()
	await process_frame
	print("ENEMY MELEE CORE checks=%d failures=%d sections=%d/%d" % [checks, failures, sections_complete,
		SECTION_MINIMUMS.size()])
	quit(0 if failures == 0 and sections_complete == SECTION_MINIMUMS.size() else 1)


func near(a: float, b: float, tolerance: float = EPS) -> bool:
	return absf(a - b) <= tolerance


# ------------------------------------------------------------------- data --

func _test_data() -> void:
	var blank: Resource = MeleeAttack.new()
	check(not bool(blank.get("infects")), "the script default is infects = false (data must say true explicitly)")
	var copy: Resource = blank.call("sanitized")
	check(copy != blank and near(float(copy.get("windup_seconds")), 0.55) and near(float(copy.get("reach")), 1.15),
		"sanitized() returns a bounded copy with the defaults")
	var wild: Resource = MeleeAttack.new()
	wild.set("windup_seconds", NAN)
	wild.set("active_seconds", INF)
	wild.set("reach", -4.0)
	wild.set("arc_degrees", 900.0)
	wild.set("recovery_seconds", -1.0)
	wild.set("hit_windows", PackedVector2Array([Vector2(0.3, 0.1), Vector2(NAN, 0.2), Vector2(2.0, 3.0), Vector2(0.0, 0.05)]))
	var tame: Resource = wild.call("sanitized")
	check(near(float(tame.get("windup_seconds")), 0.55) and near(float(tame.get("active_seconds")), 0.14),
		"NaN / INF durations fall back")
	check(near(float(tame.get("reach")), 0.3) and near(float(tame.get("arc_degrees")), 180.0)
		and near(float(tame.get("recovery_seconds")), 0.0), "out-of-range values are clamped")
	var windows: PackedVector2Array = tame.get("hit_windows")
	check(windows.size() == 2, "at most two windows (invalid ones dropped)")
	check(near(windows[0].x, 0.1) and near(windows[0].y, 0.14) and windows[0].x <= windows[1].x,
		"windows ordered, inverted ones repaired, clipped to the strike")
	check(near(windows[1].x, 0.14) and near(windows[1].y, 0.14), "a window beyond the strike is clipped to its end")
	var empty := MeleeAttack.sanitized_windows(PackedVector2Array(), 0.2)
	check(empty.size() == 1 and near(empty[0].x, 0.0) and near(empty[0].y, 0.2), "an empty list becomes ONE window")
	# start_distance: between touching + slack and reach + radius.
	var start := float(blank.call("start_distance", 0.45, 0.45))
	check(near(start, 1.15 + 0.45 - 0.2), "Walker start = reach + player radius - margin (%.3f)" % start)
	var huge: Resource = MeleeAttack.new()
	huge.set("start_margin", 1.0)
	huge.set("reach", 0.5)
	var floor_start := float(huge.call("start_distance", 0.7, 0.45))
	check(near(floor_start, 0.95) or floor_start >= 0.7 + 0.45, "a start never closer than touching (or the reach limit)")
	check(floor_start <= 0.5 + 0.45 + EPS, "a start never beyond the real reach + radius")
	# STEP 7 CHANGED CONTRACT (reports/Changed-Contracts-DE.md, "Angriffsprofile"):
	# OLD every shipped profile said infects = true; NEW the user-approved
	# profiles (row[8] hp_damage, row[9] infects): Walker 15 + infects, Runner
	# 12 + infects (one accepted hit per double claw), Tank 30 + infects,
	# Scarab bite 10 WITHOUT infection. Timeline / geometry columns unchanged.
	# STEP 10 CHANGED CONTRACT (reports/Changed-Contracts-DE.md, Scarab lunge):
	# OLD Scarab active 0.10 s, NEW 0.16 s (the approved 0.7 m / 0.16 s lunge
	# lives inside the strike; still ONE window, now 0.06..0.16 s = the final
	# 0.10 s). Windup 0.35, recovery 0.40, cooldown, reach, arc, window count
	# and the player profile are unchanged; no other row changed.
	var table := {
		WALKER: [&"walker", 0.55, 0.14, 0.6, 0.65, 1.15, 75.0, 1, 15.0, true],
		RUNNER: [&"runner", 0.23, 0.32, 0.5, 0.45, 1.05, 70.0, 2, 12.0, true],
		TANK: [&"tank", 0.85, 0.2, 0.9, 0.9, 1.95, 135.0, 1, 30.0, true],
		SCARAB: [&"scarab", 0.35, 0.16, 0.4, 0.55, 0.95, 55.0, 1, 10.0, false],
	}
	for path: String in table:
		var row: Array = table[path]
		var definition := load(path) as EnemyDefinition
		var module: Resource = definition.melee_attack if definition != null else null
		check(module != null and module.get_script() == MeleeAttack, "%s carries a MeleeAttack module" % path.get_file())
		if module == null:
			continue
		var data: Resource = module.call("sanitized")
		check(StringName(data.get("profile")) == row[0] and bool(data.get("infects")) == bool(row[9])
			and near(float(data.get("hp_damage")), float(row[8])),
			"%s: profile id and the EXPLICIT approved profile (%.0f HP, infects %s)" % [path.get_file(), float(row[8]), str(row[9])])
		check(near(float(data.get("windup_seconds")), float(row[1])) and near(float(data.get("active_seconds")), float(row[2]))
			and near(float(data.get("recovery_seconds")), float(row[3])) and near(float(data.get("cooldown_seconds")), float(row[4])),
			"%s: the start-tuning timeline" % path.get_file())
		check(near(float(data.get("reach")), float(row[5])) and near(float(data.get("arc_degrees")), float(row[6]))
			and (data.get("hit_windows") as PackedVector2Array).size() == int(row[7]),
			"%s: reach / arc / window count" % path.get_file())
	var runner_windows: PackedVector2Array = ((load(RUNNER) as EnemyDefinition).melee_attack as Resource).get("hit_windows")
	check(runner_windows.size() == 2 and near(runner_windows[0].y, 0.07) and near(runner_windows[1].x, 0.18)
		and near(runner_windows[1].y, 0.25), "the Runner's two claws: 0..0.07 s and 0.18..0.25 s")
	for path: String in OTHERS:
		var other := load(path) as EnemyDefinition
		check(other != null and other.melee_attack == null, "%s keeps no melee module (legacy rules)" % path.get_file())


# ------------------------------------------------------------------ phase --

func _test_phase() -> void:
	check(AttackPhase.READY == 0 and AttackPhase.WINDUP == 1 and AttackPhase.COOLDOWN == 2
		and AttackPhase.ACTIVE == 3 and AttackPhase.RECOVERY == 4, "phase constants (4b values unchanged)")
	# 4b contract for an owner that never strikes (the spit).
	var spit := AttackPhase.new()
	spit.configure(0.9, 7.0, 0.5)
	check(spit.try_start() and not spit.begin_active() and spit.phase == AttackPhase.WINDUP,
		"begin_active refused before the fire event (and without a strike configured)")
	var fired := false
	for index in range(60):
		if spit.advance(DT):
			fired = true
			break
	check(fired and not spit.begin_active() and spit.phase == AttackPhase.WINDUP,
		"a spit clock (no strike configured) can never enter ACTIVE")
	check(spit.finish() and spit.phase == AttackPhase.COOLDOWN and near(spit.cooldown_left(), 7.0), "finish(): 7 s COOLDOWN as before")
	check(not spit.interrupt() or spit.phase == AttackPhase.COOLDOWN, "interrupt outside a commitment changes nothing")
	check(not spit.abort(), "abort outside a windup / strike is a no-op")
	# Strike owner.
	var clock := AttackPhase.new()
	clock.configure(0.55, 0.65, 0.25)
	clock.configure_strike(0.14, 0.6)
	check(near(clock.active_seconds, 0.14) and near(clock.recovery_seconds, 0.6), "configure_strike copies the durations")
	check(not clock.begin_active(), "begin_active refused in READY")
	check(clock.try_start() and clock.is_committed() and not clock.is_striking(), "WINDUP is committed")
	check(not clock.begin_active(), "begin_active refused before the claimed fire event")
	var windup_steps := 0
	var due := false
	while not due and windup_steps < 120:
		windup_steps += 1
		due = clock.advance(DT)
	check(due and absi(windup_steps - 33) <= 1, "the fire event after 0.55 s (%d steps)" % windup_steps)
	check(not clock.advance(0.0) and clock.phase == AttackPhase.WINDUP, "a zero step republishes nothing")
	check(clock.begin_active() and clock.phase == AttackPhase.ACTIVE and clock.is_striking(), "begin_active: ACTIVE")
	check(not clock.begin_active() and clock.strikes == 1, "a second begin_active is a no-op")
	check(clock.active_steps == 1 and near(clock.active_span_start, 0.0) and near(clock.active_elapsed, 0.0),
		"begin_active publishes the [0, 0] span as step 1")
	check(not clock.advance(DT) and clock.active_steps == 2 and near(clock.active_span_start, 0.0)
		and near(clock.active_elapsed, DT), "one advance = one span [0, dt]")
	var spans := 2
	while clock.phase == AttackPhase.ACTIVE and spans < 40 and clock.phase_left > 0.0:
		clock.advance(DT)
		spans += 1
	check(clock.phase == AttackPhase.ACTIVE and near(clock.active_elapsed, 0.14) and clock.phase_left <= 0.0,
		"the span that uses up the strike stays ACTIVE (its final span can be judged)")
	var steps_before := clock.active_steps
	check(not clock.advance(DT) and clock.phase == AttackPhase.RECOVERY and clock.active_steps == steps_before,
		"the NEXT advance enters RECOVERY without a new span")
	check(near(clock.phase_left, 0.6 - DT), "that advance's time already counts for the recovery (no time lost)")
	check(clock.is_committed() and clock.is_recovering() and not clock.is_striking(), "RECOVERY is committed, not striking")
	var recovery_steps := 1
	while clock.phase == AttackPhase.RECOVERY and recovery_steps < 100:
		clock.advance(DT)
		recovery_steps += 1
	check(absi(recovery_steps - 36) <= 1 and clock.phase == AttackPhase.COOLDOWN and near(clock.cooldown_left(), 0.65),
		"0.6 s recovery, then the 0.65 s COOLDOWN in the same advance (%d steps)" % recovery_steps)
	check(not clock.is_committed() and not clock.can_start(), "COOLDOWN is not committed; no start yet")
	clock.advance(0.65)
	check(clock.phase == AttackPhase.READY and clock.can_start(), "READY after the cooldown")
	check(clock.recoveries == 1 and clock.interrupts == 0 and clock.fire_events == 1, "counters of one full cycle")
	# interrupt / abort from every committed phase.
	for wanted: int in [AttackPhase.WINDUP, AttackPhase.ACTIVE, AttackPhase.RECOVERY]:
		var cut := AttackPhase.new()
		cut.configure(0.1, 0.5, 0.25)
		cut.configure_strike(0.1, 0.3)
		cut.try_start()
		if wanted != AttackPhase.WINDUP:
			cut.advance(0.2)
			cut.begin_active()
		if wanted == AttackPhase.RECOVERY:
			cut.advance(0.2)
			cut.advance(DT)
		check(cut.phase == wanted, "staged phase %d" % wanted)
		check(cut.interrupt() and cut.phase == AttackPhase.COOLDOWN and near(cut.cooldown_left(), 0.5),
			"interrupt from %d: the ordinary COOLDOWN" % wanted)
		check(not cut.interrupt() and cut.interrupts == 1, "interrupt is idempotent (%d)" % wanted)
	var leave := AttackPhase.new()
	leave.configure(0.1, 0.5, 0.25)
	leave.configure_strike(0.1, 0.3)
	leave.try_start()
	leave.advance(0.2)
	leave.begin_active()
	check(leave.abort() and leave.phase == AttackPhase.READY and leave.cooldown_left() == 0.0,
		"abort ends a strike WITHOUT a cooldown (leaving the tree)")
	check(not leave.abort() and leave.aborts == 1, "a second abort is a no-op")
	# Zero recovery and zero cooldown.
	var snap := AttackPhase.new()
	snap.configure(0.1, 0.0, 0.0)
	snap.configure_strike(0.05, 0.0)
	snap.try_start()
	snap.advance(0.2)
	snap.begin_active()
	snap.advance(0.1)
	check(snap.phase == AttackPhase.ACTIVE, "zero recovery: the used-up span still waits one advance")
	snap.advance(DT)
	check(snap.phase == AttackPhase.READY and snap.recoveries == 1, "zero recovery + zero cooldown: READY in that advance")
	# Invalid deltas and priming guards.
	var guarded := AttackPhase.new()
	guarded.configure(0.1, 0.5, 0.25)
	guarded.configure_strike(0.2, 0.3)
	guarded.try_start()
	guarded.advance(0.2)
	guarded.begin_active()
	guarded.advance(NAN)
	guarded.advance(-1.0)
	guarded.advance(INF)
	check(guarded.active_steps == 1 and near(guarded.active_elapsed, 0.0), "invalid deltas create no span")
	guarded.prime_cooldown(5.0)
	guarded.prime_windup(true)
	check(guarded.phase == AttackPhase.ACTIVE, "priming never pulls a strike back into a windup or a cooldown")
	var bounded := AttackPhase.new()
	bounded.configure_strike(NAN, -3.0)
	check(near(bounded.active_seconds, 0.14) and near(bounded.recovery_seconds, 0.0), "configure_strike sanitizes")
	var shape: Dictionary = clock.snapshot()
	check(shape.has("strikes") and shape.has("active_steps") and shape.has("fire_events"), "the snapshot reports both layers")


# ------------------------------------------------------------------ combo --

func _test_combo() -> void:
	var combo := MeleeCombo.new()
	combo.configure(PackedVector2Array([Vector2(0.0, 0.07), Vector2(0.18, 0.25)]), 1.05, 70.0, 1.0)
	check(not combo.running and combo.claim_span(1, 0.0, 0.0) == -1, "no combo: nothing can be claimed")
	combo.begin(11, 77, Vector3(3.0, 5.0, 4.0))
	check(combo.running and combo.flight_id == 11 and combo.target_id == 77, "begin: flight and target id")
	check(combo.aim.is_equal_approx(Vector3(0.6, 0.0, 0.8)), "the aim is flat and unit")
	var fallback := MeleeCombo.flat_unit(Vector3.ZERO, Vector3(0.0, 0.0, -2.0))
	check(fallback.is_equal_approx(Vector3(0.0, 0.0, -1.0)), "a zero direction uses the fallback")
	check(MeleeCombo.flat_unit(Vector3(NAN, 0.0, 0.0), Vector3.ZERO).is_equal_approx(Vector3.FORWARD), "NaN -> FORWARD")
	check(MeleeCombo.seeded_direction(123).is_equal_approx(MeleeCombo.seeded_direction(123))
		and not MeleeCombo.seeded_direction(1).is_equal_approx(MeleeCombo.seeded_direction(2)), "seeded directions are deterministic")
	check(combo.window_at(0.0, 0.0) == 0 and combo.window_at(0.06, 0.08) == 0 and combo.window_at(0.08, 0.17) == -1
		and combo.window_at(0.17, 0.19) == 1 and combo.window_at(0.26, 0.3) == -1, "window overlap rules")
	check(combo.claim_span(1, 0.0, 0.0) == 0, "step 1 [0, 0] opens window 0")
	check(combo.claim_span(1, 0.0, 0.0) == -1, "the same step is never judged twice")
	check(combo.claim_span(2, 0.08, 0.1) == -1 and combo.judged_step == 2 and combo.spans_rejected == 1,
		"a span between the windows is consumed and rejected")
	check(combo.claim_span(2, 0.18, 0.2) == -1, "a consumed step can not be re-claimed with other times")
	check(combo.claim_span(3, 0.18, 0.2) == 1, "window 1 can be claimed")
	check(combo.may_hit(11) and not combo.may_hit(12), "the live gate knows only the current flight")
	check(not combo.note_accepted(12) and combo.note_accepted(11) and not combo.note_accepted(11),
		"ONE accepted hit per combo; a stale flight is ignored")
	check(not combo.may_hit(11) and combo.claim_span(4, 0.2, 0.22) == -1, "after the accepted hit no span can be claimed")
	check(combo.accepted_hits == 1, "accepted counter")
	combo.end()
	check(not combo.running and combo.claim_span(5, 0.0, 0.25) == -1 and not combo.note_accepted(11),
		"an ended combo claims and accepts nothing")
	combo.begin(12, 77, Vector3.RIGHT)
	check(not combo.accepted and combo.judged_step == 0 and combo.may_hit(12), "a NEW combo starts fresh ledgers")
	check(combo.take_window_cue(0.0, 0.0) == 0 and combo.take_window_cue(0.0, 0.02) == -1
		and combo.take_window_cue(0.18, 0.2) == 1 and combo.take_window_cue(0.2, 0.22) == -1 and combo.cues == 2,
		"one cue per window per combo")
	# Geometry (reach 1.05 to the capsule SURFACE of a 0.45 m player).
	var origin := Vector3(10.0, 0.0, 10.0)
	check(combo.reaches(origin, origin + Vector3(1.4, 0.0, 0.0), 0.45), "in front, inside reach + radius")
	check(combo.reaches(origin, origin + Vector3(1.49, 0.0, 0.0), 0.45), "the capsule surface at the reach still counts")
	check(not combo.reaches(origin, origin + Vector3(1.52, 0.0, 0.0), 0.45), "beyond reach + radius: miss (stepped out)")
	check(not combo.reaches(origin, origin + Vector3(0.0, 0.0, 1.0), 0.45), "90 degrees to the side: outside the 70 degree arc")
	check(combo.reaches(origin, origin + Vector3(1.0, 0.0, 0.6), 0.45), "31 degrees: inside the 35 degree half arc")
	check(not combo.reaches(origin, origin + Vector3(-1.0, 0.0, 0.0), 0.45), "behind the attacker: miss")
	check(not combo.reaches(origin, origin + Vector3(1.0, 1.2, 0.0), 0.45), "another height (1.2 m above): miss")
	check(combo.reaches(origin, origin + Vector3(1.0, 0.9, 0.0), 0.45), "a step up within 1 m still counts")
	check(combo.reaches(origin, origin + Vector3(0.01, 0.0, 0.01), 0.45), "zero distance: inside (MeleeArc centre rule)")
	check(not combo.reaches(origin, Vector3(INF, 0.0, 0.0), 0.45) and not combo.reaches(Vector3(NAN, 0.0, 0.0), origin, 0.45),
		"non-finite positions never hit")
	var tank := MeleeCombo.new()
	tank.configure(PackedVector2Array([Vector2(0.0, 0.2)]), 1.95, 135.0, 1.0)
	tank.begin(1, 1, Vector3.RIGHT)
	check(tank.reaches(origin, origin + Vector3(0.5, 0.0, 1.0), 0.45), "the Tank's 135 degree arm slam reaches 63 degrees")
	check(not tank.reaches(origin, origin + Vector3(-0.2, 0.0, 1.0), 0.45), "but not behind its shoulder")
	var snapshot: Dictionary = combo.snapshot()
	check(int(snapshot.get("flight_id", 0)) == 12 and snapshot.has("accepted"), "snapshot")


# --------------------------------------------------------------- timeline --

func _simulate(path: String) -> Dictionary:
	# One full attack at 60 Hz: the clock publishes spans, the "resolver"
	# claims each step once and accepts the FIRST window span (as an unprotected
	# player standing in reach would); everything else is counted.
	var data: Resource = ((load(path) as EnemyDefinition).melee_attack as Resource).call("sanitized")
	var clock := AttackPhase.new()
	clock.configure(float(data.get("windup_seconds")), float(data.get("cooldown_seconds")), 0.25)
	clock.configure_strike(float(data.get("active_seconds")), float(data.get("recovery_seconds")))
	var combo := MeleeCombo.new()
	combo.configure(data.get("hit_windows"), float(data.get("reach")), float(data.get("arc_degrees")), 1.0)
	clock.try_start()
	combo.begin(1, 1, Vector3.RIGHT)
	var result := {"window_spans": 0, "accepted": 0, "outside": 0, "after": 0, "cues": 0}
	for index in range(240):
		var due := clock.advance(DT)
		if clock.phase == AttackPhase.WINDUP and due:
			clock.begin_active()
		if clock.phase != AttackPhase.ACTIVE and combo.running and clock.strikes > 0:
			combo.end()
		if clock.phase == AttackPhase.ACTIVE:
			if combo.take_window_cue(clock.active_span_start, clock.active_elapsed) >= 0:
				result["cues"] = int(result["cues"]) + 1
			if combo.window_at(clock.active_span_start, clock.active_elapsed) >= 0:
				result["window_spans"] = int(result["window_spans"]) + 1
			if combo.claim_span(clock.active_steps, clock.active_span_start, clock.active_elapsed) >= 0:
				if combo.note_accepted(1):
					result["accepted"] = int(result["accepted"]) + 1
		elif clock.strikes > 0 and combo.claim_span(clock.active_steps + 100 + index, 0.0, 9.0) >= 0:
			# After the strike began and ended: nothing may be claimable.
			result["after"] = int(result["after"]) + 1
		if clock.phase == AttackPhase.READY and clock.strikes > 0:
			break
	return result


func _test_timeline() -> void:
	for path: String in [WALKER, RUNNER, TANK, SCARAB]:
		var result := _simulate(path)
		check(int(result["accepted"]) == 1, "%s: exactly ONE accepted hit for a player standing in reach" % path.get_file())
		check(int(result["after"]) == 0, "%s: nothing can be claimed after the strike" % path.get_file())
		var expected_cues := 2 if path == RUNNER else 1
		check(int(result["cues"]) == expected_cues, "%s: %d strike cue(s)" % [path.get_file(), expected_cues])
	var runner := _simulate(RUNNER)
	check(int(runner["window_spans"]) >= 8, "the Runner's two claws publish window spans in both windows (%d)" % int(runner["window_spans"]))


# -------------------------------------------------------------------- art --

func _test_art() -> void:
	var walker := Art.zone_texture(&"walker", 1.15, 75.0)
	var radius := Art.zone_radius_pixels(1.15)
	check(radius == 23 and walker.get_width() == 2 * radius + 3 and walker.get_height() == 2 * radius + 3,
		"the Walker sector is %d px wide (radius = reach / pixel)" % walker.get_width())
	check(Art.zone_texture(&"walker", 1.15, 75.0) == walker, "the texture is cached (shared, no per-attack texture)")
	var image := walker.get_image()
	var centre := radius + 1
	check(image.get_pixel(centre, centre).a == 0.0, "the centre is transparent (the body stands there)")
	check(image.get_pixel(centre + radius, centre).a >= 0.99, "an opaque rim pixel along +X at the reach")
	check(image.get_pixel(centre - radius + 1, centre).a == 0.0, "nothing behind the attacker (outside the arc)")
	check(image.get_pixel(centre, centre + radius - 1).a == 0.0, "nothing at 90 degrees (outside a 75 degree arc)")
	var tank := Art.zone_texture(&"tank", 1.95, 135.0)
	var runner := Art.zone_texture(&"runner", 1.05, 70.0)
	check(tank.get_width() > walker.get_width() and runner.get_width() < walker.get_width(),
		"the Tank's warning is wider, the fast Runner's small")
	check(Art.profile_color(&"walker") != Art.profile_color(&"runner") and Art.profile_color(&"tank") != Art.profile_color(&"scarab"),
		"each profile has its own warning tone")
	for profile: StringName in [&"walker", &"runner", &"tank", &"scarab"]:
		var accent := Art.accent_texture(profile)
		check(accent.get_width() == 12 and accent.get_height() == 12 and Art.accent_texture(profile) == accent,
			"%s accent: 12 x 12, cached" % String(profile))
	for index in range(Art.ZONE_CACHE_MAX + 4):
		Art.zone_texture(&"walker", 0.5 + float(index) * 0.05, 60.0)
	check(Art._zones.size() <= Art.ZONE_CACHE_MAX and Art.zones_built >= Art.ZONE_CACHE_MAX,
		"the zone cache stays bounded (%d entries)" % Art._zones.size())


# ---------------------------------------------------------------- sources --

func _code_lines(text: String, statement: String) -> int:
	# Code lines (comments excluded) that are exactly `statement`.
	var count := 0
	for line in text.split("\n"):
		if line.strip_edges() == statement:
			count += 1
	return count


func _code_only(text: String) -> String:
	# Fix09: the EXECUTABLE code of a script for token scans. Every comment
	# (whole-line or trailing, a '#' outside a string literal) and every blank
	# line is dropped, so documentation that merely MENTIONS a banned call
	# (melee_attack.gd: "like any move_and_slide") neither fails nor satisfies
	# a scan. String literals are kept intact (a '#' inside quotes is not a
	# comment), so a banned token in executable code is still found.
	var lines := PackedStringArray()
	for line in text.split("\n"):
		var quote := ""
		var escaped := false
		var cut := -1
		for index in range(line.length()):
			var character := line[index]
			if quote != "":
				if escaped:
					escaped = false
				elif character == "\\":
					escaped = true
				elif character == quote:
					quote = ""
			elif character == "\"" or character == "'":
				quote = character
			elif character == "#":
				cut = index
				break
		var code := line if cut < 0 else line.substr(0, cut)
		if not code.strip_edges().is_empty():
			lines.append(code)
	return "\n".join(lines)


func _test_sources() -> void:
	var enemy := FileAccess.get_file_as_string("res://scripts/enemies/enemy.gd")
	check(_code_lines(enemy, "move_and_slide()") == 1, "enemy.gd keeps ONE move_and_slide (no second movement loop)")
	check(not enemy.contains("register_hit("), "enemy.gd never calls register_hit (only the judge does)")
	check(enemy.contains("_melee_frame") and enemy.contains("Engine.get_physics_frames()"),
		"the attack clock advances at most once per physics frame")
	for path: String in ["res://scripts/enemies/ai/melee_combo.gd", "res://scripts/enemies/ai/attack_phase.gd",
			"res://scripts/presentation/enemy_melee_art.gd", "res://scripts/definitions/melee_attack.gd"]:
		# Fix09: executable code only (comments / blank lines stripped); the
		# banned tokens are unchanged. The file must really have code, so an
		# unreadable / empty file never passes as "pure".
		var text := _code_only(FileAccess.get_file_as_string(path))
		var pure := not text.is_empty() and not text.contains("func _physics_process") and not text.contains("move_and_slide")
		for token in ["get_tree", "GameAudio", "add_child", "get_world_3d", "intersect_", "randf", "randi("]:
			pure = pure and not text.contains(token)
		check(pure, "%s: no tree, world query, autoload, RNG or physics step" % path.get_file())
	var service := FileAccess.get_file_as_string(SERVICE_SCRIPT)
	check(not service.contains("func _physics_process") and not service.contains("register_hit("),
		"the service owns no physics step and never registers a hit itself")
	var combat := FileAccess.get_file_as_string("res://scripts/combat/combat_controller.gd")
	check(combat.contains("func judge_melee_hit") and combat.contains("return _try_contact_hit(source, attack)"),
		"melee candidates reach the ONE existing judge")
	# STEP 7 CHANGED CONTRACT (reports/Changed-Contracts-DE.md, "Koerperkontakt"
	# / "Spielerurteil"): the judge no longer asks infects_on_contact(); every
	# non-melee source must answer current_player_attack() with an explicit
	# frozen profile, and the ONE model decision is RunState.apply_player_hit.
	check(combat.contains("current_player_attack") and combat.contains("\"begin_melee_judgement\", attack"),
		"the judge gates body contacts by the explicit live attack and opens the melee offer through the source's live gate")
	# QA F2: the ledger is marked inside the judge, right after the model
	# accepted and BEFORE the feedback / hit_accepted callbacks (the real
	# callback regression lives in enemy_melee_gameplay.gd, section runner).
	var judge_text := combat.substr(combat.find("func _try_contact_hit"))
	var register_at := judge_text.find("run_state.apply_player_hit(")
	var mark_at := judge_text.find("_close_melee_offer(attack, true)")
	var emit_at := judge_text.find("hit_accepted.emit(result, source)")
	check(register_at > 0 and mark_at > register_at and emit_at > mark_at and judge_text.find("play_sfx") > mark_at,
		"the accepted-hit ledger is marked after the model decision and before any feedback or signal")
	var arena := FileAccess.get_file_as_string("res://scripts/run/arena.gd")
	var physics_at := arena.find("func _physics_process")
	var cures_at := arena.find("cures.collect_touching()", physics_at)
	var poll_at := arena.find("combat.poll_contact_hits()", physics_at)
	check(physics_at >= 0 and cures_at > physics_at and poll_at > cures_at, "Arena: cures are collected BEFORE the poll (cures first)")
	var poll_text := combat.substr(combat.find("func poll_contact_hits"), 600)
	check(poll_text.contains("resolve_enemy_melee()"), "melee resolution lives inside the poll (after the cures)")
	var director := FileAccess.get_file_as_string("res://scripts/director/spawn_director.gd")
	var spawned_at := director.find("enemy_spawned.emit(enemy)")
	var added_at := director.find("_enemies.add_child(enemy)")
	check(spawned_at > 0 and added_at > spawned_at, "every director spawn is announced (track_enemy) BEFORE add_child")
	var bypass := false
	for path: String in ["res://scripts/challenges/cistern_challenge.gd", "res://scripts/timed/timed_event_controller.gd",
			"res://scripts/debug/debug_hooks.gd", "res://scripts/challenges/identity_encounter.gd",
			"res://scripts/challenges/runner_ring_encounter.gd", "res://scripts/boss/boss_director.gd"]:
		var text := FileAccess.get_file_as_string(path)
		bypass = bypass or text.contains("enemy.tscn") or text.contains("ENEMY_SCENE")
	check(not bypass, "Cistern / events / debug / encounters / bosses spawn through SpawnDirector.spawn_definition")
	var phase_text := FileAccess.get_file_as_string("res://scripts/enemies/ai/attack_phase.gd")
	check(phase_text.contains("func configure(") and phase_text.contains("func prime_windup(") and phase_text.contains("func finish(")
		and phase_text.contains("func abort(") and phase_text.contains("func refuse("), "the 4b AttackPhase API is kept")


# --------------------------------------------------------------- fallback --

func _build_sandbox() -> void:
	sandbox = Node3D.new()
	sandbox.name = "EnemyMeleeCoreSandbox"
	root.add_child(sandbox)
	sandbox.global_position = Vector3(6000.0, 0.0, 6000.0)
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
	# A stand-in player body (layer 2, the player layer) without scripts.
	hero = CharacterBody3D.new()
	hero.name = "StandInPlayer"
	hero.collision_layer = 2
	hero.collision_mask = 0
	var hero_shape := CollisionShape3D.new()
	var capsule := CapsuleShape3D.new()
	capsule.radius = 0.45
	capsule.height = 1.8
	hero_shape.shape = capsule
	hero_shape.position = Vector3(0.0, 0.9, 0.0)
	hero.add_child(hero_shape)
	sandbox.add_child(hero)
	hero.position = Vector3.ZERO


func spawn_bare(offset: Vector3, service: Node, path: String = WALKER) -> CharacterBody3D:
	var body := (load(ENEMY_SCENE) as PackedScene).instantiate() as CharacterBody3D
	body.set("definition", load(path))
	body.set("player", hero)
	if service != null:
		body.call("bind_enemy_melee", service)
	sandbox.add_child(body)
	body.global_position = hero.global_position + offset
	return body


func _test_fallback() -> void:
	_build_sandbox()
	await physics_frame
	await physics_frame
	# 1. Never bound: the exact old chase, no attack.
	# STEP 7 CHANGED CONTRACT (reports/Changed-Contracts-DE.md, "Koerperkontakt"):
	# OLD a never-bound actor kept the legacy contact infection; NEW no enemy
	# body ever harms (no live attack, infects_on_contact() false).
	var legacy := spawn_bare(Vector3(4.0, 0.0, 0.0), null)
	for index in range(10):
		await physics_frame
	var to_hero := hero.global_position - legacy.global_position
	to_hero.y = 0.0
	var velocity: Vector3 = legacy.get("velocity")
	var expected := to_hero.normalized() * float(legacy.call("pursuit_speed"))
	check(Vector3(velocity.x, 0.0, velocity.z).distance_to(expected) < 0.01, "never bound: the inherited straight chase")
	check(legacy.get("melee") != null and not bool(legacy.call("uses_melee_attacks")), "the module alone is not the melee path")
	check(not bool(legacy.call("infects_on_contact")) and legacy.call("current_player_attack") == null,
		"never bound: its plain body contact is harmless (no legacy contact fallback)")
	for index in range(120):
		await physics_frame
	check(int(legacy.get("melee_starts")) == 0 and int((legacy.get("melee_phase") as RefCounted).get("phase")) == AttackPhase.READY,
		"never bound, next to the player for 2 s: no attack starts")
	legacy.queue_free()
	# 2. Bound to a service that is FREED later: CLOSED, never the fallback.
	var service_script := load(SERVICE_SCRIPT) as GDScript
	check(service_script != null and service_script.can_instantiate(), "the service script loads at runtime")
	var service: Node = service_script.new()
	sandbox.add_child(service)
	var bound := spawn_bare(Vector3(4.0, 0.0, 0.0), service)
	await physics_frame
	check(bool(bound.call("uses_melee_attacks")) and not bool(bound.call("infects_on_contact")),
		"bound: the migrated path (plain contact never infects)")
	check(int(bound.call("_melee_service_state")) == 2, "a service without a run flow is FROZEN (not live)")
	var phase := bound.get("melee_phase") as RefCounted
	var frozen_spot := bound.global_position
	var frozen_retry := float(phase.get("retry_left"))
	service.free()
	for index in range(30):
		await physics_frame
	check(int(bound.call("_melee_service_state")) == 3, "a freed service is CLOSED, never 'none'")
	check(bool(bound.call("uses_melee_attacks")) and not bool(bound.call("infects_on_contact")),
		"closed: still no contact infection (no fallback)")
	# CHANGED (QA F1): a bound actor whose service is FROZEN or CLOSED takes no
	# voluntary action at all; the old "chase continues" decision is gone.
	var drift := flat_gap(bound.global_position, frozen_spot)
	check(drift < 0.02, "frozen, then freed: no voluntary chase (drift %.3f m)" % drift)
	check(int(bound.get("melee_starts")) == 0 and absf(float(phase.get("retry_left")) - frozen_retry) < 0.000001,
		"closed: no attack ever starts and the spawn-stagger / retry clock stands still")
	# 3. A committed attack is cancelled when the service is seen closed.
	# Fixture priming: the spawn stagger never ran down (no live service).
	phase.call("prime_retry", 0.0)
	phase.call("try_start")
	check(int(phase.get("phase")) == AttackPhase.WINDUP, "a windup primed by the fixture")
	bound.global_position = hero.global_position + Vector3(1.2, 0.0, 0.0)
	await physics_frame
	await physics_frame
	check(int(phase.get("phase")) == AttackPhase.COOLDOWN and int(bound.get("melee_cancels")) == 1,
		"closed: the committed attack is cancelled at once (COOLDOWN), never struck")
	var cooldown_left := float(phase.get("phase_left"))
	for index in range(20):
		await physics_frame
	check(int(phase.get("phase")) == AttackPhase.COOLDOWN and absf(float(phase.get("phase_left")) - cooldown_left) < 0.000001,
		"closed: the cooldown clock stands still too (no clock of a non-live actor runs)")
	bound.queue_free()
	await physics_frame
	# 4. A REAL live service (RunFlow PLAYING) made non-live three ways, with
	# real Runners / Walkers far, idle-near and committed (QA F1).
	for mode: String in ["closed", "paused", "freed"]:
		await _nonlive_far(mode)
		await _nonlive_idle(mode)
		await _nonlive_committed(mode)


# -------------------------------------------- non-live motion (QA F1) --
# Each case: a real EnemyMeleeService set up with a real RunFlow (PLAYING),
# a real bound actor in the sandbox, a LIVE positive control, then the
# service made non-live by close() ("closed"), RunFlow PAUSED WITHOUT a tree
# pause ("paused") or free() ("freed"). Then 60 real physics ticks: no
# voluntary drift, zero horizontal velocity, steering NONE, no clock, no
# start; finally a real knockback must still move the body (the common
# physics keeps running).

func flat_gap(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()


func _open_service() -> Array:
	# [RunFlow, service]. Kept in an untyped Array: a "freed" case must never
	# bind the freed service to a typed variable again.
	var flow := RunFlow.new()
	var service: Node = (load(SERVICE_SCRIPT) as GDScript).new()
	sandbox.add_child(service)
	service.call("setup", flow, hero, Callable())
	return [flow, service]


func _make_nonlive(mode: String, pair: Array) -> void:
	if mode == "closed":
		(pair[1] as Node).call("close")
	elif mode == "paused":
		var flow := pair[0] as RunFlow
		check(flow.request(RunFlow.State.PAUSED) and not flow.is_playing(),
			"paused: the RunFlow really left PLAYING (the tree itself is NOT paused)")
	else:
		(pair[1] as Node).free()


func _dispose(body: Node, pair: Array) -> void:
	if is_instance_valid(body):
		body.queue_free()
	if is_instance_valid(pair[1]):
		(pair[1] as Node).queue_free()
	await physics_frame
	await physics_frame


func _hold_and_push(body: CharacterBody3D, tag: String) -> void:
	var spot := body.global_position
	var still := true
	for index in range(60):
		await physics_frame
		var velocity: Vector3 = body.get("velocity")
		still = still and Vector2(velocity.x, velocity.z).length() < 0.01 and int(body.call("_terrain_kind_now")) == 0
	var drift := flat_gap(body.global_position, spot)
	check(drift < 0.02, "%s: no voluntary drift in 60 real ticks (%.3f m)" % [tag, drift])
	check(still, "%s: zero horizontal velocity and steering NONE on every tick" % tag)
	var before := body.global_position
	body.call("apply_knockback", Vector3(0.0, 0.0, 1.0), 8.0)
	for index in range(8):
		await physics_frame
	var moved := flat_gap(body.global_position, before)
	check(moved > 0.1 and body.global_position.is_finite(),
		"%s: a real knockback still moves the body (%.2f m)" % [tag, moved])


func _nonlive_far(mode: String) -> void:
	var tag := "%s / far READY Runner" % mode
	var pair := _open_service()
	var body := spawn_bare(Vector3(8.0, 0.0, 0.0), pair[1] as Node, RUNNER)
	var phase := body.get("melee_phase") as RefCounted
	for index in range(5):
		await physics_frame
	var live_gap := flat_gap(body.global_position, hero.global_position)
	for index in range(12):
		await physics_frame
	var closer := live_gap - flat_gap(body.global_position, hero.global_position)
	check(closer > 0.3, "%s: LIVE control: the ordinary chase runs (%.2f m closer)" % [tag, closer])
	_make_nonlive(mode, pair)
	await _hold_and_push(body, tag)
	check(int(phase.get("phase")) == AttackPhase.READY and int(body.get("melee_starts")) == 0,
		"%s: nothing started" % tag)
	await _dispose(body, pair)


func _nonlive_idle(mode: String) -> void:
	var tag := "%s / idle near Walker" % mode
	var pair := _open_service()
	var body := spawn_bare(Vector3(1.25, 0.0, 0.0), pair[1] as Node, WALKER)
	var phase := body.get("melee_phase") as RefCounted
	# Fixture priming: a pending retry keeps it idle (READY) next to the player.
	phase.call("prime_retry", 0.8)
	await physics_frame
	await physics_frame
	var live_retry := float(phase.get("retry_left"))
	check(live_retry < 0.8 - 0.001 and int(phase.get("phase")) == AttackPhase.READY,
		"%s: LIVE control: the retry clock runs (%.3f s left)" % [tag, live_retry])
	_make_nonlive(mode, pair)
	await physics_frame
	var frozen_retry := float(phase.get("retry_left"))
	await _hold_and_push(body, tag)
	check(int(phase.get("phase")) == AttackPhase.READY and int(body.get("melee_starts")) == 0
		and absf(float(phase.get("retry_left")) - frozen_retry) < 0.000001,
		"%s: the retry clock stands still and nothing starts" % tag)
	await _dispose(body, pair)


func _nonlive_committed(mode: String) -> void:
	var tag := "%s / committed Walker" % mode
	var pair := _open_service()
	var body := spawn_bare(Vector3(1.25, 0.0, 0.0), pair[1] as Node, WALKER)
	var phase := body.get("melee_phase") as RefCounted
	phase.call("prime_retry", 0.0)
	var started := false
	for index in range(90):
		await physics_frame
		if int(phase.get("phase")) == AttackPhase.WINDUP:
			started = true
			break
	check(started and bool(body.get("_melee_posed")) == (int(phase.get("phase")) == AttackPhase.WINDUP),
		"%s: LIVE control: a real windup started (posed)" % tag)
	if not started:
		await _dispose(body, pair)
		return
	_make_nonlive(mode, pair)
	await physics_frame
	if mode == "paused":
		check(int(phase.get("phase")) == AttackPhase.WINDUP
			and bool((pair[1] as Node).call("holds", body, int((body.get("melee_context") as RefCounted).get("flight_id")))),
			"%s: FROZEN holds the committed windup and its slot" % tag)
		var windup_left := float(phase.get("phase_left"))
		await _hold_and_push(body, tag)
		check(int(phase.get("phase")) == AttackPhase.WINDUP and absf(float(phase.get("phase_left")) - windup_left) < 0.000001,
			"%s: the windup clock stands still (no strike while frozen)" % tag)
	else:
		check(int(phase.get("phase")) == AttackPhase.COOLDOWN and int(body.get("melee_cancels")) == 1
			and not bool(body.get("_melee_posed")), "%s: cancelled at once (COOLDOWN), owned pose restored" % tag)
		var cooldown_left := float(phase.get("phase_left"))
		await _hold_and_push(body, tag)
		check(int(phase.get("phase")) == AttackPhase.COOLDOWN and absf(float(phase.get("phase_left")) - cooldown_left) < 0.000001
			and int(body.get("melee_starts")) == 1, "%s: the cooldown clock stands still, no new attack" % tag)
	await _dispose(body, pair)
