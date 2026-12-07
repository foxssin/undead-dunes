extends SceneTree

# ---------------------------------------------------------------------------
# DESERT DUNES BALANCE - PURE MODELS (Desert Dunes pacing/combination review).
# No scene, no autoload identifier: SpawnBudget, MapDefinition,
# EnemySpawnStage, DirectorRules, RunModePolicy and the shipped .tres data
# only. Versioned; never exported. It measures and pins CONTRACTS; it does not
# tune anything and it is not a balance verdict.
#
#   clocks     the director PACING clock versus REAL active seconds in
#              Endless (x1), Survive 5 Min (x2) and Survive 15 Min (x1): the
#              real second at which every authored Desert Dunes stage starts,
#              the real start of the cost-biased mixture, and the curves that
#              stay on the real clock (health, elites, HUD difficulty).
#   pairs      paired introductions (Tank + Burrowing Scorpion, Bloated +
#              Carrion Vulture): same authored stage, and in a seeded
#              SpawnBudget simulation no member ever arrives before its
#              stage's REAL boundary; per-seed first-arrival times and gaps
#              are printed as PAIR lines (data for playtest, not a verdict).
#   late_mix   after the final authored stage (240 s authored): the exact
#              cost-biased pick shares (choose_filtered integrated over the
#              roll, compared with an independent weight x cost^bias formula),
#              per-type exclusion at max_alive, and LATE lines with the
#              movement / area-denial / specialist share per mode and minute.
#   mix        a seeded simulation with a SYNTHETIC attrition hypothesis
#              (every arrival leaves after ATTRITION_SECONDS; labelled as such)
#              printing MIX lines per window: per-type caps, the live cap, the
#              per-tick spawn bound and the real-clock health/elite curve are
#              asserted on every step.
#   limits     the shipped concurrency bounds the combination scenarios rely
#              on: the shared specialist budget (2 total, Vulture 1, Scorpion
#              2), the SEPARATE Jackal charge group (3), puddle/boss hazard
#              priorities and the worst-case HazardField node arithmetic.
#   purity     the model scripts (and this suite) name no autoload.
#
# Run (from the project root, after a fresh import):
#   <godot_console.exe> --headless --path . --audio-driver Dummy \
#       --script res://tests/regression/desert_dunes_balance_models.gd
# Prints CLOCK / PAIR / LATE / MIX information lines, "SECTION <name>
# checks=N" and "DESERT DUNES BALANCE MODELS checks=N failures=M
# sections=K/K"; exits 1 on any failure or incomplete section.
# ---------------------------------------------------------------------------

const DUNES := "res://data/maps/desert_dunes.tres"
const DIRECTOR_RULES := "res://data/run/standard_director_rules.tres"
const BLOATED := "res://data/enemies/bloated.tres"
const SCORPION := "res://data/enemies/burrowing_scorpion.tres"
const VULTURE := "res://data/enemies/carrion_vulture.tres"
const JACKAL := "res://data/enemies/jackal.tres"
const BOSS_SLAM := "res://data/hazards/boss_slam.tres"
const BOSS_PULSE := "res://data/hazards/boss_pulse.tres"
const SAINT_POOL := "res://data/hazards/saint_pool.tres"
const ABOMINATION_BOSS := "res://data/bosses/dune_abomination.tres"
const PURSUER_TUNING := "res://data/bosses/gravebound_pursuer_tuning.tres"
const ESCALATION := "res://data/bosses/dune_abomination_escalation.tres"
const PURE_SCRIPTS := ["res://scripts/director/spawn_budget.gd", "res://scripts/definitions/enemy_spawn_stage.gd",
	"res://scripts/definitions/map_definition.gd", "res://scripts/definitions/director_rules.gd",
	"res://scripts/director/specialist_attack_budget.gd", "res://scripts/run/run_mode_policy.gd",
	"res://tests/regression/desert_dunes_balance_models.gd"]
const AUTOLOADS := ["GameAudio", "GameProgress", "RunSession", "GameInput", "GameLocale"]
# Authored stage starts of data/maps/desert_dunes.tres (read from the data and
# compared, so a data change fails loudly here and the report must follow).
const AUTHORED_STAGES := [0.0, 60.0, 90.0, 120.0, 165.0, 240.0]
const MODES := [0, 1, 2]
const MODE_NAMES := ["endless", "survival5", "survival15"]
# Real active seconds a mode is simulated for (Endless: 25 min, the cost bias
# saturates at 300 + 20 min = 1500 s).
const MODE_SECONDS := [1500.0, 300.0, 900.0]
const SEEDS := [101, 202, 303, 404, 505]
const STEP := 0.1
# SYNTHETIC attrition hypothesis (NOT telemetry): every arrival is removed
# this many seconds after it spawned, oldest first. It only stops the live
# count from saturating at 240 so per-type caps and exclusions are exercised.
const ATTRITION_SECONDS := 12.0
const SECTION_MINIMUMS := {"clocks": 50, "pairs": 13, "late_mix": 26, "mix": 28, "limits": 17, "purity": 7}

var checks := 0
var failures := 0
var section := ""
var section_counts := {}


func check(value: bool, label: String) -> void:
	checks += 1
	section_counts[section] = int(section_counts.get(section, 0)) + 1
	if not value:
		failures += 1
		print("FAIL: [", section, "] ", label)


func begin(name_value: String) -> void:
	section = name_value
	section_counts[name_value] = int(section_counts.get(name_value, 0))
	print("SECTION ", name_value)


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	_test_clocks()
	_test_pairs()
	_test_late_mix()
	_test_mix()
	_test_limits()
	_test_purity()
	var complete := 0
	for name_value: String in SECTION_MINIMUMS:
		var count := int(section_counts.get(name_value, 0))
		print("SECTION %s checks=%d" % [name_value, count])
		if count < int(SECTION_MINIMUMS[name_value]):
			failures += 1
			print("FAIL: SECTION INCOMPLETE %s (%d < %d)" % [name_value, count, int(SECTION_MINIMUMS[name_value])])
		else:
			complete += 1
	print("DESERT DUNES BALANCE MODELS checks=%d failures=%d sections=%d/%d" % [checks, failures, complete,
		SECTION_MINIMUMS.size()])
	quit(0 if failures == 0 and complete == SECTION_MINIMUMS.size() else 1)


# ---------------------------------------------------------------- helpers --

func dunes() -> MapDefinition:
	return load(DUNES) as MapDefinition


func director_rules() -> DirectorRules:
	return load(DIRECTOR_RULES) as DirectorRules


func budget_for(mode: int, seed_value: int) -> SpawnBudget:
	# Exactly what Arena._ready() does: SpawnBudget from the shared rules and
	# the home map, then SpawnDirector.set_pacing_scale(policy scale).
	var model := SpawnBudget.new(director_rules(), dunes(), seed_value)
	model.pacing_scale = RunModePolicy.for_mode(mode).director_pacing_scale
	return model


func stage_start_at(model: SpawnBudget, real_seconds: float) -> float:
	var stage := model.map.get_stage(model.pacing_time(real_seconds))
	return stage.start_time if stage != null else -1.0


func first_stage_with(map: MapDefinition, id: StringName) -> float:
	# Authored (pacing) second of the first stage that lists `id`.
	var best := INF
	for stage in map.spawn_stages:
		if stage == null:
			continue
		for definition in stage.enemies:
			if definition != null and definition.id == id:
				best = minf(best, stage.start_time)
	return best


func last_stage(map: MapDefinition) -> EnemySpawnStage:
	var best: EnemySpawnStage = null
	for stage in map.spawn_stages:
		if stage != null and (best == null or stage.start_time > best.start_time):
			best = stage
	return best


func expected_shares(stage: EnemySpawnStage, bias: float, excluded: Dictionary) -> Dictionary:
	# Independent formula: weight x cost^bias, excluded ids weightless.
	var raw := {}
	var total := 0.0
	for index in range(stage.enemies.size()):
		var definition := stage.enemies[index]
		var weight := maxf(0.0, stage.weights[index]) if index < stage.weights.size() else 1.0
		if excluded.has(definition.id):
			weight = 0.0
		elif bias > 0.0:
			weight *= pow(maxf(definition.spawn_cost, 0.1), bias)
		raw[definition.id] = float(raw.get(definition.id, 0.0)) + weight
		total += weight
	var shares := {}
	for id: Variant in raw:
		shares[id] = float(raw[id]) / total if total > 0.0 else 0.0
	return shares


func integrated_shares(stage: EnemySpawnStage, bias: float, excluded: Dictionary, samples: int) -> Dictionary:
	# The production chooser, integrated over evenly spaced rolls.
	var counts := {}
	for index in range(samples):
		var roll := (float(index) + 0.5) / float(samples)
		var picked := stage.choose_filtered(roll, bias, excluded)
		var id: StringName = picked.id if picked != null else &""
		counts[id] = int(counts.get(id, 0)) + 1
	var shares := {}
	for id: Variant in counts:
		shares[id] = float(counts[id]) / float(samples)
	return shares


func fmt_shares(shares: Dictionary) -> String:
	var parts := PackedStringArray()
	for id: Variant in shares:
		parts.append("%s=%.3f" % [String(id), float(shares[id])])
	return " ".join(parts)


# ----------------------------------------------------------------- clocks --

func _test_clocks() -> void:
	begin("clocks")
	var map := dunes()
	var authored := PackedFloat64Array()
	for stage in map.spawn_stages:
		authored.append(stage.start_time)
	authored.sort()
	check(authored == PackedFloat64Array(AUTHORED_STAGES), "the authored Desert Dunes stage starts are %s (report table follows the data)" % str(authored))
	var expected_scale := [1.0, 2.0, 1.0]
	for mode: int in MODES:
		var model := budget_for(mode, 7)
		var scale: float = expected_scale[mode]
		check(is_equal_approx(model.pacing_scale, scale), "%s: director pacing scale %.1f" % [MODE_NAMES[mode], scale])
		var real_starts := PackedStringArray()
		for authored_start: float in AUTHORED_STAGES:
			var real_start := authored_start / scale
			real_starts.append("%.1f" % real_start)
			if authored_start > 0.0:
				check(stage_start_at(model, real_start - 0.05) < authored_start,
					"%s: %.1f real s (just before) is still before the %.0f s stage" % [MODE_NAMES[mode], real_start - 0.05, authored_start])
			check(is_equal_approx(stage_start_at(model, real_start + 0.05), authored_start),
				"%s: the %.0f s authored stage is active at %.2f real s" % [MODE_NAMES[mode], authored_start, real_start + 0.05])
		var bias_start := director_rules().cost_bias_start_seconds / scale
		check(is_zero_approx(model.cost_bias(model.pacing_time(bias_start - 0.5))) and model.cost_bias(model.pacing_time(bias_start + 60.0)) > 0.0,
			"%s: the cost-biased mixture starts at %.0f real s" % [MODE_NAMES[mode], bias_start])
		# Real-clock curves: never accelerated by the pacing scale.
		check(is_equal_approx(model.health_multiplier(239.0), 1.0) and model.health_multiplier(300.0) > 1.0,
			"%s: health growth starts at 240 REAL s" % MODE_NAMES[mode])
		check(is_zero_approx(model.elite_chance(239.0)) and model.elite_chance(300.0) > 0.0,
			"%s: elites start at 240 REAL s" % MODE_NAMES[mode])
		check(model.difficulty_level(150.0) == 6, "%s: HUD difficulty is real-time (150 s -> 6)" % MODE_NAMES[mode])
		var end_real: float = MODE_SECONDS[mode]
		print("CLOCK mode=%s scale=%.1f stage_real_starts=[%s] cost_bias_real_start=%.0f income_at_end=%.2f/s cost_bias_at_end=%.3f health_at_end=%.3f elite_at_end=%.3f final_stage_real_share=%.2f"
			% [MODE_NAMES[mode], scale, ", ".join(real_starts), bias_start,
			model.points_per_second(model.pacing_time(end_real)), model.cost_bias(model.pacing_time(end_real)),
			model.health_multiplier(end_real), model.elite_chance(end_real),
			(end_real - 240.0 / scale) / end_real])
	# Survive 5 Min income at its finale versus Endless at the same real time.
	var endless := budget_for(0, 7)
	var five := budget_for(1, 7)
	check(is_equal_approx(five.points_per_second(five.pacing_time(300.0)), endless.points_per_second(600.0)),
		"Survive 5 Min at 300 real s earns like Endless at 600 s")
	check(is_equal_approx(five.points_per_second(five.pacing_time(0.0)), endless.points_per_second(0.0)),
		"both clocks start at the same income (no burst at t = 0)")


# ------------------------------------------------------------------ pairs --

func _simulate(mode: int, seed_value: int, until: float, observer: Callable) -> SpawnBudget:
	# Seeded SpawnBudget run with the SYNTHETIC attrition hypothesis. The
	# observer receives (elapsed, picks, live_total, live_by_id, model).
	var model := budget_for(mode, seed_value)
	var cap := model.rules.max_live_enemies
	var live := {}
	var arrivals: Array[Dictionary] = []
	var elapsed := 0.0
	while elapsed < until - 0.0001:
		elapsed += STEP
		while not arrivals.is_empty() and float(arrivals[0]["at"]) + ATTRITION_SECONDS <= elapsed:
			var gone: StringName = arrivals.pop_front()["id"]
			live[gone] = maxi(0, int(live.get(gone, 0)) - 1)
		var picks := model.advance(STEP, elapsed, arrivals.size(), live, cap)
		for pick in picks:
			var definition: EnemyDefinition = pick.get("definition", null)
			var id: StringName = definition.id if definition != null else &"walker"
			live[id] = int(live.get(id, 0)) + 1
			arrivals.append({"id": id, "at": elapsed})
		observer.call(elapsed, picks, arrivals.size(), live, model)
	return model


func _test_pairs() -> void:
	begin("pairs")
	var map := dunes()
	check(is_equal_approx(first_stage_with(map, &"tank"), 120.0) and is_equal_approx(first_stage_with(map, &"burrowing_scorpion"), 120.0),
		"Tank and Burrowing Scorpion are introduced by the SAME authored stage (120 s)")
	check(is_equal_approx(first_stage_with(map, &"bloated"), 165.0) and is_equal_approx(first_stage_with(map, &"carrion_vulture"), 165.0),
		"Bloated and Carrion Vulture are introduced by the SAME authored stage (165 s)")
	check(first_stage_with(map, &"jackal") < first_stage_with(map, &"tank"), "Jackals precede both pairs (90 s)")
	var pair_ids: Array[StringName] = [&"tank", &"burrowing_scorpion", &"bloated", &"carrion_vulture"]
	for mode: int in MODES:
		var scale := RunModePolicy.for_mode(mode).director_pacing_scale
		var early_violations := 0
		var missing := 0
		var gaps_a := PackedFloat64Array()
		var gaps_b := PackedFloat64Array()
		for seed_value: int in SEEDS:
			var first := {}
			var observer := func(elapsed: float, picks: Array[Dictionary], _live_total: int, _live: Dictionary, _model: SpawnBudget) -> void:
				for pick in picks:
					var definition: EnemyDefinition = pick.get("definition", null)
					if definition != null and pair_ids.has(definition.id) and not first.has(definition.id):
						first[definition.id] = elapsed
			_simulate(mode, seed_value, MODE_SECONDS[mode], observer)
			for id: StringName in pair_ids:
				if not first.has(id):
					missing += 1
					continue
				var unlock_real := first_stage_with(map, id) / scale
				if float(first[id]) + 0.0001 < unlock_real:
					early_violations += 1
			var tank_at := float(first.get(&"tank", INF))
			var scorpion_at := float(first.get(&"burrowing_scorpion", INF))
			var bloated_at := float(first.get(&"bloated", INF))
			var vulture_at := float(first.get(&"carrion_vulture", INF))
			gaps_a.append(absf(tank_at - scorpion_at))
			gaps_b.append(absf(bloated_at - vulture_at))
			print("PAIR mode=%s seed=%d tank=%.1f scorpion=%.1f gap=%.1f | bloated=%.1f vulture=%.1f gap=%.1f (real s; unlock %.1f / %.1f)"
				% [MODE_NAMES[mode], seed_value, tank_at, scorpion_at, absf(tank_at - scorpion_at), bloated_at, vulture_at,
				absf(bloated_at - vulture_at), 120.0 / scale, 165.0 / scale])
		check(early_violations == 0, "%s: no paired enemy ever arrives before its stage's REAL boundary" % MODE_NAMES[mode])
		check(missing == 0, "%s: every pair member arrives within the simulated run (5 seeds)" % MODE_NAMES[mode])
		check(gaps_a.size() == SEEDS.size() and gaps_b.size() == SEEDS.size(), "%s: one gap sample per seed and pair" % MODE_NAMES[mode])
		var same_window := 0
		for index in range(gaps_a.size()):
			if gaps_a[index] < 30.0:
				same_window += 1
		print("PAIR SUMMARY mode=%s tank_scorpion_within_30s=%d/%d (hypothesis input only; overlap fairness needs the real-arena scenarios and playtest)"
			% [MODE_NAMES[mode], same_window, SEEDS.size()])
	# The pair stage is reached in Survive 5 Min at HALF the real time.
	var five := budget_for(1, 3)
	check(is_equal_approx(stage_start_at(five, 60.05), 120.0) and is_equal_approx(stage_start_at(five, 82.55), 165.0),
		"Survive 5 Min: Tank/Scorpion at 60 real s, Bloated/Vulture at 82.5 real s")


# --------------------------------------------------------------- late mix --

func _test_late_mix() -> void:
	begin("late_mix")
	var map := dunes()
	var late := last_stage(map)
	check(late != null and is_equal_approx(late.start_time, 240.0) and late.enemies.size() == 7,
		"the final authored stage starts at 240 s with all seven Desert Dunes enemies")
	var weight_sum := 0.0
	for weight in late.weights:
		weight_sum += weight
	check(is_equal_approx(weight_sum, 1.0), "late-mix weights sum to 1 (%.4f)" % weight_sum)
	# Exact chooser vs formula at bias 0 / 0.5 / 1.0, with and without the
	# specialist exclusions that a saturated late run produces.
	var exclusion_cases := [{}, {&"carrion_vulture": true, &"burrowing_scorpion": true},
		{&"carrion_vulture": true, &"burrowing_scorpion": true, &"bloated": true, &"jackal": true}]
	for bias: float in [0.0, 0.5, 1.0]:
		for excluded: Dictionary in exclusion_cases:
			var expected := expected_shares(late, bias, excluded)
			var measured := integrated_shares(late, bias, excluded, 20000)
			var worst := 0.0
			for id: Variant in expected:
				worst = maxf(worst, absf(float(expected[id]) - float(measured.get(id, 0.0))))
			check(worst < 0.001, "bias %.1f excluded=%s: choose_filtered matches weight x cost^bias (max error %.5f)"
				% [bias, str(excluded.keys()), worst])
			var leaked := false
			for id: Variant in excluded:
				if float(measured.get(id, 0.0)) > 0.0:
					leaked = true
			check(not leaked, "bias %.1f: a type at max_alive is never picked" % bias)
			if excluded.is_empty():
				var movement := float(expected.get(&"jackal", 0.0)) + float(expected.get(&"runner", 0.0)) + float(expected.get(&"carrion_vulture", 0.0))
				var denial := float(expected.get(&"bloated", 0.0)) + float(expected.get(&"burrowing_scorpion", 0.0))
				print("LATE bias=%.2f shares[%s] movement(jackal+runner+vulture)=%.3f area_denial(bloated+scorpion)=%.3f"
					% [bias, fmt_shares(expected), movement, denial])
	# Where each mode sits on that curve (real seconds -> bias).
	for mode: int in MODES:
		var model := budget_for(mode, 11)
		var samples := PackedStringArray()
		for real_seconds: float in [150.0, 240.0, 300.0, 600.0, 900.0, 1200.0, 1500.0]:
			if real_seconds > float(MODE_SECONDS[mode]):
				continue
			samples.append("%.0fs:bias=%.2f,income=%.2f" % [real_seconds, model.cost_bias(model.pacing_time(real_seconds)),
				model.points_per_second(model.pacing_time(real_seconds))])
		print("LATE mode=%s %s" % [MODE_NAMES[mode], " ".join(samples)])
		var end_real: float = MODE_SECONDS[mode]
		check(model.cost_bias(model.pacing_time(end_real)) <= model.rules.max_cost_bias + 0.0001, "%s: cost bias bounded by max_cost_bias" % MODE_NAMES[mode])
	check(is_equal_approx(budget_for(0, 1).cost_bias(1500.0), 1.0), "Endless reaches the full cost bias (1.0) at 25 min")
	check(is_equal_approx(budget_for(2, 1).cost_bias(900.0), 0.5), "Survive 15 Min ends at cost bias 0.5")
	check(is_equal_approx(budget_for(1, 1).cost_bias(budget_for(1, 1).pacing_time(300.0)), 0.25), "Survive 5 Min ends at cost bias 0.25")


# -------------------------------------------------------------------- mix --

func _test_mix() -> void:
	begin("mix")
	var caps := {&"carrion_vulture": 2, &"burrowing_scorpion": 3, &"jackal": 6, &"bloated": 8}
	for mode: int in MODES:
		var window := 30.0 if mode == 1 else 60.0
		# Lambdas capture ints BY VALUE: every counter lives in this shared
		# Dictionary so the observer's increments are visible afterwards.
		var tally := {"cap": 0, "live": 0, "tick": 0, "early": 0, "locked": 0}
		var windows := {}
		var peaks := {}
		var seed_value: int = SEEDS[0]
		var scale := RunModePolicy.for_mode(mode).director_pacing_scale
		var map := dunes()
		var observer := func(elapsed: float, picks: Array[Dictionary], live_total: int, live: Dictionary, sample_model: SpawnBudget) -> void:
			if picks.size() > sample_model.rules.max_spawns_per_tick:
				tally["tick"] = int(tally["tick"]) + 1
			if live_total > sample_model.rules.max_live_enemies:
				tally["live"] = int(tally["live"]) + 1
			for id: Variant in caps:
				var count := int(live.get(id, 0))
				peaks[id] = maxi(int(peaks.get(id, 0)), count)
				if count > int(caps[id]):
					tally["cap"] = int(tally["cap"]) + 1
			var bucket := floori((elapsed - 0.0001) / window)
			var row: Dictionary = windows.get(bucket, {})
			for pick in picks:
				var definition: EnemyDefinition = pick.get("definition", null)
				var id: StringName = definition.id if definition != null else &"walker"
				row[id] = int(row.get(id, 0)) + 1
				if elapsed < 240.0 and (float(pick.get("health_multiplier", 1.0)) != 1.0 or bool(pick.get("elite", false))):
					tally["early"] = int(tally["early"]) + 1
				if definition != null and first_stage_with(map, definition.id) / scale > elapsed + 0.0001:
					tally["locked"] = int(tally["locked"]) + 1
			row["live_end"] = live_total
			windows[bucket] = row
		var model := _simulate(mode, seed_value, MODE_SECONDS[mode], observer)
		var keys := windows.keys()
		keys.sort()
		for bucket: Variant in keys:
			var row: Dictionary = windows[bucket]
			var parts := PackedStringArray()
			for id: Variant in row:
				if String(id) != "live_end":
					parts.append("%s=%d" % [String(id), int(row[id])])
			print("MIX mode=%s seed=%d window=%.0f-%.0fs live_end=%d %s" % [MODE_NAMES[mode], seed_value,
				float(bucket) * window, float(bucket + 1) * window, int(row.get("live_end", 0)), " ".join(parts)])
		print("MIX TOTAL mode=%s spawned=%d by_id=%s elites=%d points_discarded=%.1f cap_blocked_ticks=%d type_blocked=%d peaks=%s (attrition %.0f s is SYNTHETIC)"
			% [MODE_NAMES[mode], model.spawned_total, str(model.spawned_by_id), model.elites_spawned, model.points_discarded,
			model.cap_blocked_ticks, model.type_blocked_picks, str(peaks), ATTRITION_SECONDS])
		check(int(tally["cap"]) == 0, "%s: per-type max_alive held at every step" % MODE_NAMES[mode])
		check(int(tally["live"]) == 0, "%s: the shared 240 live cap held at every step" % MODE_NAMES[mode])
		check(int(tally["tick"]) == 0, "%s: at most max_spawns_per_tick arrivals per step" % MODE_NAMES[mode])
		check(int(tally["early"]) == 0, "%s: no health scaling or elite before 240 REAL s" % MODE_NAMES[mode])
		check(int(tally["locked"]) == 0, "%s: no enemy arrives before its stage unlocks on the pacing clock" % MODE_NAMES[mode])
		check(model.spawned_total > 0 and model.points_spent > 0.0, "%s: the simulation produced arrivals" % MODE_NAMES[mode])
		check(int(peaks.get(&"carrion_vulture", 0)) >= 1 and int(peaks.get(&"burrowing_scorpion", 0)) >= 1,
			"%s: both specialists were present at some point" % MODE_NAMES[mode])
		check(int(peaks.get(&"bloated", 0)) >= 1 and int(peaks.get(&"jackal", 0)) >= 1, "%s: Bloated and Jackals were present" % MODE_NAMES[mode])
		var second := _simulate(mode, seed_value, minf(120.0, MODE_SECONDS[mode]), func(_e: float, _p: Array[Dictionary], _t: int, _l: Dictionary, _m: SpawnBudget) -> void: pass)
		var reference := _simulate(mode, seed_value, minf(120.0, MODE_SECONDS[mode]), func(_e: float, _p: Array[Dictionary], _t: int, _l: Dictionary, _m: SpawnBudget) -> void: pass)
		check(second.to_snapshot() == reference.to_snapshot() and second.spawned_by_id == reference.spawned_by_id,
			"%s: the seeded simulation is reproducible" % MODE_NAMES[mode])
	# Survive 5 Min doubles only the pacing curve: same real time, more points.
	var endless_total := _simulate(0, 101, 120.0, func(_e: float, _p: Array[Dictionary], _t: int, _l: Dictionary, _m: SpawnBudget) -> void: pass)
	var five_total := _simulate(1, 101, 120.0, func(_e: float, _p: Array[Dictionary], _t: int, _l: Dictionary, _m: SpawnBudget) -> void: pass)
	print("MIX FIRST120 endless_points=%.1f survival5_points=%.1f" % [endless_total.points_earned, five_total.points_earned])
	check(five_total.points_earned > endless_total.points_earned, "Survive 5 Min earns more points in its first 120 real s")


# ----------------------------------------------------------------- limits --

func _test_limits() -> void:
	begin("limits")
	var scorpion := load(SCORPION) as EnemyDefinition
	var vulture := load(VULTURE) as EnemyDefinition
	var jackal := load(JACKAL) as EnemyDefinition
	var bloated := load(BLOATED) as EnemyDefinition
	var budget := SpecialistAttackBudget.new()
	check(budget.capacity == 2, "the shared specialist budget holds 2 committed attacks")
	check(scorpion.special_attack != null and scorpion.special_attack.sanitized().max_concurrent == 2,
		"Scorpions may hold both slots (kind limit 2)")
	check(vulture.special_attack != null and vulture.special_attack.sanitized().max_concurrent == 1,
		"Vultures hold at most one slot (kind limit 1)")
	check(jackal.charge_attack != null and jackal.charge_attack.sanitized().max_concurrent_attackers == 3,
		"Jackal charges use their OWN tree group limit (3), not the shared budget")
	print("LIMITS committed_specialists<=%d jackal_charges<=%d worst_case_committed_lanes_and_circles=%d (independent limits add up)"
		% [budget.capacity, jackal.charge_attack.sanitized().max_concurrent_attackers,
		budget.capacity + jackal.charge_attack.sanitized().max_concurrent_attackers])
	check(scorpion.max_alive == 3 and vulture.max_alive == 2 and jackal.max_alive == 6 and bloated.max_alive == 8,
		"ordinary per-type live caps 3 / 2 / 6 / 8 (Scorpion / Vulture / Jackal / Bloated)")
	var puddle := bloated.death_hazard.sanitized()
	check(puddle.cap_priority == 0 and puddle.max_concurrent == 6, "Bloated puddle: priority 0, at most 6 live")
	var puddle_life := puddle.warning_seconds + puddle.active_seconds + puddle.fade_seconds
	check(is_equal_approx(puddle_life, 7.2), "a puddle node lives 0.6 + 6.0 + 0.6 = 7.2 active seconds")
	var slam := (load(BOSS_SLAM) as HazardDefinition).sanitized()
	var pulse := (load(BOSS_PULSE) as HazardDefinition).sanitized()
	var pool := (load(SAINT_POOL) as HazardDefinition).sanitized()
	check(slam.cap_priority == 1 and pulse.cap_priority == 1 and pool.cap_priority == 1, "boss slam/pulse/Saint pool markers: priority 1")
	check(slam.cap_priority > puddle.cap_priority, "boss markers outrank puddles at the node cap")
	var boss := load(ABOMINATION_BOSS) as BossDefinition
	var pulses := 0
	for pattern in boss.patterns:
		if pattern != null and pattern.pulse_hazard != null:
			pulses = maxi(pulses, pattern.sanitized().pulse_count)
	check(pulses == 6, "a Plague Slam requests 1 slam + 6 pulse markers")
	var hazard_cap := 12
	check(1 + pulses + puddle.max_concurrent > hazard_cap,
		"worst case slam(1)+pulses(6)+puddles(6) = 13 > the 12-node cap: puddles MUST be the ones evicted (real-arena hazards section)")
	var tuning := (load(PURSUER_TUNING) as PursuerTuning).sanitized()
	var ring_pieces := tuning.ring_radii.size() * tuning.ring_gaps_per_ring
	check(ring_pieces == 6 and tuning.furrow_segments == 5, "Pursuer pieces per attack: ring 6, furrow 5, cleave 1")
	var escalation := (load(ESCALATION) as AbominationEscalation).sanitized()
	check(escalation.piece_count() == 6, "Grave Quake: 6 pieces")
	check(maxi(ring_pieces, escalation.piece_count()) + puddle.max_concurrent == hazard_cap,
		"worst shipped priority-2 attack (6) + 6 puddles = exactly the 12-node cap")
	check(ring_pieces < hazard_cap and escalation.piece_count() < hazard_cap and 1 + pulses < hazard_cap,
		"no single shipped boss attack alone fills the node cap (a puddle can never evict a boss marker)")
	check(DirectorRules.SHIPPED_MAX_LIVE_ENEMIES == 240 and director_rules().sanitized().max_live_enemies == 240, "the shared 240 actor ceiling")
	var bosses := load("res://data/run/standard_boss_rules.tres") as BossEventRules
	check(is_equal_approx(bosses.boss_income_scale, 0.45) and bosses.boss_live_cap == 36,
		"relief during a boss event: income x0.45, ordinary live cap 36")
	print("RELIEF boss_income=%.2f boss_live_cap=%d (timeline: vulture wave income x0.5; runner ring holds arrivals during its warning)"
		% [bosses.boss_income_scale, bosses.boss_live_cap])


# ----------------------------------------------------------------- purity --

func _test_purity() -> void:
	begin("purity")
	for path: String in PURE_SCRIPTS:
		var text := FileAccess.get_file_as_string(path)
		var code := PackedStringArray()
		for line in text.split("\n"):
			var stripped := line.strip_edges()
			if stripped.begins_with("#"):
				continue
			var hash_at := line.find(" #")
			code.append(line.substr(0, hash_at) if hash_at >= 0 else line)
		var joined := "\n".join(code)
		var named := ""
		for autoload: String in AUTOLOADS:
			if joined.contains(autoload + "."):
				named = autoload
		check(not text.is_empty() and named.is_empty(), "%s names no autoload%s" % [path.get_file(),
			"" if named.is_empty() else " (found %s)" % named])
