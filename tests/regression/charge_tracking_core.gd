extends SceneTree

# ---------------------------------------------------------------------------
# CHARGE TRACKING CORE (Step 10, docs/ARCHITECTURE.md "Charge tracking"): the
# pure models and static rules, without an arena. Headless.
#
#   defaults   every new data field is DISABLED / zero by default (ChargeAttack,
#              BossAttackPattern, MeleeAttack); unconfigured profiles never
#              turn; the Walker / Runner / Tank and every non-CHARGE boss
#              pattern carry no lunge or tracking (no global homing)
#   sanitize   NaN / INF / negative / non-bool / out-of-range inputs disable or
#              clamp (never a default turn, shove or damage); the lunge is
#              clamped into the strike; tracking without a lunge is refused
#   profiles   the four shipped profiles exactly as approved (window, rate,
#              budget, hp, infection, preserved speed / distance / timings),
#              the derived largest corrections (fan half angles)
#   window     ONLY the window share of each step turns: the total turn equals
#              rate x window time at 30 / 60 / 120 Hz and with a step that
#              crosses the boundary (no delta overshoot); locked afterwards;
#              path progress bounded; invalid steps change nothing
#   cumulative reversals spend budget (left then right = |a| + |b|), the budget
#              is a hard stop, the deadband keeps an on-axis heading
#              bit-identical, a zero target never turns
#   frozen     a running attack ignores later profile edits; end() closes it;
#              a new begin() resets progress and budget
#   geometry   the relative swept contact (start overlap, tunnelling at one
#              long step, a lateral miss, a crossing player, invalid input) and
#              the segment helpers
#   ledger     ChargeImpacts: a repeated begin() of the SAME attack keeps the
#              ledger, a NEW (later) attack clears it, close() refuses
#              everything; a retired id never reopens (Continuation01 F2);
#              declared bounds cover the authored 240 live cap (F1); one
#              step's rays = admissions = candidate slots (Fix02 SAME-STEP
#              COVERAGE); no pending queue, the retired drain pays nothing
#   gates      the frozen charge provenance: enemy-owned source and
#              instigator, PUSH on enemies, DAMAGE only when the charge deals
#              enemy damage, never self, never player credit; Step 9 routes
#              ASSIST / NONE only
#   fan        ChargeFanView's CPU mirror CONTAINS every endpoint and sample of
#              randomly steered tracked paths (Jackal / bosses), rejects points
#              outside the reachable area; the Scarab warning superset
#              (reach + lunge, arc + 2 x turn) contains every sector the
#              tracked lunge can bite from (MeleeArc)
#   retirement ChargeImpacts ATTACK EPOCHS (Continuation01 F2): invalid ids
#              refused; begin/close/begin(same) stays closed; an older id
#              never replaces a newer running ledger; a second retired epoch
#              stays closed; later genuine epochs open fresh (positive
#              controls); drain / sweep of a closed attack refused
#   escalation Step 10 Phase 2 tuning: shipped escalated tracking 50 % /
#              60 deg/s / 30 deg and slam orbit 30 deg/s / 1.5 s (45 deg),
#              script defaults disabled, sanitizing, the derived largest turn
#              (30 vs the normal 18), shared charge / pulse data untouched
#   orbit      HazardOrbit: invalid input refused, exact angle function (30
#              deg/s, 45 deg total, clamped, mirrored direction, 30 / 60 /
#              120 Hz step sums), swept-arc contact positives vs the old
#              static footprint and a one-step tunnelling negative, closest
#              point, registry, OrbitSweepView cover superset / outside cell;
#              Fix08 MISSING-REQUEST RETIREMENT (+13, minimum 14 -> 27): six
#              refused requests block until retired, retire_missing() retires
#              exactly them (requested kept, nothing registered), idempotent,
#              frozen values kept; partial admission retires only the missing
#              two while four LIVE column doubles stay registered / visible /
#              unevicted and keep it unresolved until each ended; a late real
#              column is still tracked; complete six-column control; snapshot
#   flank      Cistern Scarab flanker models: FlankRole values / sanitizing,
#              only the Scarab carries it (4.8 bare speed kept), FlankHeading
#              smoothing / jitter / retain-then-look / abrupt 180 deg turn /
#              invalid input, the tie-break +1 / -1 alternation, the route
#              modes and the lateral waypoint outside bite range on the
#              chosen side
#   coordination (Spread05, user-authorized) FlankHeading SIDE
#              COORDINATION as a pure model, fed through the ONE actor
#              interface it reads (flank_sample) by a plain test double:
#              starting thresholds / sanitizing; an actual side / rear
#              occupant keeps the side it stands on; newcomers take the
#              opposite side of a clear real imbalance (and the reverse after
#              the occupants are gone); a whole batch into a newly empty side
#              balances through immediate reservations; tie-break alternation
#              without imbalance; the 1 s hold; a re-evaluation EXCLUDES the
#              own reservation (exactly one switch where including it would
#              give two); the 0.5 s re-evaluation period; no oscillation over
#              10 s; committed / occupant bodies never re-decided (positive
#              control once uncommitted); pruning of gone / freed / released
#              actors with immediate loads; the 240 bound (refusal, prune to
#              make room, bounded pass); reset; no clock on a zero / invalid
#              delta; stable serials; the actor's own override
#
# Each section prints "SECTION <name> checks=N"; below its minimum it fails
# as "FAIL: SECTION INCOMPLETE". Summary:
# "CHARGE TRACKING CORE checks=N failures=M sections=K/15"; exit 1 on any
# failure or incomplete section.
# Run: <godot_console.exe> --headless --path . --audio-driver Dummy \
#        --script res://tests/regression/charge_tracking_core.gd
# Author: NOT RUN (written without an engine; the coordinator runs it).
# ---------------------------------------------------------------------------

const TRACKING_PATH := "res://scripts/enemies/ai/charge_tracking.gd"
const IMPACTS_PATH := "res://scripts/combat/charge_impacts.gd"
const FAN_PATH := "res://scripts/presentation/charge_fan_view.gd"
const MELEE_ATTACK_PATH := "res://scripts/definitions/melee_attack.gd"
const ENEMY_PATH := "res://scripts/enemies/enemy.gd"
const COMBAT_TEAM_PATH := "res://scripts/combat/combat_team.gd"
const REWARD_PATH := "res://scripts/combat/reward_eligibility.gd"
const JACKAL := "res://data/enemies/jackal.tres"
const SCARAB := "res://data/enemies/scarab.tres"
const WALKER := "res://data/enemies/walker.tres"
const RUNNER := "res://data/enemies/runner.tres"
const TANK := "res://data/enemies/tank.tres"
const ABOMINATION_BOSS := "res://data/bosses/dune_abomination.tres"
const SAINT_BOSS := "res://data/bosses/thirsting_saint.tres"
const PURSUER_BOSS := "res://data/bosses/gravebound_pursuer.tres"
const ESCALATION := "res://data/bosses/dune_abomination_escalation.tres"
const BOSS_PULSE := "res://data/hazards/boss_pulse.tres"
const ORBIT_PATH := "res://scripts/hazards/hazard_orbit.gd"
const ORBIT_VIEW_PATH := "res://scripts/presentation/orbit_sweep_view.gd"
const FLANK_ROLE_PATH := "res://scripts/definitions/flank_role.gd"
const FLANK_HEADING_PATH := "res://scripts/enemies/ai/flank_heading.gd"
const EPS := 0.0001
const SECTION_MINIMUMS := {"defaults": 10, "sanitize": 14, "profiles": 16, "window": 14, "cumulative": 10,
	"frozen": 8, "geometry": 12, "ledger": 11, "gates": 10, "fan": 8, "retirement": 12, "escalation": 10,
	"orbit": 27, "flank": 14, "coordination": 14}

var checks := 0
var failures := 0
var section := ""
var section_counts := {}
var sections_complete := 0
var Tracking: GDScript
var Impacts: GDScript
var Fan: GDScript
var MeleeAttackScript: GDScript
var Team: GDScript
var Reward: GDScript
var Orbit: GDScript
var OrbitView: GDScript
var FlankRole: GDScript
var FlankHeading: GDScript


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


func near(a: float, b: float, tolerance: float = EPS) -> bool:
	return absf(a - b) <= tolerance


func _initialize() -> void:
	run.call_deferred()


func run() -> void:
	# Runtime loads only (see the isolation rules in tests/README.md).
	Tracking = load(TRACKING_PATH) as GDScript
	Impacts = load(IMPACTS_PATH) as GDScript
	Fan = load(FAN_PATH) as GDScript
	MeleeAttackScript = load(MELEE_ATTACK_PATH) as GDScript
	Team = load(COMBAT_TEAM_PATH) as GDScript
	Reward = load(REWARD_PATH) as GDScript
	Orbit = load(ORBIT_PATH) as GDScript
	OrbitView = load(ORBIT_VIEW_PATH) as GDScript
	FlankRole = load(FLANK_ROLE_PATH) as GDScript
	FlankHeading = load(FLANK_HEADING_PATH) as GDScript
	for entry: Array in [["defaults", _test_defaults], ["sanitize", _test_sanitize], ["profiles", _test_profiles],
			["window", _test_window], ["cumulative", _test_cumulative], ["frozen", _test_frozen],
			["geometry", _test_geometry], ["ledger", _test_ledger], ["gates", _test_gates], ["fan", _test_fan],
			["retirement", _test_retirement], ["escalation", _test_escalation], ["orbit", _test_orbit],
			["flank", _test_flank], ["coordination", _test_coordination]]:
		begin_section(String(entry[0]))
		(entry[1] as Callable).call()
		end_section()
	print("CHARGE TRACKING CORE checks=%d failures=%d sections=%d/%d" % [checks, failures, sections_complete,
		SECTION_MINIMUMS.size()])
	quit(0 if failures == 0 and sections_complete == SECTION_MINIMUMS.size() else 1)


# ------------------------------------------------------------- helpers --

func profile(enabled: Variant, fraction: float, rate: float, total: float) -> RefCounted:
	return Tracking.call(&"make_profile", enabled, fraction, rate, total) as RefCounted


func tracker() -> RefCounted:
	return Tracking.new() as RefCounted


func flat(angle_degrees: float) -> Vector3:
	# A flat unit vector at `angle_degrees` from +Z towards +X (the model's
	# rotation sense: Vector3.rotated(Vector3.UP, +a) turns +Z towards +X).
	# Exact at 0 degrees: (0, 0, 1).
	var radians := deg_to_rad(angle_degrees)
	return Vector3(sin(radians), 0.0, cos(radians))


func constant(script: GDScript, name: String) -> Variant:
	return script.get_script_constant_map().get(name)


func heading_angle(direction: Vector3) -> float:
	# Degrees from +Z towards +X.
	return rad_to_deg(atan2(direction.x, direction.z))


func run_steps(model: RefCounted, step_distance: float, steps: int, desired: Vector3) -> void:
	for index in range(steps):
		model.call(&"advance", step_distance, desired)


# ------------------------------------------------------------ defaults --

func _test_defaults() -> void:
	var charge := ChargeAttack.new()
	check(not charge.tracking_enabled and charge.tracking_window_fraction == 0.0 and charge.tracking_turn_rate_degrees == 0.0
		and charge.tracking_max_turn_degrees == 0.0, "ChargeAttack: tracking disabled by default")
	check(charge.enemy_shove_distance == 0.0 and charge.enemy_damage == 0.0, "ChargeAttack: no enemy shove / damage by default")
	var safe := charge.sanitized()
	check(not safe.tracking_enabled and safe.enemy_shove_distance == 0.0 and safe.enemy_damage == 0.0,
		"ChargeAttack.sanitized(): a default copy stays disabled")
	var pattern := BossAttackPattern.new()
	check(not pattern.tracking_enabled and pattern.enemy_damage == 0.0 and pattern.enemy_shove_distance == 0.0,
		"BossAttackPattern: tracking / enemy impact disabled by default")
	var melee: Resource = MeleeAttackScript.new()
	check(float(melee.get(&"lunge_distance")) == 0.0 and not bool(melee.get(&"tracking_enabled"))
		and not bool((melee.call(&"sanitized") as Resource).call(&"has_lunge")), "MeleeAttack: no lunge, no tracking by default")
	var off: RefCounted = profile(false, 0.5, 90.0, 20.0)
	check(not bool(off.get(&"enabled")), "make_profile(false, ...) is disabled")
	var model := tracker()
	model.call(&"begin", 1, flat(0.0), 8.0, 14.0, off)
	run_steps(model, 14.0 / 60.0, 20, flat(90.0))
	check(near(heading_angle(model.get(&"heading")), 0.0, 0.000001) and float(model.get(&"cumulative")) == 0.0
		and bool(model.get(&"locked")), "a disabled profile never turns (no global homing) and starts locked")
	for path: String in [WALKER, RUNNER, TANK]:
		var module: Resource = (load(path) as EnemyDefinition).melee_attack
		var copy: Resource = module.call(&"sanitized")
		check(not bool(copy.call(&"has_lunge")) and not bool(copy.get(&"tracking_enabled")),
			"%s: no lunge, no tracking (unchanged melee)" % path.get_file())
	var others_off := true
	for path: String in [ABOMINATION_BOSS, SAINT_BOSS, PURSUER_BOSS]:
		for entry: BossAttackPattern in (load(path) as BossDefinition).patterns:
			var copy := entry.sanitized()
			if copy.kind != BossAttackPattern.Kind.CHARGE and (copy.tracking_enabled or copy.enemy_damage > 0.0
					or copy.enemy_shove_distance > 0.0):
				others_off = false
	check(others_off, "every non-CHARGE boss pattern (slam, pools, cleave, furrow, ring) carries no tracking / enemy impact")


# ------------------------------------------------------------ sanitize --

func _test_sanitize() -> void:
	check(not bool(profile(1, 0.5, 90.0, 20.0).get(&"enabled")), "a non-bool 'enabled' (1) never opts in")
	check(not bool(profile(true, NAN, 90.0, 20.0).get(&"enabled")) and not bool(profile(true, 0.5, INF, 20.0).get(&"enabled"))
		and not bool(profile(true, 0.5, 90.0, -INF).get(&"enabled")), "non-finite numbers disable the profile")
	check(not bool(profile(true, 0.0, 90.0, 20.0).get(&"enabled")) and not bool(profile(true, 0.5, -5.0, 20.0).get(&"enabled"))
		and not bool(profile(true, 0.5, 90.0, 0.0).get(&"enabled")), "zero / negative numbers disable the profile")
	var wild: RefCounted = profile(true, 7.0, 9000.0, 400.0)
	check(bool(wild.get(&"enabled")) and near(float(wild.get(&"window_fraction")), 1.0)
		and near(rad_to_deg(float(wild.get(&"turn_rate"))), float(constant(Tracking, "HARD_MAX_TURN_RATE_DEGREES")))
		and near(rad_to_deg(float(wild.get(&"max_total"))), float(constant(Tracking, "HARD_MAX_TOTAL_TURN_DEGREES"))),
		"huge numbers clamp to 1 / 360 deg/s / 90 deg")
	var charge := ChargeAttack.new()
	charge.tracking_enabled = true
	charge.tracking_window_fraction = NAN
	charge.tracking_turn_rate_degrees = -3.0
	charge.tracking_max_turn_degrees = INF
	charge.enemy_shove_distance = 50.0
	charge.enemy_shove_seconds = 0.0
	charge.enemy_damage = -INF
	var copy := charge.sanitized()
	check(copy.tracking_window_fraction == 0.0 and copy.tracking_turn_rate_degrees == 0.0 and copy.tracking_max_turn_degrees == 0.0,
		"ChargeAttack: invalid tracking numbers become 0 (the frozen profile is then disabled)")
	var frozen_off: RefCounted = profile(copy.tracking_enabled, copy.tracking_window_fraction, copy.tracking_turn_rate_degrees,
		copy.tracking_max_turn_degrees)
	check(not bool(frozen_off.get(&"enabled")), "... and the profile frozen from it never turns")
	check(near(copy.enemy_shove_distance, ChargeAttack.HARD_MAX_ENEMY_SHOVE)
		and near(copy.enemy_shove_seconds, ChargeAttack.HARD_MIN_ENEMY_SHOVE_SECONDS) and copy.enemy_damage == 0.0,
		"ChargeAttack: shove clamped to 3 m / >= 0.05 s, non-finite damage -> 0")
	var slam := BossAttackPattern.new()
	slam.kind = BossAttackPattern.Kind.SLAM
	slam.tracking_enabled = true
	slam.tracking_window_fraction = 0.5
	slam.tracking_turn_rate_degrees = 90.0
	slam.tracking_max_turn_degrees = 20.0
	slam.enemy_damage = 100.0
	slam.enemy_shove_distance = 1.0
	var slam_copy := slam.sanitized()
	check(not slam_copy.tracking_enabled and slam_copy.enemy_damage == 0.0 and slam_copy.enemy_shove_distance == 0.0,
		"BossAttackPattern: only a CHARGE may track or impact enemies")
	var boss_charge := BossAttackPattern.new()
	boss_charge.enemy_damage = NAN
	boss_charge.enemy_shove_seconds = 9.0
	var boss_copy := boss_charge.sanitized()
	check(boss_copy.enemy_damage == 0.0 and near(boss_copy.enemy_shove_seconds, BossAttackPattern.HARD_MAX_ENEMY_SHOVE_SECONDS),
		"BossAttackPattern: NaN damage -> 0, shove time clamped to 1 s")
	var melee: Resource = MeleeAttackScript.new()
	melee.set(&"active_seconds", 0.1)
	melee.set(&"lunge_distance", 0.7)
	melee.set(&"lunge_seconds", 0.5)
	var melee_copy: Resource = melee.call(&"sanitized")
	check(near(float(melee_copy.get(&"lunge_seconds")), 0.1) and near(float(melee_copy.get(&"lunge_distance")), 0.7),
		"MeleeAttack: a lunge longer than the strike is clamped INTO the strike")
	melee.set(&"lunge_seconds", 0.0)
	melee.set(&"tracking_enabled", true)
	var no_time: Resource = melee.call(&"sanitized")
	check(not bool(no_time.call(&"has_lunge")) and float(no_time.get(&"lunge_distance")) == 0.0
		and not bool(no_time.get(&"tracking_enabled")), "MeleeAttack: a lunge without duration is no lunge; tracking refused without it")
	melee.set(&"lunge_seconds", 0.1)
	melee.set(&"lunge_distance", INF)
	var inf_lunge: Resource = melee.call(&"sanitized")
	check(not bool(inf_lunge.call(&"has_lunge")), "MeleeAttack: a non-finite lunge distance disables the lunge")
	melee.set(&"lunge_distance", 40.0)
	var long_lunge: Resource = melee.call(&"sanitized")
	check(near(float(long_lunge.get(&"lunge_distance")), 2.0), "MeleeAttack: the lunge is bounded by HARD_MAX_LUNGE_DISTANCE (2 m)")
	var shared := load(SCARAB) as EnemyDefinition
	var before := float((shared.melee_attack as Resource).get(&"lunge_distance"))
	var private_copy: Resource = (shared.melee_attack as Resource).call(&"sanitized")
	private_copy.set(&"lunge_distance", 1.5)
	check(near(float((shared.melee_attack as Resource).get(&"lunge_distance")), before),
		"sanitized() returns a PRIVATE copy: the shared Scarab resource is never written")


# ------------------------------------------------------------ profiles --

func _test_profiles() -> void:
	var jackal := (load(JACKAL) as EnemyDefinition).charge_attack.sanitized()
	check(jackal.tracking_enabled and near(jackal.tracking_window_fraction, 1.0 / 3.0, 0.00001)
		and near(jackal.tracking_turn_rate_degrees, 75.0) and near(jackal.tracking_max_turn_degrees, 20.0),
		"Jackal: first third, 75 deg/s, 20 deg cumulative")
	check(near(jackal.charge_speed, 14.0) and near(jackal.charge_distance, 8.0) and near(jackal.telegraph_seconds, 0.7)
		and near(jackal.recover_seconds, 0.9) and near(jackal.cooldown_seconds, 2.6) and near(jackal.stagger_knockback, 2.5),
		"Jackal: speed 14 m/s, distance 8, telegraph 0.7, recovery 0.9, cooldown 2.6, stagger 2.5 preserved")
	check(near(jackal.hp_damage, 25.0) and not jackal.infects and jackal.attack_key == &"jackal_charge",
		"Jackal: 25 HP, no infection, key jackal_charge")
	check(near(jackal.enemy_shove_distance, 0.8) and near(jackal.enemy_shove_seconds, 0.2) and jackal.enemy_damage == 0.0,
		"Jackal: ONE 0.8 m / 0.2 s enemy shove, ZERO enemy damage")
	var abomination := _charge_pattern(ABOMINATION_BOSS)
	check(abomination != null and abomination.tracking_enabled and near(abomination.tracking_window_fraction, 0.35)
		and near(abomination.tracking_turn_rate_degrees, 45.0) and near(abomination.tracking_max_turn_degrees, 18.0),
		"Burrowing Charge: first 35 %, 45 deg/s, 18 deg")
	check(abomination != null and near(abomination.charge_speed, 11.0) and near(abomination.charge_distance, 13.0)
		and near(abomination.recovery_seconds, 1.3) and near(abomination.cooldown_seconds, 2.2)
		and near(abomination.hp_damage, 40.0) and not abomination.infects, "Burrowing Charge: speed / distance / timings / 40 HP preserved")
	check(abomination != null and near(abomination.enemy_damage, 100.0) and near(abomination.enemy_shove_distance, 1.2)
		and near(abomination.enemy_shove_seconds, 0.25), "Burrowing Charge: 100 enemy HP + 1.2 m / 0.25 s shove")
	var saint := _charge_pattern(SAINT_BOSS)
	check(saint != null and saint.tracking_enabled and near(saint.tracking_window_fraction, 0.25)
		and near(saint.tracking_turn_rate_degrees, 90.0) and near(saint.tracking_max_turn_degrees, 22.0),
		"Mirror Lunge: first 25 %, 90 deg/s, 22 deg")
	check(saint != null and near(saint.charge_distance, 11.0) and near(saint.telegraph_seconds, 0.9)
		and near(saint.reflection_seconds, 0.6) and near(saint.hp_damage, 40.0) and not saint.infects
		and near(saint.enemy_damage, 100.0) and near(saint.enemy_shove_distance, 1.2),
		"Mirror Lunge: distance / tell / reflection / 40 HP preserved; 100 enemy HP + 1.2 m shove")
	var scarab: Resource = ((load(SCARAB) as EnemyDefinition).melee_attack as Resource).call(&"sanitized")
	check(near(float(scarab.get(&"windup_seconds")), 0.35) and near(float(scarab.get(&"recovery_seconds")), 0.4)
		and near(float(scarab.get(&"active_seconds")), 0.16), "Scarab: windup 0.35 and recovery 0.40 unchanged, strike 0.16 s")
	var windows: PackedVector2Array = scarab.get(&"hit_windows")
	check(windows.size() == 1 and near(windows[0].x, 0.06) and near(windows[0].y, 0.16),
		"Scarab: ONE hit window, only the final 0.10 s of the strike (0.06..0.16)")
	check(near(float(scarab.get(&"lunge_distance")), 0.7) and near(float(scarab.get(&"lunge_seconds")), 0.16)
		and bool(scarab.get(&"tracking_enabled")) and near(float(scarab.get(&"tracking_window_fraction")), 0.5)
		and near(float(scarab.get(&"tracking_turn_rate_degrees")), 120.0) and near(float(scarab.get(&"tracking_max_turn_degrees")), 10.0),
		"Scarab: 0.7 m over 0.16 s, first half tracked at 120 deg/s, 10 deg")
	check(near(float(scarab.get(&"hp_damage")), 10.0) and not bool(scarab.get(&"infects")) and near(float(scarab.get(&"reach")), 0.95)
		and near(float(scarab.get(&"start_margin")), 0.2), "Scarab: 10 HP, no infection; reach and start margin (start distance) unchanged")
	var jackal_turn := rad_to_deg(float(Tracking.call(&"max_possible_turn", _profile_of_charge(jackal), 8.0, 14.0)))
	check(near(jackal_turn, 75.0 * (8.0 / 3.0) / 14.0, 0.01), "Jackal: largest possible correction %.2f deg (rate-bound)" % jackal_turn)
	var boss_turn := rad_to_deg(float(Tracking.call(&"max_possible_turn", _profile_of_pattern(abomination), 13.0, 11.0)))
	var saint_turn := rad_to_deg(float(Tracking.call(&"max_possible_turn", _profile_of_pattern(saint), 11.0, 11.0)))
	check(near(boss_turn, 18.0, 0.001) and near(saint_turn, 22.0, 0.001),
		"bosses: budget-bound largest corrections (Abomination %.2f, Saint %.2f deg)" % [boss_turn, saint_turn])
	var scarab_profile: RefCounted = profile(true, 0.5, 120.0, 10.0)
	var scarab_turn := rad_to_deg(float(Tracking.call(&"max_possible_turn", scarab_profile, 0.7, 0.7 / 0.16)))
	check(near(scarab_turn, 9.6, 0.001), "Scarab: largest correction %.2f deg (120 deg/s x 0.08 s)" % scarab_turn)


func _charge_pattern(path: String) -> BossAttackPattern:
	for entry: BossAttackPattern in (load(path) as BossDefinition).patterns:
		if entry.kind == BossAttackPattern.Kind.CHARGE:
			return entry.sanitized()
	return null


func _profile_of_charge(charge: ChargeAttack) -> RefCounted:
	return profile(charge.tracking_enabled, charge.tracking_window_fraction, charge.tracking_turn_rate_degrees,
		charge.tracking_max_turn_degrees)


func _profile_of_pattern(pattern: BossAttackPattern) -> RefCounted:
	if pattern == null:
		return null
	return profile(pattern.tracking_enabled, pattern.tracking_window_fraction, pattern.tracking_turn_rate_degrees,
		pattern.tracking_max_turn_degrees)


# -------------------------------------------------------------- window --

func _test_window() -> void:
	# Jackal numbers with a generous budget, target at 90 degrees: every
	# window step is rate-bound, so the total turn must equal rate x window time.
	var rate := 75.0
	var length := 8.0
	var speed := 14.0
	var expected := rate * (length / 3.0) / speed
	for hz: int in [30, 60, 120]:
		var model := tracker()
		model.call(&"begin", hz, flat(0.0), length, speed, profile(true, 1.0 / 3.0, rate, 89.0))
		var step := speed / float(hz)
		var steps := 0
		while float(model.get(&"travelled")) < length - 0.000001 and steps < 1000:
			model.call(&"advance", step, flat(90.0))
			steps += 1
		var turned := heading_angle(model.get(&"heading"))
		check(near(turned, expected, 0.001), "%d Hz: total turn %.4f deg == rate x window time %.4f deg" % [hz, turned, expected])
		check(near(float(model.get(&"travelled")), length, 0.000001) and bool(model.get(&"locked")),
			"%d Hz: progress bounded by the path, locked after the window" % hz)
	# A single step that crosses the boundary turns for its inside share only.
	var crossing := tracker()
	crossing.call(&"begin", 7, flat(0.0), 10.0, 10.0, profile(true, 0.25, 100.0, 89.0))
	crossing.call(&"advance", 2.0, flat(90.0))
	var applied := rad_to_deg(float(crossing.call(&"advance", 1.0, flat(90.0))))
	check(near(applied, 100.0 * 0.5 / 10.0, 0.0001) and int(crossing.get(&"boundary_steps")) == 1,
		"a step crossing the boundary (2..3 m of a 2.5 m window) turns only for 0.5 m: %.4f deg" % applied)
	var after := rad_to_deg(float(crossing.call(&"advance", 1.0, flat(90.0))))
	check(after == 0.0 and bool(crossing.get(&"locked")) and not bool(crossing.call(&"correction_permitted")),
		"after the window the heading is LOCKED (no further turn)")
	# One huge step (a long hitch) never turns more than the window time allows.
	var hitch := tracker()
	hitch.call(&"begin", 8, flat(0.0), 10.0, 10.0, profile(true, 0.25, 100.0, 89.0))
	var hitch_turn := rad_to_deg(float(hitch.call(&"advance", 50.0, flat(90.0))))
	check(near(hitch_turn, 25.0, 0.0001) and near(float(hitch.get(&"travelled")), 10.0),
		"one 5 s step: turn = rate x window time (25 deg), progress clamped to the 10 m path")
	check(near(float(Tracking.call(&"window_overlap", 1.0, 3.0, 2.0)), 1.0) and float(Tracking.call(&"window_overlap", 3.0, 4.0, 2.0)) == 0.0
		and float(Tracking.call(&"window_overlap", 2.0, 1.0, 5.0)) == 0.0 and float(Tracking.call(&"window_overlap", NAN, 1.0, 2.0)) == 0.0,
		"window_overlap: partial / outside / reversed / invalid spans")
	var invalid := tracker()
	invalid.call(&"begin", 9, flat(0.0), 10.0, 10.0, profile(true, 0.5, 100.0, 30.0))
	for bad: float in [0.0, -1.0, NAN, INF]:
		invalid.call(&"advance", bad, flat(90.0))
	check(float(invalid.get(&"travelled")) == 0.0 or near(float(invalid.get(&"travelled")), 0.0),
		"zero / negative / NaN steps never advance the progress")
	check(heading_angle(invalid.get(&"heading")) == 0.0 and float(invalid.get(&"cumulative")) == 0.0,
		"... and never turn")
	var remaining := tracker()
	remaining.call(&"begin", 10, flat(0.0), 10.0, 10.0, profile(true, 0.5, 20.0, 30.0))
	var full := rad_to_deg(float(remaining.call(&"remaining_turn_possible")))
	remaining.call(&"advance", 2.0, flat(0.0))
	var later := rad_to_deg(float(remaining.call(&"remaining_turn_possible")))
	check(near(full, 10.0, 0.0001) and near(later, 6.0, 0.0001),
		"remaining_turn_possible shrinks with the window time left (10 -> 6 deg)")
	check(near(float(remaining.call(&"remaining_path")), 8.0), "remaining_path = path - progress")


# ---------------------------------------------------------- cumulative --

func _test_cumulative() -> void:
	# Budget 10 deg, rate 600 deg/s: a 0.2 m step at 10 m/s may turn 12 deg,
	# so only the cumulative budget limits; the target flips left / right.
	var model := tracker()
	model.call(&"begin", 1, flat(0.0), 10.0, 10.0, profile(true, 1.0, 600.0, 10.0))
	var first := rad_to_deg(float(model.call(&"advance", 0.2, flat(3.0))))
	var second := rad_to_deg(float(model.call(&"advance", 0.2, flat(-3.0))))
	check(near(first, 3.0, 0.0001) and near(second, -6.0, 0.0001), "a reversal is applied (3 deg left, then 6 deg right)")
	check(near(rad_to_deg(float(model.get(&"cumulative"))), 9.0, 0.0001) and near(rad_to_deg(float(model.get(&"signed_total"))), -3.0, 0.0001),
		"the budget counts |3| + |6| = 9 deg although the net turn is only -3 deg")
	var third := rad_to_deg(float(model.call(&"advance", 0.2, flat(60.0))))
	check(near(third, 1.0, 0.0001) and int(model.get(&"budget_limited_steps")) >= 1, "only the remaining 1 deg is granted")
	var fourth := rad_to_deg(float(model.call(&"advance", 0.2, flat(-60.0))))
	check(fourth == 0.0 and near(rad_to_deg(float(model.get(&"cumulative"))), 10.0, 0.0001),
		"the cumulative budget is a hard stop (no reversal after exhaustion)")
	check(not bool(model.call(&"correction_permitted")), "an exhausted budget permits no further correction (the fan ends)")
	var axis := tracker()
	var start := flat(37.0)
	axis.call(&"begin", 2, start, 10.0, 10.0, profile(true, 1.0, 90.0, 20.0))
	run_steps(axis, 0.1, 30, start * 4.0)
	check(axis.get(&"heading") == start.normalized() and float(axis.get(&"cumulative")) == 0.0,
		"an on-axis target keeps the heading bit-identical (deadband, no budget spent)")
	var tiny := tracker()
	tiny.call(&"begin", 3, flat(0.0), 10.0, 10.0, profile(true, 1.0, 90.0, 20.0))
	tiny.call(&"advance", 0.1, flat(0.000001))
	check(float(tiny.get(&"cumulative")) == 0.0, "a numerically zero correction (1e-6 deg) is ignored")
	var none := tracker()
	none.call(&"begin", 4, flat(0.0), 10.0, 10.0, profile(true, 1.0, 90.0, 20.0))
	none.call(&"advance", 0.5, Vector3.ZERO)
	none.call(&"advance", 0.5, Vector3(NAN, 0.0, 1.0))
	check(float(none.get(&"cumulative")) == 0.0 and heading_angle(none.get(&"heading")) == 0.0,
		"a zero or invalid target direction never turns")
	var behind := tracker()
	behind.call(&"begin", 5, flat(0.0), 10.0, 10.0, profile(true, 1.0, 50.0, 20.0))
	var turn := rad_to_deg(float(behind.call(&"advance", 1.0, flat(179.0))))
	check(near(turn, 5.0, 0.0001), "a target behind is still rate-bound (5 deg for 0.1 s at 50 deg/s)")
	var sense := float(Tracking.call(&"signed_turn", flat(0.0), flat(30.0)))
	check(near(rad_to_deg(sense), 30.0, 0.0001) and flat(0.0).rotated(Vector3.UP, sense).is_equal_approx(flat(30.0)),
		"signed_turn uses exactly the rotation sense the heading is turned with")


# -------------------------------------------------------------- frozen --

func _test_frozen() -> void:
	var source: RefCounted = profile(true, 0.5, 40.0, 20.0)
	var model := tracker()
	model.call(&"begin", 1, flat(0.0), 10.0, 10.0, source)
	source.set(&"turn_rate", deg_to_rad(360.0))
	source.set(&"max_total", deg_to_rad(90.0))
	source.set(&"window_fraction", 1.0)
	var turn := rad_to_deg(float(model.call(&"advance", 1.0, flat(90.0))))
	check(near(turn, 4.0, 0.0001), "a running attack keeps its FROZEN rate (4 deg for 0.1 s at 40 deg/s)")
	check(near(float(model.get(&"window_length")), 5.0) and near(rad_to_deg(float(model.get(&"max_total"))), 20.0),
		"window and budget stay frozen")
	model.call(&"end")
	var ignored := rad_to_deg(float(model.call(&"advance", 1.0, flat(90.0))))
	check(ignored == 0.0 and int(model.get(&"ignored_after_end")) == 1 and not bool(model.get(&"active")),
		"end() closes the attack: further steps change nothing")
	model.call(&"begin", 2, flat(10.0), 6.0, 12.0, profile(true, 0.5, 30.0, 5.0))
	check(float(model.get(&"travelled")) == 0.0 and float(model.get(&"cumulative")) == 0.0 and int(model.get(&"attack_id")) == 2
		and near(heading_angle(model.get(&"heading")), 10.0, 0.0001), "a NEW begin() resets progress and budget")
	check(near(float(model.get(&"window_length")), 3.0) and near(float(model.get(&"speed")), 12.0),
		"the new attack freezes its own path and speed")
	var zero_path := tracker()
	zero_path.call(&"begin", 3, flat(0.0), 0.0, 10.0, profile(true, 0.5, 30.0, 5.0))
	check(not bool(zero_path.get(&"enabled")) and bool(zero_path.get(&"locked")), "a zero-length path never tracks")
	var zero_speed := tracker()
	zero_speed.call(&"begin", 4, flat(0.0), 5.0, 0.0, profile(true, 0.5, 30.0, 5.0))
	check(not bool(zero_speed.get(&"enabled")), "a zero speed never tracks (no division, no turn)")
	var charge := (load(JACKAL) as EnemyDefinition).charge_attack
	var copy := charge.sanitized()
	copy.tracking_turn_rate_degrees = 300.0
	check(near(charge.sanitized().tracking_turn_rate_degrees, 75.0), "editing a sanitized copy never touches the shared Jackal data")


# ------------------------------------------------------------ geometry --

func _test_geometry() -> void:
	var sweep := func(a0: Vector3, a1: Vector3, p0: Vector3, p1: Vector3, reach: float) -> float:
		return float(Impacts.call(&"relative_sweep", a0, a1, p0, p1, reach))
	check(float(sweep.call(Vector3.ZERO, Vector3(1, 0, 0), Vector3(0.3, 0, 0), Vector3(0.3, 0, 0), 0.5)) == 0.0,
		"a player already within reach at the step start: t = 0")
	var tunnel := float(sweep.call(Vector3(-3, 0, 0), Vector3(3, 0, 0), Vector3.ZERO, Vector3.ZERO, 0.5))
	check(near(tunnel, 2.5 / 6.0, 0.0001), "one 6 m step through the player is caught at t = %.4f (no tunnelling)" % tunnel)
	check(float(sweep.call(Vector3(-3, 0, 0), Vector3(3, 0, 0), Vector3(0, 0, 0.6), Vector3(0, 0, 0.6), 0.5)) < 0.0,
		"a player 0.6 m beside the swept path (reach 0.5) is missed")
	var crossing := float(sweep.call(Vector3(0, 0, -1), Vector3(0, 0, 1), Vector3(-2, 0, 0), Vector3(2, 0, 0), 0.4))
	check(crossing >= 0.0 and crossing <= 0.5, "a player crossing the path in the same step is met (relative motion), t = %.3f" % crossing)
	var parallel := float(sweep.call(Vector3(0, 0, 0), Vector3(0, 0, 2), Vector3(1, 0, 0), Vector3(1, 0, 2), 0.5))
	check(parallel < 0.0, "moving side by side at 1 m never touches (relative motion is zero)")
	check(float(sweep.call(Vector3(NAN, 0, 0), Vector3.ZERO, Vector3.ZERO, Vector3.ZERO, 0.5)) < 0.0
		and float(sweep.call(Vector3.ZERO, Vector3.ZERO, Vector3(5, 0, 0), Vector3(5, 0, 0), -1.0)) < 0.0,
		"invalid input never reports a contact")
	var late := float(sweep.call(Vector3(-1, 0, 0), Vector3(0, 0, 0), Vector3.ZERO, Vector3.ZERO, 0.5))
	check(near(late, 0.5, 0.0001), "the contact time is the FIRST touch (t = 0.5)")
	check(float(sweep.call(Vector3(-1, 0, 0), Vector3(0, 0, 0), Vector3(0.5, 0, 0), Vector3(0.5, 0, 0), 0.5)) >= 0.0
		and float(sweep.call(Vector3(-1, 0, 0), Vector3(0, 0, 0), Vector3(0.5001, 0, 0), Vector3(0.5001, 0, 0), 0.5)) < 0.0,
		"inclusive boundary: exactly at reach touches, 0.1 mm beyond does not")
	check(float(sweep.call(Vector3(0, 0, 0), Vector3(0, 0, 0), Vector3(0, 0, 3), Vector3(0, 0, 3), 0.5)) < 0.0,
		"no motion and out of reach: no contact")
	check(near(float(Impacts.call(&"segment_distance", Vector3(1, 0, 1), Vector3.ZERO, Vector3(0, 0, 2))), 1.0)
		and near(float(Impacts.call(&"segment_distance", Vector3(0, 0, 4), Vector3.ZERO, Vector3(0, 0, 2))), 2.0),
		"segment_distance: perpendicular and past the end")
	check(near(float(Impacts.call(&"segment_t", Vector3(5, 0, 1), Vector3.ZERO, Vector3(0, 0, 2))), 0.5)
		and float(Impacts.call(&"segment_t", Vector3(0, 0, -3), Vector3.ZERO, Vector3(0, 0, 2))) == 0.0,
		"segment_t: clamped parameter of the closest point")
	# A curved path is a chain of per-step segments: a point beside the old
	# straight chord but ON the actual arc is touched; a point on the chord but
	# away from the arc is not.
	# A circular arc (radius 8 m, 60 deg in 10 steps): its sagitta is
	# 8 x (1 - cos 30 deg) = 1.07 m, far beyond the 0.3 m reach.
	var arc_points: Array[Vector3] = []
	for index in range(11):
		var angle := deg_to_rad(60.0 * float(index) / 10.0)
		arc_points.append(Vector3(8.0 * (1.0 - cos(angle)), 0.0, 8.0 * sin(angle)))
	var on_arc := arc_points[5] + Vector3(0.1, 0, 0)
	var on_chord := arc_points[0].lerp(arc_points[10], 0.5)
	var arc_hit := false
	var chord_hit := false
	for index in range(10):
		if float(sweep.call(arc_points[index], arc_points[index + 1], on_arc, on_arc, 0.3)) >= 0.0:
			arc_hit = true
		if float(sweep.call(arc_points[index], arc_points[index + 1], on_chord, on_chord, 0.3)) >= 0.0:
			chord_hit = true
	check(arc_hit and not chord_hit, "chained step segments follow the ACTUAL curve, never the straight chord")


# -------------------------------------------------------------- ledger --

func _test_ledger() -> void:
	var impacts: RefCounted = Impacts.new()
	check(not bool(impacts.get(&"open")) and int(impacts.call(&"ledger_size")) == 0, "a new helper is closed and empty")
	impacts.call(&"begin", 11)
	var ledger: Dictionary = impacts.get(&"_ledger")
	ledger[1001] = true
	ledger[1002] = true
	impacts.call(&"begin", 11)
	check(int(impacts.call(&"ledger_size")) == 2 and bool(impacts.call(&"has_hit", 1001)) and int(impacts.get(&"begin_repeats")) == 1,
		"a repeated begin() of the SAME attack never resets its dedupe ledger")
	impacts.call(&"close")
	var refused: Array = impacts.call(&"sweep_enemies", null, null, Vector3.ZERO, Vector3.ONE, 0.5)
	check(refused.is_empty() and int(impacts.get(&"closed_refusals")) == 1, "a closed attack admits nothing (no stale step)")
	# CHANGED CONTRACT (Continuation01 F2, documented in Changed-Contracts-DE):
	# the initial candidate reopened a retired id here; a retired epoch now
	# stays closed and only a LATER id opens a new attack.
	impacts.call(&"begin", 11)
	check(not bool(impacts.get(&"open")) and int(impacts.get(&"stale_begins")) == 1 and int(impacts.call(&"ledger_size")) == 2,
		"after close(), a begin() of the SAME retired id stays closed (nothing erased, nothing reopened)")
	impacts.call(&"begin", 12)
	check(bool(impacts.get(&"open")) and int(impacts.get(&"attack_id")) == 12 and int(impacts.call(&"ledger_size")) == 0,
		"the next LATER id is a new attack (fresh ledger)")
	(impacts.get(&"_ledger") as Dictionary)[1003] = true
	impacts.call(&"begin", 13)
	check(not bool(impacts.call(&"has_hit", 1003)) and int(impacts.get(&"attacks_begun")) == 3,
		"a NEW attack id starts a fresh ledger")
	var empty_space: Array = impacts.call(&"sweep_enemies", null, null, Vector3.ZERO, Vector3.ONE, 0.5)
	check(empty_space.is_empty(), "no physics space / owner: nothing selected, nothing recorded")
	# CHANGED BOUNDS (Continuation01 F1, Fix02 F1): the ledger and one step's
	# candidate slots cover the authored 240 live cap; SAME-STEP COVERAGE: one
	# step's ray and admission budgets equal its candidate slots (one ray per
	# candidate), so every candidate is judged in the step that swept it.
	var live_cap := int(constant(Impacts, "COVERED_LIVE_CAP"))
	check(live_cap == 240 and int(constant(Impacts, "MAX_LEDGER")) >= live_cap,
		"declared bounds: ledger >= the authored 240 live cap (no silent per-charge cap)")
	var slots := int(constant(Impacts, "MAX_RESULTS_PER_PAGE")) * int(constant(Impacts, "MAX_PAGES_PER_STEP"))
	var step_rays := int(constant(Impacts, "MAX_SIGHT_RAYS_PER_STEP"))
	var step_admits := int(constant(Impacts, "MAX_TARGETS_PER_STEP"))
	check(slots >= live_cap and slots <= 256 and int(constant(Impacts, "MAX_CANDIDATES_PER_STEP")) == slots
		and step_rays == slots and step_admits == slots,
		"per attacker step: %d candidate slots (>= 240, <= 256) = %d rays = %d admissions (finite, judged in-step)"
		% [slots, step_rays, step_admits])
	check(constant(Impacts, "MAX_PENDING") == null and int(impacts.call(&"pending_size")) == 0,
		"NEGATIVE: no cross-step pending queue exists (retired; pending_size() is always 0)")
	var drain_open: Array = impacts.call(&"drain_pending", null, null)
	check(drain_open.is_empty() and int(impacts.get(&"retired_drain_calls")) == 1 and int(impacts.call(&"ledger_size")) == 0
		and int(impacts.get(&"accepted_total")) == 0,
		"NEGATIVE: the retired natural-end drain of an OPEN attack pays nothing and ledgers nothing")
	check(int(Impacts.call(&"eligible_target", null, 1, 0.0)) == 1, "a missing target is never eligible")


# --------------------------------------------------------------- gates --

func _test_gates() -> void:
	var EnemyScript := load(ENEMY_PATH) as GDScript
	var owner: Node = EnemyScript.new()
	var other: Node = EnemyScript.new()
	var player_id := 424242
	var push := int(Team.get(&"EFFECT_PUSH"))
	var damage := int(Team.get(&"EFFECT_DAMAGE"))
	var enemy_team := int(Team.get(&"ENEMY"))
	var player_team := int(Team.get(&"PLAYER"))
	var shove_only: RefCounted = owner.call(&"make_charge_provenance", &"jackal_charge", 3, false)
	var damaging: RefCounted = owner.call(&"make_charge_provenance", &"abomination_burrowing_charge", 4, true)
	check(bool(shove_only.call(&"permits", enemy_team, other.get_instance_id(), push))
		and not bool(shove_only.call(&"permits", enemy_team, other.get_instance_id(), damage)),
		"Jackal provenance: PUSH on another enemy, NO enemy damage")
	check(bool(damaging.call(&"permits", enemy_team, other.get_instance_id(), damage))
		and bool(damaging.call(&"permits", enemy_team, other.get_instance_id(), push)), "boss provenance: DAMAGE and PUSH on another enemy")
	check(not bool(damaging.call(&"permits", enemy_team, owner.get_instance_id(), damage))
		and not bool(damaging.call(&"permits", enemy_team, owner.get_instance_id(), push)), "never the charger itself")
	check(bool(damaging.call(&"permits", player_team, player_id, damage)) and not bool(damaging.call(&"permits", player_team, player_id, push)),
		"the player: DAMAGE (through the judge) but never a shove")
	check(int(damaging.get(&"source_team")) == enemy_team and int(damaging.get(&"source_id")) == owner.get_instance_id()
		and int(damaging.get(&"instigator_team")) == enemy_team and int(damaging.get(&"instigator_id")) == owner.get_instance_id(),
		"source AND reward instigator are the charging enemy")
	check(not bool(damaging.call(&"is_player_instigated")) and not bool(damaging.call(&"is_player_source"))
		and not bool(damaging.get(&"legacy_bridge")), "never player credit, never the legacy bridge")
	check(StringName(damaging.get(&"attack_key")) == &"abomination_burrowing_charge" and int(damaging.get(&"damage_kind")) == 0
		and int(damaging.get(&"generation")) == 0, "stable attack key, DamageSource.NONE, generation 0")
	check(StringName(Reward.call(&"pipeline_route", damaging, false)) == &"none"
		and StringName(Reward.call(&"pipeline_route", damaging, true)) == &"assist",
		"Step 9 routes: pure enemy kill NONE, with a frozen player assist ASSIST")
	check(StringName(Reward.call(&"pipeline_route", damaging, true)) != &"causal" and StringName(Reward.call(&"pipeline_route", damaging, true)) != &"legacy",
		"a charge kill is never CAUSAL and never the legacy (player) pipeline")
	var writes_before := int(damaging.get(&"writes_refused"))
	damaging.set(&"instigator_team", player_team)
	check(int(damaging.get(&"instigator_team")) == enemy_team and int(damaging.get(&"writes_refused")) == writes_before + 1,
		"the provenance is frozen (a write is refused and counted)")
	owner.free()
	other.free()


# ----------------------------------------------------------------- fan --

func _test_fan() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 1010
	# [fraction, rate deg/s, budget deg, path m, speed m/s, half width m]
	var cases := [["Jackal", 1.0 / 3.0, 75.0, 20.0, 8.0, 14.0, 0.5], ["Abomination", 0.35, 45.0, 18.0, 13.0, 11.0, 1.6],
		["Saint", 0.25, 90.0, 22.0, 11.0, 11.0, 1.4]]
	for entry: Array in cases:
		var tracked_profile: RefCounted = profile(true, float(entry[1]), float(entry[2]), float(entry[3]))
		var path := float(entry[4])
		var speed := float(entry[5])
		var half_width := float(entry[6])
		var angle := float(Tracking.call(&"max_possible_turn", tracked_profile, path, speed))
		var contained := true
		var samples := 0
		for trial in range(40):
			var model := tracker()
			model.call(&"begin", trial, flat(0.0), path, speed, tracked_profile)
			var position := Vector3.ZERO
			var step := speed / 60.0
			var target := flat(rng.randf_range(-120.0, 120.0)) * 10.0
			while float(model.get(&"travelled")) < path - 0.000001:
				if rng.randf() < 0.1:
					target = flat(rng.randf_range(-120.0, 120.0)) * 10.0
				var before := float(model.get(&"travelled"))
				model.call(&"advance", step, target - position)
				position += (model.get(&"heading") as Vector3) * (float(model.get(&"travelled")) - before)
				var q: Vector2 = Fan.call(&"to_fan_space", Vector3.ZERO, flat(0.0), position)
				samples += 1
				# The body centre and every point of its hurt width must lie in
				# drawn cells (sample the width's two side points too).
				var side := Vector2(half_width * 0.999, 0.0)
				for probe: Vector2 in [q, q + side, q - side]:
					if not bool(Fan.call(&"point_covered", probe, angle, half_width, path)):
						contained = false
		check(contained and samples > 100, "%s: the fan CONTAINS every sampled body point of 40 randomly steered paths (%d samples)"
			% [String(entry[0]), samples])
		var outside := Vector2(sin(angle + deg_to_rad(15.0)), cos(angle + deg_to_rad(15.0))) * path * 0.8
		outside.x += half_width + 0.3
		check(not bool(Fan.call(&"point_covered", outside, angle, half_width, path)),
			"%s: a point 15 deg beyond the reachable turn (and wider than the lane) is NOT drawn" % String(entry[0]))
	var extent: Vector2 = Fan.call(&"half_extent", deg_to_rad(20.0), 0.5, 8.0)
	check(extent.x >= 0.5 + 8.0 * sin(deg_to_rad(20.0)) and extent.y >= 4.0 + 0.5,
		"the plane extent holds the whole fan (across %.2f, along %.2f)" % [extent.x, extent.y])
	# Scarab warning superset: sector(reach + d, arc + 2 x turn) from the start
	# contains every point any tracked lunge outcome can bite (MeleeArc).
	var reach := 0.95
	var arc := 55.0
	var lunge := 0.7
	var turn := 9.6
	var bonus := 0.45
	var superset_ok := true
	var bites := 0
	for trial in range(400):
		var phi := rng.randf_range(-turn, turn)
		var end := flat(phi) * lunge * rng.randf_range(0.0, 1.0)
		var aim := flat(phi)
		var probe := end + flat(phi + rng.randf_range(-arc * 0.5, arc * 0.5)) * rng.randf_range(0.0, reach + bonus)
		if MeleeArc.contains(end, aim, probe, reach, arc, bonus):
			bites += 1
			if not MeleeArc.contains(Vector3.ZERO, flat(0.0), probe, reach + lunge, arc + 2.0 * turn, bonus):
				superset_ok = false
	check(superset_ok and bites > 200, "Scarab: the staged warning superset contains every bite of a tracked lunge (%d samples)" % bites)
	var locked_ok := true
	for trial in range(200):
		var remaining := lunge * 0.5 * rng.randf_range(0.0, 1.0)
		var end := flat(0.0) * remaining
		var probe := end + flat(rng.randf_range(-arc * 0.5, arc * 0.5)) * rng.randf_range(0.0, reach + bonus)
		if MeleeArc.contains(end, flat(0.0), probe, reach, arc, bonus) \
				and not MeleeArc.contains(Vector3.ZERO, flat(0.0), probe, reach + lunge * 0.5, arc, bonus):
			locked_ok = false
	check(locked_ok, "Scarab: after the lock, reach + the locked half of the lunge with the exact arc contains every bite")


# ---------------------------------------------------------- retirement --

func _test_retirement() -> void:
	# Continuation01 F2: ChargeImpacts ATTACK EPOCHS (positive AND negative).
	var model: RefCounted = Impacts.new()
	check(not bool(model.call(&"begin", 0)) and not bool(model.call(&"begin", -3)) and not bool(model.get(&"open"))
		and int(model.get(&"invalid_begins")) == 2, "non-positive attack ids are refused (nothing opens)")
	check(bool(model.call(&"begin", 11)) and bool(model.get(&"open")) and int(model.get(&"attack_id")) == 11,
		"POSITIVE: a genuine first epoch opens")
	(model.get(&"_ledger") as Dictionary)[501] = true
	model.call(&"close")
	check(not bool(model.get(&"open")), "retirement closes the charge")
	check(not bool(model.call(&"begin", 11)) and not bool(model.get(&"open")) and bool(model.call(&"has_hit", 501)),
		"NEGATIVE: a stale begin() of the retired SAME epoch never reopens nor erases its accounting")
	check(bool(model.call(&"begin", 12)) and bool(model.get(&"open")) and int(model.get(&"attack_id")) == 12
		and not bool(model.call(&"has_hit", 501)), "POSITIVE: a genuinely later epoch opens with a fresh ledger")
	(model.get(&"_ledger") as Dictionary)[502] = true
	check(not bool(model.call(&"begin", 11)) and int(model.get(&"attack_id")) == 12 and bool(model.get(&"open"))
		and bool(model.call(&"has_hit", 502)), "NEGATIVE: an OLDER reentrant begin() cannot replace the newer running ledger")
	check(bool(model.call(&"begin", 12)) and bool(model.call(&"has_hit", 502)) and int(model.get(&"begin_repeats")) == 1,
		"POSITIVE: a repeated begin() of the RUNNING epoch keeps its ledger (dedupe never reset while alive)")
	model.call(&"close")
	check(not bool(model.call(&"begin", 12)) and not bool(model.get(&"open")),
		"NEGATIVE: a second retired epoch also stays closed")
	var refused: Array = model.call(&"sweep_enemies", null, null, Vector3.ZERO, Vector3.ONE, 0.5)
	var drained: Array = model.call(&"drain_pending", null, null)
	check(refused.is_empty() and drained.is_empty() and int(model.get(&"closed_refusals")) == 2,
		"a retired epoch admits nothing: neither a stale sweep step nor a stale drain")
	check(bool(model.call(&"begin", 13)) and bool(model.get(&"open")) and int(model.get(&"attack_id")) == 13
		and int(model.call(&"ledger_size")) == 0, "POSITIVE: a later genuine charge still works after retirements")
	check(int(model.get(&"epoch_high")) == 13 and int(model.get(&"stale_begins")) == 3 and int(model.get(&"attacks_begun")) == 3,
		"epoch mark 13; three stale begins refused; three genuine attacks begun")
	# The coordinator's black-box sequence, end to end on a fresh helper.
	var control: RefCounted = Impacts.new()
	control.call(&"begin", 11)
	control.call(&"close")
	control.call(&"begin", 11)
	var stale_closed := not bool(control.get(&"open"))
	control.call(&"begin", 12)
	control.call(&"begin", 11)
	var newer_kept := int(control.get(&"attack_id")) == 12 and bool(control.get(&"open"))
	control.call(&"close")
	control.call(&"begin", 12)
	var second_closed := not bool(control.get(&"open"))
	control.call(&"begin", 13)
	check(stale_closed and newer_kept and second_closed and bool(control.get(&"open")) and int(control.get(&"attack_id")) == 13,
		"the coordinator's seven-step retirement sequence holds end to end")
	model.call(&"close")
	check(int(model.call(&"pending_size")) == 0 and not bool(model.get(&"open")) and int(model.get(&"epoch_high")) == 13,
		"close() retires epoch 13; nothing is ever carried over (no pending work exists to discard)")


# ---------------------------------------------------------- escalation --

func _test_escalation() -> void:
	var shipped := (load(ESCALATION) as AbominationEscalation).sanitized()
	check(shipped.charge_tracking_enabled and near(shipped.charge_tracking_window_fraction, 0.5)
		and near(shipped.charge_tracking_turn_rate_degrees, 60.0) and near(shipped.charge_tracking_max_turn_degrees, 30.0),
		"escalated Burrowing Charge: first 50 %, 60 deg/s, 30 deg cumulative")
	check(shipped.slam_orbit_enabled and near(shipped.slam_orbit_rate_degrees, 30.0)
		and near(shipped.slam_orbit_active_seconds, 1.5) and near(shipped.slam_orbit_total_degrees(), 45.0),
		"escalated slam orbit: 30 deg/s for 1.5 active seconds = 45 deg")
	check(near(shipped.slam_orbit_cleanup_grace_seconds, 0.25) and shipped.first_stage == 2
		and near(shipped.speed_multiplier, 1.15), "bounded cleanup grace 0.25 s; the stage gate (>= 2) and approach escalation unchanged")
	var defaults := AbominationEscalation.new().sanitized()
	check(not defaults.charge_tracking_enabled and not defaults.slam_orbit_enabled
		and defaults.slam_orbit_total_degrees() == 0.0, "script defaults: both additions DISABLED (only the shipped tuning opts in)")
	var wild := AbominationEscalation.new()
	wild.charge_tracking_enabled = true
	wild.charge_tracking_window_fraction = NAN
	wild.charge_tracking_turn_rate_degrees = 60.0
	wild.charge_tracking_max_turn_degrees = 30.0
	wild.slam_orbit_enabled = true
	wild.slam_orbit_rate_degrees = 900.0
	wild.slam_orbit_active_seconds = INF
	wild.slam_orbit_cleanup_grace_seconds = -2.0
	var safe := wild.sanitized()
	check(not safe.charge_tracking_enabled, "a NaN tracking window disables the escalated profile (never a default turn)")
	check(safe.slam_orbit_enabled and near(safe.slam_orbit_rate_degrees, 60.0) and near(safe.slam_orbit_active_seconds, 0.5)
		and near(safe.slam_orbit_cleanup_grace_seconds, 0.05),
		"orbit rate clamps to 60 deg/s, INF active falls back to 0.5 s, grace >= 0.05 s")
	wild.slam_orbit_rate_degrees = 0.0
	check(not wild.sanitized().slam_orbit_enabled, "a zero orbit rate disables the orbit (the static ring stays)")
	var escalated_profile: RefCounted = profile(true, shipped.charge_tracking_window_fraction,
		shipped.charge_tracking_turn_rate_degrees, shipped.charge_tracking_max_turn_degrees)
	var normal := _charge_pattern(ABOMINATION_BOSS)
	var escalated_turn := rad_to_deg(float(Tracking.call(&"max_possible_turn", escalated_profile, 13.0, 11.0)))
	var normal_turn := rad_to_deg(float(Tracking.call(&"max_possible_turn", _profile_of_pattern(normal), 13.0, 11.0)))
	check(near(escalated_turn, 30.0, 0.001) and near(normal_turn, 18.0, 0.001) and 60.0 * 0.5 * 13.0 / 11.0 > 30.0,
		"largest correction: escalated %.2f deg (budget-bound) vs normal %.2f deg" % [escalated_turn, normal_turn])
	var rates_ok := true
	for hz: int in [30, 60, 120]:
		var model := tracker()
		model.call(&"begin", hz, flat(0.0), 13.0, 11.0, escalated_profile)
		var step := 11.0 / float(hz)
		var after_lock := 0.0
		var guard := 0
		while float(model.get(&"travelled")) < 13.0 - 0.000001 and guard < 1000:
			guard += 1
			var was_locked := bool(model.get(&"locked"))
			var turned := absf(float(model.call(&"advance", step, flat(90.0))))
			if was_locked:
				after_lock += turned
		if not near(rad_to_deg(float(model.get(&"cumulative"))), 30.0, 0.0001) or after_lock != 0.0 \
				or not near(float(model.get(&"window_length")), 6.5, 0.0001):
			rates_ok = false
	check(rates_ok, "30 / 60 / 120 Hz: escalated cumulative exactly 30 deg inside the 6.5 m (50 %) window, zero after the lock")
	check(normal != null and near(normal.tracking_window_fraction, 0.35) and near(normal.tracking_turn_rate_degrees, 45.0)
		and near(normal.tracking_max_turn_degrees, 18.0) and near(normal.charge_speed, 11.0)
		and near(normal.charge_distance, 13.0) and near(normal.hp_damage, 40.0) and not normal.infects,
		"the SHARED Burrowing Charge keeps 35 % / 45 / 18, speed, range and 40 HP (the override is identity tuning only)")
	var pulse := load(BOSS_PULSE) as HazardDefinition
	check(near(pulse.active_seconds, 0.5) and near(pulse.warning_seconds, 1.7) and near(pulse.hp_damage, 30.0)
		and not pulse.infects, "the SHARED boss_pulse stays 0.5 s active / 1.7 s warning / 30 HP (orbit columns use a private copy)")
	var keys := shipped.snapshot()
	check(keys.has("slam_orbit_rate_degrees") and keys.has("charge_tracking_max_turn_degrees"),
		"the escalation snapshot reports both additions")


# --------------------------------------------------------------- orbit --

func _test_orbit() -> void:
	var center := Vector3(2.0, 0.0, -3.0)
	check(Orbit.call(&"make", Vector3(NAN, 0.0, 0.0), 5.5, 1.0, 30.0, 1.5, 6, 1, 1) == null
		and Orbit.call(&"make", center, 0.0, 1.0, 30.0, 1.5, 6, 1, 1) == null
		and Orbit.call(&"make", center, 5.5, 1.0, 0.0, 1.5, 6, 1, 1) == null
		and Orbit.call(&"make", center, 5.5, 1.0, NAN, 1.5, 6, 1, 1) == null,
		"invalid centre / radius / rate never makes an orbit (the static ring stays)")
	var ccw: RefCounted = Orbit.call(&"make", center, 5.5, 1.0, 30.0, 1.5, 6, 7, 99)
	var cw: RefCounted = Orbit.call(&"make", center, 5.5, -0.3, 30.0, 1.5, 6, 8, 99)
	check(ccw != null and cw != null and float(ccw.get(&"direction")) == 1.0 and float(cw.get(&"direction")) == -1.0
		and near(rad_to_deg(float(ccw.get(&"rate"))), 30.0) and near(float(ccw.get(&"active_seconds")), 1.5),
		"frozen orbit: direction sign, 30 deg/s, 1.5 s")
	var fast: RefCounted = Orbit.call(&"make", center, 5.5, 1.0, 400.0, 9.0, 99, 1, 1)
	check(near(rad_to_deg(float(fast.get(&"rate"))), 60.0) and near(float(fast.get(&"active_seconds")), 2.0)
		and int(fast.get(&"expected")) == 8, "hard bounds: rate <= 60 deg/s, active <= 2 s, <= 8 columns")
	var start := deg_to_rad(20.0)
	var angle := func(model: RefCounted, elapsed: float) -> float:
		return rad_to_deg(float(model.call(&"angle_at", start, elapsed)) - start)
	check(near(float(angle.call(ccw, 0.0)), 0.0) and near(float(angle.call(ccw, 0.5)), 15.0)
		and near(float(angle.call(ccw, 1.5)), 45.0), "angle(elapsed): 0 deg at the ACTIVE start, 15 deg at 0.5 s, 45 deg at 1.5 s")
	check(near(float(angle.call(ccw, 4.0)), 45.0) and near(float(angle.call(ccw, -1.0)), 0.0)
		and near(float(angle.call(ccw, NAN)), 0.0), "never beyond the 45 deg sweep, never before the start, NaN safe (no fading motion)")
	check(near(float(angle.call(cw, 1.5)), -45.0) and near(rad_to_deg(float(ccw.call(&"total_sweep"))), 45.0),
		"the opposite direction mirrors exactly (-45 deg); total sweep 45 deg")
	var steps_ok := true
	for hz: int in [30, 60, 120]:
		var elapsed := 0.0
		var swept := 0.0
		var last := float(ccw.call(&"angle_at", start, 0.0))
		for index in range(hz * 2):
			elapsed += 1.0 / float(hz)
			var now := float(ccw.call(&"angle_at", start, elapsed))
			swept += absf(now - last)
			last = now
		if not near(rad_to_deg(swept), 45.0, 0.0001):
			steps_ok = false
	check(steps_ok, "30 / 60 / 120 Hz step sums reach exactly 45 deg (pure function of the active clock, no overshoot)")
	var on_ring: Vector3 = ccw.call(&"point_at", start, 0.0)
	check(near(Vector2(on_ring.x - center.x, on_ring.z - center.z).length(), 5.5)
		and near(float(ccw.call(&"bearing_of", on_ring)), start), "point_at / bearing_of: exactly on the 5.5 m ring around the FROZEN centre")
	var finish := float(ccw.call(&"angle_at", start, 1.5))
	var middle: Vector3 = ccw.call(&"point_at", (start + finish) * 0.5, 0.0)
	var reach := 1.5
	var arc := func(point: Vector3, from: float, to: float) -> float:
		return float(Orbit.call(&"arc_distance", point, center, 5.5, from, to))
	check(near(float(arc.call(middle, start, finish)), 0.0) and on_ring.distance_to(middle) > reach + 0.5,
		"POSITIVE: the mid-sweep point is ON the swept arc; NEGATIVE: the old static start footprint misses it (%.2f m)"
		% on_ring.distance_to(middle))
	check(float(arc.call(middle, start, start)) > reach and float(arc.call(middle, finish, finish)) > reach
		and float(arc.call(middle, start, finish)) <= reach,
		"one long step: neither endpoint disc reaches the middle but the swept arc does (no tunnelling)")
	var behind: Vector3 = ccw.call(&"point_at", start - deg_to_rad(30.0), 0.0)
	check(float(arc.call(behind, start, finish)) > reach,
		"NEGATIVE: a point 30 deg BEHIND the start (against the rotation) is outside the swept footprint")
	var radial := (middle - center).normalized()
	var inner := center + radial * (5.5 - 1.4)
	var outer := center + radial * (5.5 + 1.6)
	check(near(float(arc.call(inner, start, finish)), 1.4, 0.0001) and float(arc.call(outer, start, finish)) > reach,
		"radial reach: 1.4 m inside the ring is within reach, 1.6 m outside is not")
	var closest: Vector3 = Orbit.call(&"arc_closest", outer, center, 5.5, start, finish)
	var outside_end: Vector3 = Orbit.call(&"arc_closest", behind, center, 5.5, start, finish)
	check(closest.distance_to(middle) < 0.001 and outside_end.distance_to(on_ring) < 0.001,
		"arc_closest: the radial projection inside the span, the nearer end outside it")
	check(near(float(arc.call(center, start, finish)), 5.5), "the centre itself is exactly one ring radius away (degenerate bearing safe)")
	check(not bool(ccw.call(&"unresolved")) and int(ccw.call(&"registered_count")) == 0,
		"an orbit without requested columns is resolved")
	ccw.call(&"note_requested")
	check(bool(ccw.call(&"unresolved")), "a requested but not yet created column keeps the orbit unresolved (deferred creation)")
	var rng := RandomNumberGenerator.new()
	rng.seed = 4242
	var covered := true
	for trial in range(600):
		var bearing := rng.randf_range(start, finish)
		var offset := rng.randf_range(-1.5, 1.5)
		var q := Vector2(cos(bearing), sin(bearing)) * (5.5 + offset)
		if not bool(OrbitView.call(&"point_covered", q, 5.5, 1.5, start, finish)):
			covered = false
	var away := Vector2(cos(start - deg_to_rad(40.0)), sin(start - deg_to_rad(40.0))) * 5.5
	check(covered and not bool(OrbitView.call(&"point_covered", away, 5.5, 1.5, start, finish)),
		"the warning footprint CONTAINS 600 sampled points of the swept band and draws nothing 40 deg behind the start")
	_test_orbit_missing()


# Fix08 test double of ONE orbit column: exactly what HazardOrbit reads from a
# registered column (`evicted`, is_live(), tree / deletion state). A real
# Node3D in the tree; no physics, no hazard behaviour.
class FakeOrbitColumn extends Node3D:
	var evicted := false
	var live := true

	func is_live() -> bool:
		return live


func _test_orbit_missing() -> void:
	# Fix08 MISSING-REQUEST RETIREMENT (pure, part of the `orbit` section; the
	# frozen independent request-recovery control found a boss that could
	# never attack again after its orbit requests were refused).
	var at := Vector3(4.0, 0.0, 1.0)
	var lost: RefCounted = Orbit.call(&"make", at, 5.5, 1.0, 30.0, 1.5, 6, 21, 77)
	for index in range(6):
		lost.call(&"note_requested")
	check(int(lost.get(&"requested")) == 6 and int(lost.call(&"missing_count")) == 6 and bool(lost.call(&"unresolved")),
		"six requests, none created: six missing, unresolved until the owner retires them (no early release)")
	var first := int(lost.call(&"retire_missing"))
	check(first == 6 and int(lost.get(&"retired_missing")) == 6 and int(lost.get(&"retirements")) == 1
		and int(lost.call(&"missing_count")) == 0 and not bool(lost.call(&"unresolved")),
		"retire_missing() retires exactly the six orphaned requests; the orbit no longer blocks a later attack")
	check(int(lost.get(&"requested")) == 6 and int(lost.call(&"registered_count")) == 0,
		"HONEST: `requested` is never lowered and nothing is registered (no column pretended, none re-requested)")
	check(int(lost.call(&"retire_missing")) == 0 and int(lost.get(&"retired_missing")) == 6 and int(lost.get(&"retirements")) == 1,
		"IDEMPOTENT: a second retirement retires nothing and changes no counter")
	check(lost.get(&"center") == at and near(float(lost.get(&"radius")), 5.5) and float(lost.get(&"direction")) == 1.0
		and near(rad_to_deg(float(lost.get(&"rate"))), 30.0) and near(float(lost.get(&"active_seconds")), 1.5)
		and int(lost.get(&"serial")) == 21 and int(lost.get(&"source_id")) == 77,
		"retirement keeps the frozen centre / 5.5 m / direction / 30 deg/s / 1.5 s / serial / source")
	# Partial admission: four real LIVE columns, two refused requests.
	var partial: RefCounted = Orbit.call(&"make", at, 5.5, -1.0, 30.0, 1.5, 6, 22, 77)
	var columns: Array[FakeOrbitColumn] = []
	for index in range(6):
		partial.call(&"note_requested")
	for index in range(4):
		var made := FakeOrbitColumn.new()
		root.add_child(made)
		columns.append(made)
		partial.call(&"register", made)
	check(int(partial.call(&"missing_count")) == 2 and (partial.call(&"live_columns") as Array).size() == 4
		and bool(partial.call(&"unresolved")), "partial admission: four registered live columns, two missing requests")
	var partial_retired := int(partial.call(&"retire_missing"))
	var all_kept := true
	for kept in columns:
		if not is_instance_valid(kept) or not kept.is_inside_tree() or kept.is_queued_for_deletion() or kept.evicted \
				or not kept.visible or not kept.live:
			all_kept = false
	check(partial_retired == 2 and int(partial.get(&"retired_missing")) == 2 and bool(partial.call(&"unresolved"))
		and (partial.call(&"live_columns") as Array).size() == 4 and all_kept,
		"LIVE COLUMNS AUTHORITATIVE: only the two missing requests retire; the four live columns stay registered, visible, unevicted and keep the orbit unresolved")
	columns[0].live = false
	columns[1].evicted = true
	check(bool(partial.call(&"unresolved")) and (partial.call(&"live_columns") as Array).size() == 2,
		"while ANY real column is still live the orbit stays unresolved (no new attack overlaps its active phase)")
	columns[2].live = false
	var gone_column: FakeOrbitColumn = columns.pop_back()
	gone_column.free()
	check(not bool(partial.call(&"unresolved")) and int(partial.call(&"retire_missing")) == 0
		and int(partial.get(&"retired_missing")) == 2,
		"once the real columns ended (finished / evicted / freed) the orbit resolves by itself; nothing more is retired")
	# A (theoretical) late real column after retirement is tracked, never hidden.
	var late := FakeOrbitColumn.new()
	root.add_child(late)
	columns.append(late)
	lost.call(&"register", late)
	check(int(lost.call(&"missing_count")) == 0 and bool(lost.call(&"unresolved")) and int(lost.get(&"retired_missing")) == 6,
		"a late real column after retirement counts as LIVE and blocks again; the missing count never goes negative")
	late.live = false
	check(not bool(lost.call(&"unresolved")), "... and releases once that real column ended")
	# CONTROL: the ordinary complete six-column orbit.
	var complete: RefCounted = Orbit.call(&"make", at, 5.5, 1.0, 30.0, 1.5, 6, 23, 77)
	for index in range(6):
		complete.call(&"note_requested")
		var whole := FakeOrbitColumn.new()
		root.add_child(whole)
		columns.append(whole)
		complete.call(&"register", whole)
	check(int(complete.call(&"missing_count")) == 0 and bool(complete.call(&"unresolved"))
		and int(complete.call(&"retire_missing")) == 0 and int(complete.get(&"retired_missing")) == 0
		and int(complete.get(&"retirements")) == 0 and (complete.call(&"live_columns") as Array).size() == 6,
		"CONTROL: a complete six-column orbit has nothing missing; retirement is a no-op, its live columns decide alone")
	var snap: Dictionary = lost.call(&"snapshot")
	check(int(snap.get("requested", -1)) == 6 and int(snap.get("retired_missing", -1)) == 6 and int(snap.get("missing", -1)) == 0
		and int(snap.get("registered", -1)) == 1 and int(snap.get("retirements", -1)) == 1,
		"snapshot reports requested / registered / missing / retired honestly")
	for item in columns:
		if is_instance_valid(item):
			item.free()


# --------------------------------------------------------------- flank --

func _test_flank() -> void:
	var scarab := load(SCARAB) as EnemyDefinition
	var role: Resource = (scarab.flank_role as Resource).call(&"sanitized") if scarab.flank_role != null else null
	check(role != null and near(float(role.get(&"approach_speed")), 5.6) and near(scarab.movement_speed, 4.8),
		"Scarab: Cistern role speed 5.6 m/s; the definition keeps 4.8 for every unbound (surface / bare) Scarab")
	if role == null:
		return
	check(near(float(role.get(&"rear_distance")), 2.5) and near(float(role.get(&"rear_sector_degrees")), 60.0)
		and near(float(role.get(&"heading_smoothing_seconds")), 0.25) and near(float(role.get(&"heading_retain_seconds")), 1.0)
		and near(float(role.get(&"min_heading_speed")), 0.2) and near(float(role.get(&"side_hold_seconds")), 1.0)
		and near(float(role.get(&"blocked_fallback_seconds")), 0.6),
		"starting values: 2.5 m rear point, +-60 deg rear sector, 0.25 s smoothing, 1 s retain, 0.2 m/s, 1 s side hold, 0.6 s fallback")
	check(float(role.get(&"lateral_radius")) > 0.95 + 0.2 + 0.5 + 0.45,
		"the lateral waypoint radius (%.2f m) stays outside the bite start range" % float(role.get(&"lateral_radius")))
	var only_scarab := true
	for path: String in [WALKER, RUNNER, TANK, JACKAL]:
		if (load(path) as EnemyDefinition).flank_role != null:
			only_scarab = false
	check(only_scarab, "no other enemy carries the role (Walker / Runner / Tank / Jackal unchanged)")
	var wild: Resource = FlankRole.new()
	wild.set(&"approach_speed", 40.0)
	wild.set(&"rear_distance", NAN)
	wild.set(&"heading_smoothing_seconds", -1.0)
	var safe: Resource = wild.call(&"sanitized")
	check(near(float(safe.get(&"approach_speed")), 6.0) and near(float(safe.get(&"rear_distance")), 2.5)
		and near(float(safe.get(&"heading_smoothing_seconds")), 0.05), "sanitizing: speed <= 6 m/s, NaN -> default, smoothing >= 0.05 s")
	var dt := 1.0 / 60.0
	var model: RefCounted = FlankHeading.new(role)
	var signed := func(a: Vector3, b: Vector3) -> float:
		return rad_to_deg(float(FlankHeading.call(&"signed_angle", a, b)))
	var east := Vector3(1.0, 0.0, 0.0)
	for index in range(15):
		model.call(&"update", dt, east * 5.6, Vector3.ZERO)
	var left := absf(float(signed.call(model.get(&"heading"), east)))
	check(near(left, 90.0 * exp(-1.0), 0.01), "smoothing: after 0.25 s of eastward intent %.2f deg remain (90 x e^-1)" % left)
	for index in range(105):
		model.call(&"update", dt, east * 5.6, Vector3.ZERO)
	check(absf(float(signed.call(model.get(&"heading"), east))) < 0.1, "after 2 s the heading follows the movement direction")
	var jitter_max := 0.0
	for index in range(120):
		var wobble := east.rotated(Vector3.UP, deg_to_rad(5.0 if index % 2 == 0 else -5.0))
		model.call(&"update", dt, wobble * 5.6, Vector3.ZERO)
		jitter_max = maxf(jitter_max, absf(float(signed.call(east, model.get(&"heading")))))
	check(jitter_max < 1.0, "slight +-5 deg input jitter moves the shared heading only %.3f deg (no side thrash)" % jitter_max)
	var north := Vector3(0.0, 0.0, -1.0)
	var before: Vector3 = model.get(&"heading")
	for index in range(54):
		model.call(&"update", dt, east * 0.1, north)
	check((model.get(&"heading") as Vector3).is_equal_approx(before),
		"below 0.2 m/s (0.1 m/s) the last heading is RETAINED for the first second (look ignored)")
	for index in range(150):
		model.call(&"update", dt, Vector3.ZERO, north)
	check(absf(float(signed.call(model.get(&"heading"), north))) < 1.0 and int(model.get(&"look_blends")) > 0,
		"stationary longer than 1 s: the heading blends to the look direction")
	var west := Vector3(-1.0, 0.0, 0.0)
	for index in range(120):
		model.call(&"update", dt, east * 5.6, Vector3.ZERO)
	var largest_step := 0.0
	var at_quarter := 0.0
	for index in range(90):
		var previous: Vector3 = model.get(&"heading")
		model.call(&"update", dt, west * 5.6, Vector3.ZERO)
		largest_step = maxf(largest_step, absf(float(signed.call(previous, model.get(&"heading")))))
		if index == 14:
			at_quarter = absf(float(signed.call(east, model.get(&"heading"))))
	check(largest_step <= 180.0 * (1.0 - exp(-dt / 0.25)) + 0.01 and at_quarter > 60.0 and at_quarter < 150.0
		and absf(float(signed.call(model.get(&"heading"), west))) < 1.0,
		"abrupt 180 deg turn: rotates through the side (%.1f deg at 0.25 s), never jumps (<= %.2f deg / step), follows within 1.5 s"
		% [at_quarter, largest_step])
	var stable: Vector3 = model.get(&"heading")
	model.call(&"update", dt, Vector3(NAN, 0.0, 1.0), Vector3(INF, 0.0, 0.0))
	model.call(&"update", NAN, west * 5.6, north)
	check((model.get(&"heading") as Vector3).is_equal_approx(stable) and (model.get(&"heading") as Vector3).is_finite(),
		"invalid intent / look / delta never change the heading (safe finite fallback)")
	var sides: RefCounted = FlankHeading.new(role)
	var handed := [float(sides.call(&"next_side")), float(sides.call(&"next_side")), float(sides.call(&"next_side")),
		float(sides.call(&"next_side"))]
	check(handed == [1.0, -1.0, 1.0, -1.0],
		"the tie-break sides alternate +1 / -1 (a counter, no RNG; SIDE COORDINATION uses it when no clear imbalance exists)")
	var h := Vector3(0.0, 0.0, -1.0)
	var hero := Vector3.ZERO
	var lateral_mode := int(constant(FlankHeading, "MODE_LATERAL"))
	var rear_point_mode := int(constant(FlankHeading, "MODE_REAR_POINT"))
	var rear_close_mode := int(constant(FlankHeading, "MODE_REAR_CLOSE"))
	var right_route := FlankHeading.call(&"route_target", hero, Vector3(0.0, 0.0, -8.0), h, 1.0, role) as Dictionary
	var left_route := FlankHeading.call(&"route_target", hero, Vector3(0.0, 0.0, -8.0), h, -1.0, role) as Dictionary
	var right_target: Vector3 = right_route["target"]
	var left_target: Vector3 = left_route["target"]
	check(int(right_route["mode"]) == lateral_mode and near(float(signed.call(h, right_target)), 60.0, 0.01)
		and near(float(signed.call(h, left_target)), -60.0, 0.01) and near(right_target.length(), 5.5, 0.001),
		"in FRONT: a lateral waypoint 60 deg round on the body's own side (mirror for the other side), radius 5.5 m")
	var near_front := FlankHeading.call(&"route_target", hero, Vector3(0.0, 0.0, -2.0), h, 1.0, role) as Dictionary
	var far_side := FlankHeading.call(&"route_target", hero, h.rotated(Vector3.UP, deg_to_rad(-40.0)) * 6.0, h, 1.0,
		role) as Dictionary
	var near_target: Vector3 = near_front["target"]
	var far_target: Vector3 = far_side["target"]
	check(near(near_target.length(), 2.5, 0.001) and near(float(signed.call(h, far_target)), 20.0, 0.01),
		"the waypoint never comes inside 2.5 m while flanking; a body on the far side walks round its own side step by step")
	var behind_side := FlankHeading.call(&"route_target", hero, h.rotated(Vector3.UP, deg_to_rad(100.0)) * 4.0, h, 1.0,
		role) as Dictionary
	var behind_target: Vector3 = behind_side["target"]
	check(int(behind_side["mode"]) == rear_point_mode and behind_target.is_equal_approx(Vector3(0.0, 0.0, 2.5)),
		"behind-side: the rear point 2.5 m behind the player's movement heading")
	var rear := FlankHeading.call(&"route_target", hero, h.rotated(Vector3.UP, deg_to_rad(150.0)) * 3.0, h, -1.0,
		role) as Dictionary
	var on_top := FlankHeading.call(&"route_target", hero, hero, h, 1.0, role) as Dictionary
	var rear_target: Vector3 = rear["target"]
	check(int(rear["mode"]) == rear_close_mode and rear_target.is_equal_approx(hero) and int(on_top["mode"]) == rear_close_mode,
		"inside the +-60 deg rear sector: close DIRECTLY into bite range (never parks at 2.5 m); degenerate overlap safe")


# -------------------------------------------------------- coordination --

# SIDE COORDINATION test double: exactly the ONE interface the shared pass
# reads from an actor (flank_sample -> [position, committed], empty = gone).
# Plain data, no node, no physics; the registry only holds WEAK references,
# so a test keeps every double alive in its own array.
class FakeFlanker extends RefCounted:
	var at := Vector3.ZERO
	var committed := false
	var gone := false

	func _init(point: Vector3 = Vector3.ZERO) -> void:
		at = point

	func flank_sample() -> Array:
		if gone:
			return []
		return [at, committed]


func coordination_model(role: Resource) -> RefCounted:
	# A fresh shared context; its heading stays Vector3.FORWARD (-Z), so +X is
	# the -1 side and -X the +1 side for bodies behind the player at the origin.
	return FlankHeading.new(role) as RefCounted


func enlist(model: RefCounted, actor: FakeFlanker, keep: Array) -> Dictionary:
	# Registers like ScarabEnemy._claim_flank_side (real position, player at
	# the origin) and keeps the double alive.
	keep.append(actor)
	return model.call(&"register", actor, actor.at, Vector3.ZERO) as Dictionary


func enlist_orphan(model: RefCounted, point: Vector3) -> void:
	# Registers a double that NOTHING keeps: when this function returns its
	# last strong reference is gone (RefCounted freed), so only the model's
	# weak reference remains and must read null.
	model.call(&"register", FakeFlanker.new(point), point, Vector3.ZERO)


func coordination_passes(model: RefCounted, count: int, dt: float = 1.0 / 60.0) -> void:
	for index in range(count):
		model.call(&"coordinate", dt, Vector3.ZERO)


func rear_point(side_value: float, index: int) -> Vector3:
	# The frozen independent Spread05 layout: beside / behind the player within
	# 8 m on the given side (+1 = -X, -1 = +X with the -Z heading).
	return Vector3(-side_value * (2.5 + float(index % 2)), 0.0, 3.0 + float(index % 4) * 0.8)


func coordination_value(model: RefCounted, key: String) -> int:
	return int((model.call(&"coordination_snapshot") as Dictionary).get(key, -1))


func _test_coordination() -> void:
	var scarab := load(SCARAB) as EnemyDefinition
	var role: Resource = (scarab.flank_role as Resource).call(&"sanitized")
	check(near(float(role.get(&"occupancy_radius")), 8.0) and near(float(role.get(&"occupancy_min_bearing_degrees")), 45.0)
		and int(role.get(&"imbalance_threshold")) == 2 and near(float(role.get(&"side_reevaluate_seconds")), 0.5)
		and near(float(role.get(&"side_hold_seconds")), 1.0) and int(constant(FlankHeading, "MAX_ROLES")) == 240,
		"starting thresholds: occupants within 8 m and >= 45 deg off the heading, imbalance >= 2 bodies, re-evaluation 0.5 s, hold 1 s, 240 roles")
	var wild: Resource = FlankRole.new()
	wild.set(&"occupancy_radius", NAN)
	wild.set(&"imbalance_threshold", 0)
	wild.set(&"side_reevaluate_seconds", 0.01)
	wild.set(&"occupancy_min_bearing_degrees", 400.0)
	var safe: Resource = wild.call(&"sanitized")
	check(near(float(safe.get(&"occupancy_radius")), 8.0) and int(safe.get(&"imbalance_threshold")) == 1
		and near(float(safe.get(&"side_reevaluate_seconds")), 0.25) and near(float(safe.get(&"occupancy_min_bearing_degrees")), 90.0),
		"sanitizing: NaN radius -> 8 m, threshold >= 1 body (never every tie an imbalance), re-evaluation >= 0.25 s, bearing <= 90 deg")
	# 1. An actual occupant keeps the side it stands on.
	var keep: Array = []
	var pair := coordination_model(role)
	var on_plus := enlist(pair, FakeFlanker.new(rear_point(1.0, 0)), keep)
	var on_minus := enlist(pair, FakeFlanker.new(rear_point(-1.0, 0)), keep)
	check(float(on_plus["side"]) == 1.0 and float(on_minus["side"]) == -1.0 and int(pair.call(&"occupants_of", 1.0)) == 1
		and int(pair.call(&"occupants_of", -1.0)) == 1 and int(pair.call(&"reserved_of", 1.0)) == 0
		and coordination_value(pair, "occupant_claims") == 2 and coordination_value(pair, "tie_choices") == 0,
		"a body already beside / behind within 8 m keeps the side it ACTUALLY stands on (an occupant, no tie-break drawn)")
	# 2. Clear real imbalance (8 vs 2 occupants): newcomers prefer the other side.
	var crowd := coordination_model(role)
	var blockers: Array = []
	for index in range(10):
		var side_value := 1.0 if index < 8 else -1.0
		var blocker := FakeFlanker.new(rear_point(side_value, index))
		enlist(crowd, blocker, keep)
		blockers.append(blocker)
	coordination_passes(crowd, 5)
	var chosen: Array = []
	var newcomers: Array = []
	for index in range(4):
		var newcomer := FakeFlanker.new(Vector3(float(index) * 0.8 - 1.2, 0.0, -11.0))
		var claim := enlist(crowd, newcomer, keep)
		newcomers.append(claim)
		chosen.append(float(claim["side"]))
	check(chosen == [-1.0, -1.0, -1.0, -1.0] and int(crowd.call(&"occupants_of", 1.0)) == 8
		and int(crowd.call(&"occupants_of", -1.0)) == 2 and int(crowd.call(&"reserved_of", -1.0)) == 4,
		"8 actual occupants on +1 vs 2 on -1: all four newcomers take the less occupied -1 side, reserved at once (%s)" % str(chosen))
	# 3. Pruning: gone actors leave with the next pass; a release is immediate.
	(blockers[0] as FakeFlanker).gone = true
	(blockers[1] as FakeFlanker).gone = true
	coordination_passes(crowd, 1)
	var after_prune := int(crowd.call(&"registered_count"))
	var released := bool(crowd.call(&"release", int((newcomers[0] as Dictionary)["serial"])))
	check(after_prune == 12 and coordination_value(crowd, "pruned") == 2 and int(crowd.call(&"occupants_of", 1.0)) == 6
		and released and int(crowd.call(&"reserved_of", -1.0)) == 3 and int(crowd.call(&"registered_count")) == 11
		and not bool(crowd.call(&"is_registered", int((newcomers[0] as Dictionary)["serial"]))),
		"dead / gone actors are pruned by the next pass and a released body leaves the loads AT ONCE (no stale count)")
	# A double nobody keeps is freed: its weak entry is pruned too.
	enlist_orphan(crowd, rear_point(1.0, 3))
	var with_orphan := int(crowd.call(&"registered_count"))
	coordination_passes(crowd, 1)
	check(with_orphan == 12 and int(crowd.call(&"registered_count")) == 11,
		"a FREED actor (weak reference gone) is pruned by the next pass (%d -> %d)" % [with_orphan, int(crowd.call(&"registered_count"))])
	# 4. Reverse the real occupancy after everything left: newcomers take +1.
	for blocker in blockers:
		(blocker as FakeFlanker).gone = true
	for index in range(newcomers.size()):
		crowd.call(&"release", int((newcomers[index] as Dictionary)["serial"]))
	coordination_passes(crowd, 1)
	var emptied := int(crowd.call(&"registered_count"))
	for index in range(10):
		enlist(crowd, FakeFlanker.new(rear_point(-1.0 if index < 8 else 1.0, index)), keep)
	coordination_passes(crowd, 5)
	var reversed: Array = []
	for index in range(4):
		reversed.append(float(enlist(crowd, FakeFlanker.new(Vector3(float(index) * 0.8 - 1.2, 0.0, -11.0)), keep)["side"]))
	check(emptied == 0 and reversed == [1.0, 1.0, 1.0, 1.0],
		"after every occupant left, the REVERSED real occupancy sends the newcomers to +1 (%s; registry emptied %d)" % [str(reversed), emptied])
	# 5. A whole batch into a newly empty side balances (immediate reservations).
	var batch := coordination_model(role)
	for index in range(6):
		enlist(batch, FakeFlanker.new(rear_point(1.0, index)), keep)
	var plus_new := 0
	var minus_new := 0
	for index in range(10):
		var side_now := float(enlist(batch, FakeFlanker.new(Vector3(float(index) * 0.6 - 3.0, 0.0, -14.0)), keep)["side"])
		if side_now > 0.0:
			plus_new += 1
		else:
			minus_new += 1
	check(minus_new == 8 and plus_new == 2 and int(batch.call(&"load_of", 1.0)) == 8 and int(batch.call(&"load_of", -1.0)) == 8,
		"a batch of 10 into a newly empty side does NOT all take it: %d / %d, final loads 8 / 8 (reservations counted at once)"
		% [minus_new, plus_new])
	# 6. No imbalance: the stable tie-break alternation (no RNG).
	var ties := coordination_model(role)
	var tie_sides: Array = []
	for index in range(4):
		tie_sides.append(float(enlist(ties, FakeFlanker.new(Vector3(float(index) - 1.5, 0.0, -12.0)), keep)["side"]))
	check(tie_sides == [1.0, -1.0, 1.0, -1.0] and coordination_value(ties, "tie_choices") == 4
		and coordination_value(ties, "imbalance_choices") == 0,
		"without a clear imbalance the sides follow the stable +1 / -1 tie-break alternation (%s)" % str(tie_sides))
	# 7. Re-evaluation: the 1 s hold, the own reservation excluded.
	var front := coordination_model(role)
	var approaches: Array = []
	for index in range(4):
		approaches.append(enlist(front, FakeFlanker.new(Vector3(float(index) - 1.5, 0.0, -12.0)), keep))
	for index in range(4):
		enlist(front, FakeFlanker.new(rear_point(1.0, index)), keep)
	coordination_passes(front, 54)
	var held_evaluations := coordination_value(front, "evaluations")
	coordination_passes(front, 7)
	var serials: Array = []
	var sides_now: Array = []
	for claim in approaches:
		serials.append(int((claim as Dictionary)["serial"]))
		sides_now.append(float(front.call(&"side_of", int((claim as Dictionary)["serial"]), 0.0)))
	check(held_evaluations == 0 and coordination_value(front, "evaluations") == 4,
		"no front approach is re-evaluated before its 1 s side hold (%d), all four once right after it" % held_evaluations)
	check(coordination_value(front, "coordinated_switches") == 1 and sides_now == [-1.0, -1.0, 1.0, -1.0]
		and int(front.call(&"load_of", 1.0)) == 5 and int(front.call(&"load_of", -1.0)) == 3,
		"re-evaluation EXCLUDES the own reservation: exactly ONE +1 approach switches (6 vs 2 -> 5 vs 3); the second keeps +1 (%s)"
		% str(sides_now))
	var evaluated := coordination_value(front, "evaluations")
	coordination_passes(front, 60)
	var in_second := coordination_value(front, "evaluations") - evaluated
	check(in_second >= 3 and in_second <= 8,
		"a front approach is re-evaluated at most every 0.5 active s (%d evaluations of 4 approaches in 1 s)" % in_second)
	coordination_passes(front, 600)
	var steady_sides: Array = []
	for serial in serials:
		steady_sides.append(float(front.call(&"side_of", int(serial), 0.0)))
	check(coordination_value(front, "coordinated_switches") == 1 and steady_sides == sides_now
		and int(front.call(&"occupants_of", 1.0)) == 4,
		"no oscillation: 10 more active seconds of unchanged positions change no side (hysteresis; grounded occupants stay counted)")
	# 8. Committed bites and occupants are never re-decided (positive control).
	var bite := coordination_model(role)
	var biters: Array = []
	for index in range(3):
		var body := FakeFlanker.new(Vector3(float(index) - 1.0, 0.0, -1.2))
		var claim := enlist(bite, body, keep)
		if float(claim["side"]) > 0.0:
			body.committed = true
			biters.append(body)
	var occupant_claims: Array = []
	for index in range(5):
		occupant_claims.append(enlist(bite, FakeFlanker.new(rear_point(1.0, index)), keep))
	coordination_passes(bite, 120)
	var committed_switches := coordination_value(bite, "coordinated_switches")
	var occupants_kept := true
	for claim in occupant_claims:
		occupants_kept = occupants_kept and float(bite.call(&"side_of", int((claim as Dictionary)["serial"]), 0.0)) == 1.0
	(biters[0] as FakeFlanker).committed = false
	coordination_passes(bite, 40)
	check(biters.size() == 2 and committed_switches == 0 and occupants_kept and coordination_value(bite, "coordinated_switches") == 1,
		"committed bites and occupants keep their side under a 7 vs 1 imbalance; the released bite then switches (positive control)")
	# 9. The 240 bound: refusal, prune to make room, a bounded pass.
	var full := coordination_model(role)
	var bodies: Array = []
	for index in range(240):
		var body := FakeFlanker.new(Vector3(float(index % 20) - 10.0, 0.0, -20.0 - floorf(float(index) / 20.0)))
		enlist(full, body, keep)
		bodies.append(body)
	var refused := enlist(full, FakeFlanker.new(Vector3(0.0, 0.0, -30.0)), keep)
	(bodies[7] as FakeFlanker).gone = true
	var admitted := enlist(full, FakeFlanker.new(Vector3(0.0, 0.0, -31.0)), keep)
	coordination_passes(full, 1)
	check(int(refused["serial"]) == 0 and coordination_value(full, "registry_refusals") == 1 and int(admitted["serial"]) > 0
		and int(full.call(&"registered_count")) == 240 and coordination_value(full, "last_pass_entries") == 240
		and coordination_value(full, "max_registered") == 240,
		"at most 240 roles: the 241st is refused, a gone entry is pruned to make room, one pass visits <= 240 entries")
	# 10. Reset (area exit / result / teardown) and stable identity / override.
	var sides_before := int((full.call(&"snapshot") as Dictionary)["sides_given"])
	var heading_before: Vector3 = full.get(&"heading")
	full.call(&"reset")
	check(int(full.call(&"registered_count")) == 0 and int(full.call(&"load_of", 1.0)) == 0 and int(full.call(&"load_of", -1.0)) == 0
		and (full.get(&"heading") as Vector3).is_equal_approx(heading_before)
		and int((full.call(&"snapshot") as Dictionary)["sides_given"]) == sides_before,
		"reset() empties the registry and the loads; the heading and the tie-break counter are run state and stay")
	var idle := coordination_model(role)
	var lone := enlist(idle, FakeFlanker.new(Vector3(0.5, 0.0, -12.0)), keep)
	var passes_before := coordination_value(idle, "passes")
	idle.call(&"coordinate", 0.0, Vector3.ZERO)
	idle.call(&"coordinate", NAN, Vector3.ZERO)
	idle.call(&"coordinate", 1.0 / 60.0, Vector3(NAN, 0.0, 0.0))
	check(coordination_value(idle, "passes") == passes_before and coordination_value(idle, "evaluations") == 0
		and float(idle.call(&"side_of", 999, -1.0)) == -1.0,
		"a zero / invalid delta or player position runs no pass and ages no clock (pause never admits a decision); unknown serial -> fallback")
	var second := enlist(idle, FakeFlanker.new(Vector3(-0.5, 0.0, -12.0)), keep)
	coordination_passes(idle, 30)
	var reserved_minus_before := int(idle.call(&"reserved_of", -1.0))
	var moved := bool(idle.call(&"override_side", int(lone["serial"]), -1.0))
	var again := bool(idle.call(&"override_side", int(lone["serial"]), -1.0))
	check(int(second["serial"]) > int(lone["serial"]) and int(lone["serial"]) > 0 and moved and not again
		and int(idle.call(&"reserved_of", -1.0)) == reserved_minus_before + 1
		and float(idle.call(&"side_of", int(lone["serial"]), 1.0)) == -1.0,
		"stable increasing serials; the actor's OWN deliberate re-decision moves its reservation at once (idempotent)")
