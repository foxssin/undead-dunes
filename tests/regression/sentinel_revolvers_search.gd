extends SceneTree

# ---------------------------------------------------------------------------
# SENTINEL REVOLVERS SEARCH (package 3b, docs/PASSIVES.md "Search fairness";
# Rules SEARCH FAIRNESS): the REAL SentinelRevolversEffect in a small real
# physics world (the project's physics engine, the root viewport's space),
# stepped explicitly with 0.05 s (Rules.MAX_STEP) advances. Targets are the
# QA fixture tests/fixtures/sentinel_target.gd (enemy hit layer, the Enemy
# damage interface). Worker-written; the coordinator imports and executes it.
#
#   starvation  hero at 0, a wall at (1.7, 1, 0) box (0.2, 3, 3), 16 hidden
#               targets right behind it and ONE visible target at (0, 0, 4):
#               the LOS budget must not be spent on the same hidden bodies
#               forever (regression of the confirmed QA starvation: 0 shots
#               in 240 advances before the fix)
#   supported300 the supported density: 299 hidden bodies behind the wall +
#               ONE visible target (300): reached within the documented paging
#               bound, kept being reached for 12 s (no refusal cycle), no
#               entry dropped; then wall removal recovery and player-move
#               pruning at that density
#   innerpage   the confirmed round-3 SAME-PAGE starvation: 16 hidden targets
#               behind the wall and the ONE visible target INSIDE the same
#               first ring query (0, 0, 2.4), so 17 > 8 candidates exhaust the
#               ray budget in every search (before the fix: 0 shots in 12 s,
#               the untested target deferred and expiring with its page); and
#               the same page with the target sorted LAST (0, 0, 2.9). The
#               deferred target must be TESTED (pending queue), within 3
#               searches, and keep being shot
#   inner300    299 hidden + 1 visible INSIDE the saturated ring-1 pages
#               (300): reached within the documented pending-queue bound
#   saturated   96 hidden targets (a FULL 32-result query on every ring) and
#               ONE visible target beyond them (ring 3): reached within the
#               bounded queries / rays, nothing hidden is ever hit
#   recovery    a refused target that walks into the open is shot at once; a
#               removed wall frees the hidden targets within the documented
#               memory; a player move > 1 m drops every refusal
#   ordinary    no full query: the nearest visible target is still chosen
#               (no reject memory), revolvers alternate; rank III still
#               covers two different targets every tick
#   paging      150 undamageable bodies saturate every ring query; the one
#               valid target is reached through the bounded RID exclusion
#   lifecycle   travel / close clear the refusal memory; snapshot keys
#
# Summary: "SENTINEL REVOLVERS SEARCH checks=N failures=M sections=K/9";
# exit 1 on any failure. No profile, settings or file is touched.
# Run: <godot_console.exe> --headless --path . --audio-driver Dummy \
#          --script res://tests/regression/sentinel_revolvers_search.gd
# ---------------------------------------------------------------------------

const Rules := preload("res://scripts/passives/sentinel_revolvers_rules.gd")
const Effect := preload("res://scripts/passives/sentinel_revolvers_effect.gd")
const Target := preload("res://tests/fixtures/sentinel_target.gd")
const STEP := 0.05
const SECTION_MINIMUMS := {"starvation": 12, "supported300": 16, "innerpage": 16, "inner300": 10, "saturated": 12,
	"recovery": 9, "ordinary": 9, "paging": 9, "lifecycle": 5}

var checks := 0
var failures := 0
var section := ""
var section_counts := {}
var sections_complete := 0
var stage: Node3D
var hero: Node3D
var effect: Effect
var space: PhysicsDirectSpaceState3D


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
	begin_section("starvation")
	await _setup()
	await _test_starvation()
	_teardown()
	end_section()
	begin_section("supported300")
	await _setup()
	await _test_supported300()
	_teardown()
	end_section()
	begin_section("innerpage")
	await _setup()
	await _test_innerpage(Vector3(0.0, 0.0, 2.4), "target at 2.4 m")
	_teardown()
	await _setup()
	await _test_innerpage(Vector3(0.0, 0.0, 2.9), "target sorted LAST")
	_teardown()
	end_section()
	begin_section("inner300")
	await _setup()
	await _test_inner300()
	_teardown()
	end_section()
	begin_section("saturated")
	await _setup()
	await _test_saturated()
	_teardown()
	end_section()
	begin_section("recovery")
	await _setup()
	await _test_recovery()
	_teardown()
	end_section()
	begin_section("ordinary")
	await _setup()
	await _test_ordinary()
	_teardown()
	end_section()
	begin_section("paging")
	await _setup()
	await _test_paging()
	_teardown()
	end_section()
	begin_section("lifecycle")
	await _setup()
	await _test_lifecycle()
	_teardown()
	end_section()
	await physics_frame
	print("SENTINEL REVOLVERS SEARCH checks=%d failures=%d sections=%d/%d" % [checks, failures, sections_complete,
		SECTION_MINIMUMS.size()])
	quit(0 if failures == 0 and sections_complete == SECTION_MINIMUMS.size() else 1)


# ---------------------------------------------------------------- helpers --

func _setup() -> void:
	stage = Node3D.new()
	stage.name = "SentinelSearchStage"
	root.add_child(stage)
	hero = Node3D.new()
	hero.name = "SearchHero"
	stage.add_child(hero)
	hero.global_position = Vector3.ZERO
	effect = Effect.new()
	effect.setup(RunFlow.new(), hero, Callable(), null)
	space = stage.get_world_3d().direct_space_state
	await physics_frame


func _teardown() -> void:
	if effect != null:
		effect.close()
	effect = null
	if stage != null and is_instance_valid(stage):
		stage.free()
	stage = null
	hero = null


func add_target(at: Vector3, damageable: bool = true) -> StaticBody3D:
	var body: StaticBody3D = Target.new(damageable)
	stage.add_child(body)
	body.global_position = at
	return body


func add_wall(center: Vector3, size: Vector3) -> StaticBody3D:
	var body := StaticBody3D.new()
	body.name = "SearchWall"
	body.collision_layer = 1
	body.collision_mask = 0
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = size
	shape.shape = box
	body.add_child(shape)
	stage.add_child(body)
	body.global_position = center
	return body


func advance_for(seconds: float, rank: int, until_shots: int = -1) -> float:
	# Real physics frames, one explicit 0.05 s advance each. Returns the
	# effect seconds until `until_shots` shots were fired (INF: never), or
	# `seconds` when no stop count was given.
	var count := int(ceilf(seconds / STEP - 0.0001))
	for index in range(count):
		await physics_frame
		effect.advance(STEP, rank, space)
		if until_shots >= 0 and effect.shots_fired >= until_shots:
			return float(index + 1) * STEP
	return seconds if until_shots < 0 else INF


func damage_on(bodies: Array[StaticBody3D]) -> float:
	var total := 0.0
	for body in bodies:
		total += float(body.get("damage_taken")) + float(body.get("hits_taken"))
	return total


func last_target() -> int:
	var log_entries: Array[Dictionary] = effect.fire_log()
	return int(log_entries[log_entries.size() - 1]["target"]) if not log_entries.is_empty() else 0


func budgets(label: String) -> void:
	check(effect.max_tick_shapes <= Rules.SEARCH_RINGS, "%s: at most %d shape queries per search (%d)" % [label,
		Rules.SEARCH_RINGS, effect.max_tick_shapes])
	check(effect.max_tick_rays <= Rules.LOS_RAY_BUDGET + Rules.REVOLVERS, "%s: at most %d rays per search (%d)" % [label,
		Rules.LOS_RAY_BUDGET + Rules.REVOLVERS, effect.max_tick_rays])
	check(effect.max_refusals <= Rules.MAX_REFUSALS and effect.max_excluded <= Rules.MAX_QUERY_EXCLUDE
		and effect.max_candidates <= Rules.CANDIDATE_BUDGET * Rules.SEARCH_RINGS,
		"%s: bounded memory (%d refusals, %d excluded RIDs, %d candidates)" % [label, effect.max_refusals,
			effect.max_excluded, effect.max_candidates])


func grid_point(index: int, columns: int, x0: float, z0: float, dx: float, dz: float) -> Vector3:
	var row := floorf(float(index) / float(columns))
	return Vector3(x0 + dx * float(index % columns), 0.0, z0 + dz * row)


func hidden_row(count: int, columns: int, x0: float, z0: float, dx: float, dz: float,
		damageable: bool = true) -> Array[StaticBody3D]:
	var result: Array[StaticBody3D] = []
	for index in range(count):
		result.append(add_target(grid_point(index, columns, x0, z0, dx, dz), damageable))
	return result


# ------------------------------------------------------------- starvation --

func _test_starvation() -> void:
	add_wall(Vector3(1.7, 1.0, 0.0), Vector3(0.2, 3.0, 3.0))
	var hidden := hidden_row(16, 4, 2.1, -0.15, 0.1, 0.1)
	var visible_target := add_target(Vector3(0.0, 0.0, 4.0))
	await physics_frame
	var first: float = await advance_for(1.0, 0, 1)
	check(first <= 0.6, "the visible target behind 16 hidden ones is shot within 0.6 s (%.2f s; before the fix: never)" % first)
	check(last_target() == visible_target.get_instance_id(), "the first shot aims at the visible target")
	check(effect.refusals_recorded >= Rules.LOS_RAY_BUDGET and effect.refusal_count() >= Rules.LOS_RAY_BUDGET,
		"blocked lines were remembered (%d)" % effect.refusals_recorded)
	await advance_for(12.0 - first, 0)
	check(effect.shots_fired >= 8, "the visible target keeps being shot for 12 s (%d shots)" % effect.shots_fired)
	check(float(visible_target.get("damage_taken")) > 0.0 and effect.hits_confirmed >= 6,
		"the shots arrive (%d hits)" % effect.hits_confirmed)
	check(is_zero_approx(damage_on(hidden)) and effect.wall_stops == 0, "nothing behind the wall is ever hit or shot at")
	check(effect.hits_attempted == int(visible_target.get("hits_taken")), "every hit landed on the visible target")
	check(effect.dry_ticks <= 3 * (effect.ticks + 1), "few dry searches per shot (%d dry / %d ticks)" % [effect.dry_ticks,
		effect.ticks])
	# Remembered bodies are EXCLUDED from the broadphase query itself, so a
	# later search never even sees them (no refusal skip is needed): the
	# evidence is the memory, the excluding queries and the shots above.
	check(effect.refusals_recorded + effect.deferrals_recorded >= hidden.size() and effect.paged_queries > 0
		and effect.max_excluded >= hidden.size(),
		"every hidden body was remembered and later queries excluded them (%d refused + %d deferred, %d paged queries, %d RIDs)"
		% [effect.refusals_recorded, effect.deferrals_recorded, effect.paged_queries, effect.max_excluded])
	check(effect.los_blocked >= Rules.LOS_RAY_BUDGET and effect.hits_confirmed * 2 >= effect.shots_fired,
		"rays were refused behind the wall, yet the visible target kept progressing (%d blocked, %d hits / %d shots)"
		% [effect.los_blocked, effect.hits_confirmed, effect.shots_fired])
	budgets("16 hidden")


# ------------------------------------------------------------ supported300 --

func _test_supported300() -> void:
	# The supported density: 299 hidden bodies right behind the wall (one
	# 32-result page of them per ring-1 query) + ONE visible target in the
	# open = 300 bodies (the regression of the confirmed QA starvation at 300:
	# 0 shots in 12 s with the 1.5 s refusal memory cycling forever).
	var wall := add_wall(Vector3(1.7, 1.0, 0.0), Vector3(0.2, 3.0, 3.0))
	var hidden: Array[StaticBody3D] = []
	for index in range(Rules.SUPPORTED_DENSITY - 1):
		hidden.append(add_target(Vector3(2.1 + float(index) * 0.002, 0.0, float(index % 3 - 1) * 0.15)))
	var visible_target := add_target(Vector3(0.0, 0.0, 4.0))
	await physics_frame
	check(Rules.MAX_REFUSALS >= Rules.SUPPORTED_DENSITY, "the memory bound holds the whole supported crowd (%d >= %d)"
		% [Rules.MAX_REFUSALS, Rules.SUPPORTED_DENSITY])
	var pages := ceilf(float(Rules.SUPPORTED_DENSITY) / float(Rules.CANDIDATE_BUDGET)) + float(Rules.SEARCH_RINGS)
	var page_bound := pages * Rules.SEARCH_RETRY + STEP * 2.0
	check(page_bound < Rules.REFUSAL_MEMORY, "the documented paging bound lies inside the memory (%.2f s < %.2f s)"
		% [page_bound, Rules.REFUSAL_MEMORY])
	var first: float = await advance_for(3.0, 0, 1)
	check(first <= page_bound, "299 hidden + 1 visible: the visible one is shot within the paging bound (%.2f s <= %.2f s)"
		% [first, page_bound])
	check(last_target() == visible_target.get_instance_id(), "the first shot aims at the visible target")
	check(effect.full_queries >= 1 and effect.deferred_pages >= 2 and effect.deferrals_recorded >= Rules.CANDIDATE_BUDGET,
		"full queries were paged past (%d full, %d pages, %d deferred)" % [effect.full_queries, effect.deferred_pages,
			effect.deferrals_recorded])
	check(effect.refusals_dropped == 0 and effect.max_refusals >= hidden.size()
		and effect.refusals_recorded + effect.deferrals_recorded >= hidden.size(),
		"every hidden body was remembered, none dropped by the bound (%d max, %d dropped)" % [effect.max_refusals,
			effect.refusals_dropped])
	await advance_for(6.0 - first, 0)
	var half_shots := effect.shots_fired
	await advance_for(6.0, 0)
	check(effect.shots_fired >= 4, "the visible target keeps being shot for 12 s (%d shots)" % effect.shots_fired)
	check(effect.shots_fired - half_shots >= 2, "no refusal cycle: still shot in the second 6 s (%d)"
		% (effect.shots_fired - half_shots))
	check(effect.hits_confirmed >= 3 and effect.hits_attempted == int(visible_target.get("hits_taken")),
		"the shots arrive, every hit on the visible target (%d hits)" % effect.hits_confirmed)
	check(is_zero_approx(damage_on(hidden)) and effect.wall_stops == 0, "nothing behind the wall is ever hit or shot at")
	# Deferred bodies are PENDING (no timer): they leave the queue by being
	# tested, so the queue must shrink while the target keeps being shot.
	check(effect.deferrals_tested >= Rules.PENDING_RAY_RESERVE and effect.pending_count() < effect.max_pending
		and effect.refusal_count() <= Rules.MAX_REFUSALS,
		"the pending queue receives rays and shrinks (%d tested, %d of max %d pending, %d held)" % [effect.deferrals_tested,
			effect.pending_count(), effect.max_pending, effect.refusal_count()])
	budgets("300 bodies")
	# Recovery: the visible target leaves the range, the wall disappears: a
	# formerly hidden body is shot within the memory (+ interval + retry).
	visible_target.global_position = Vector3(0.0, 0.0, -40.0)
	wall.free()
	await physics_frame
	var shots_before := effect.shots_fired
	var freed_after: float = await advance_for(4.0, 0, shots_before + 1)
	check(freed_after <= Rules.REFUSAL_MEMORY + Rules.BASE_INTERVAL + Rules.SEARCH_RETRY + STEP * 2.0,
		"a removed wall frees the 299 remembered bodies within the memory (%.2f s)" % freed_after)
	var reached := false
	for body in hidden:
		reached = reached or last_target() == body.get_instance_id()
	check(reached, "the shot aims at a formerly hidden body")
	# Pruning: a new wall, then a player move > 1 m drops every entry.
	add_wall(Vector3(1.7, 1.0, 0.0), Vector3(0.2, 3.0, 8.0))
	await physics_frame
	await advance_for(2.0, 0)
	var pruned_before := effect.refusals_pruned
	var held_before := effect.refusal_count()
	var blocked_before := effect.los_blocked
	shots_before = effect.shots_fired
	hero.global_position = Vector3(-1.2, 0.0, 0.0)
	await physics_frame
	await advance_for(0.15, 0)
	check(held_before >= Rules.CANDIDATE_BUDGET and effect.refusals_pruned - pruned_before >= held_before,
		"a player move of 1.2 m dropped every remembered body (%d of %d)" % [effect.refusals_pruned - pruned_before,
			held_before])
	check(effect.los_blocked > blocked_before and effect.refusal_count() >= 1 and effect.shots_fired == shots_before,
		"the lines are re-tested from the new place (still hidden: no shot)")


# -------------------------------------------------------------- innerpage --

func _test_innerpage(target_at: Vector3, label: String) -> void:
	# The visible target is INSIDE the same first ring query as the hidden
	# bodies (one page of 17 > 8 rays): every search exhausts its rays.
	add_wall(Vector3(1.7, 1.0, 0.0), Vector3(0.2, 3.0, 3.0))
	var hidden := hidden_row(16, 4, 2.1, -0.15, 0.1, 0.1)
	var visible_target := add_target(target_at)
	var key := visible_target.get_instance_id()
	await physics_frame
	var flat := Vector2(target_at.x, target_at.z).length()
	check(flat <= Rules.INNER_RINGS[0] + 0.6 and hidden.size() + 1 > Rules.LOS_RAY_BUDGET,
		"%s: one inner page holds the target AND %d hidden bodies (%d candidates > %d rays)" % [label, hidden.size(),
			hidden.size() + 1, Rules.LOS_RAY_BUDGET])
	var first: float = await advance_for(12.0, 0, 1)
	var bound := 3.0 * Rules.SEARCH_RETRY + STEP * 2.0
	check(first <= bound, "%s: the untested target of the saturated page is TESTED and shot within 3 searches (%.2f s <= %.2f s; before the fix: never)"
		% [label, first, bound])
	check(last_target() == key, "%s: the first shot aims at the visible target" % label)
	check(effect.los_budget_exhausted > 0 and effect.deferrals_recorded >= 1 and effect.deferrals_tested >= Rules.LOS_RAY_BUDGET,
		"%s: the budget really ran out, the page was deferred and its pending bodies received rays (%d exhausted, %d deferred, %d tested)"
		% [label, effect.los_budget_exhausted, effect.deferrals_recorded, effect.deferrals_tested])
	check(not effect.is_pending(key) and not effect.is_refused(key) and effect.max_pending <= hidden.size() + 1,
		"%s: the target left the queue by its clear test (max %d pending)" % [label, effect.max_pending])
	await advance_for(12.0 - first, 0)
	check(effect.shots_fired >= 8, "%s: the visible target keeps being shot for 12 s (%d shots)" % [label, effect.shots_fired])
	check(effect.hits_confirmed >= 6 and effect.hits_attempted == int(visible_target.get("hits_taken")),
		"%s: the shots arrive, every hit on the visible target (%d hits)" % [label, effect.hits_confirmed])
	check(is_zero_approx(damage_on(hidden)) and effect.wall_stops == 0, "%s: nothing behind the wall is ever hit or shot at"
		% label)
	check(effect.dry_ticks <= 3 * (effect.ticks + 1), "%s: few dry searches per shot (%d dry / %d ticks)" % [label,
		effect.dry_ticks, effect.ticks])
	budgets(label)


# --------------------------------------------------------------- inner300 --

func _test_inner300() -> void:
	# 299 hidden bodies + ONE visible target that lies INSIDE the saturated
	# ring-1 pages (300): it may be deferred untested in any page, so it must
	# be reached through the pending queue within the documented bound.
	add_wall(Vector3(1.7, 1.0, 0.0), Vector3(0.2, 3.0, 3.0))
	var hidden: Array[StaticBody3D] = []
	for index in range(Rules.SUPPORTED_DENSITY - 1):
		hidden.append(add_target(Vector3(2.1 + float(index) * 0.002, 0.0, float(index % 3 - 1) * 0.15)))
	var visible_target := add_target(Vector3(0.0, 0.0, 2.5))
	await physics_frame
	check(2.5 <= Rules.INNER_RINGS[0] + 0.6, "the target lies inside the saturated first ring query")
	var pages := ceilf(float(Rules.SUPPORTED_DENSITY) / float(Rules.CANDIDATE_BUDGET)) + float(Rules.SEARCH_RINGS)
	var queue := ceilf(float(Rules.SUPPORTED_DENSITY - 1) / float(Rules.PENDING_RAY_RESERVE))
	var bound := (pages + queue) * Rules.SEARCH_RETRY + STEP * 2.0
	var first: float = await advance_for(bound + 1.0, 0, 1)
	check(first <= bound, "299 hidden + 1 visible in the same pages: shot within the pending-queue bound (%.2f s <= %.2f s)"
		% [first, bound])
	check(last_target() == visible_target.get_instance_id(), "the first shot aims at the visible target")
	check(effect.full_queries >= 1 and effect.deferrals_tested >= Rules.PENDING_RAY_RESERVE and effect.refusals_dropped == 0,
		"full pages were deferred and then tested, nothing dropped (%d full, %d tested)" % [effect.full_queries,
			effect.deferrals_tested])
	var shots_before := effect.shots_fired
	await advance_for(6.0, 0)
	check(effect.shots_fired - shots_before >= 3, "it keeps being shot (%d shots in 6 s)" % (effect.shots_fired - shots_before))
	check(effect.hits_confirmed >= 2 and effect.hits_attempted == int(visible_target.get("hits_taken")),
		"the shots arrive, every hit on the visible target (%d hits)" % effect.hits_confirmed)
	check(is_zero_approx(damage_on(hidden)) and effect.wall_stops == 0, "nothing behind the wall is ever hit or shot at")
	budgets("300 same-page bodies")


# -------------------------------------------------------------- saturated --

func _test_saturated() -> void:
	add_wall(Vector3(1.7, 1.0, 0.0), Vector3(0.2, 3.0, 7.0))
	var hidden := hidden_row(96, 8, 2.0, -1.1, 0.1, 0.2)
	# Added LAST, beyond every hidden body (ring 3).
	var beyond := add_target(Vector3(-5.5, 0.0, 0.0))
	await physics_frame
	var first: float = await advance_for(3.0, 0, 1)
	var refusal_bound := float(Rules.MAX_REFUSALS) / float(Rules.LOS_RAY_BUDGET) * Rules.SEARCH_RETRY
	check(first <= 2.0, "96 hidden + 1 visible beyond: the visible one is shot within 2 s (%.2f s)" % first)
	check(first <= minf(Rules.REFUSAL_MEMORY, refusal_bound) + 0.2, "within the refusal memory (%.2f s)" % first)
	check(last_target() == beyond.get_instance_id(), "the shot aims at the visible target beyond")
	check(effect.full_queries >= 1, "the hidden crowd saturated the 32-result query (%d full)" % effect.full_queries)
	check(effect.paged_queries >= 1 and effect.max_excluded >= Rules.LOS_RAY_BUDGET,
		"later queries excluded the refused bodies (%d RIDs)" % effect.max_excluded)
	check(effect.refusals_dropped == 0, "no refusal was dropped by the bound")
	await advance_for(8.0 - first, 0)
	check(effect.shots_fired >= 3, "it keeps being shot while 96 hidden bodies stay (%d shots in 8 s)" % effect.shots_fired)
	check(is_zero_approx(damage_on(hidden)), "nothing hidden is ever hit")
	check(effect.hits_attempted == int(beyond.get("hits_taken")) and effect.hits_confirmed >= 2, "every hit landed beyond (%d)"
		% effect.hits_confirmed)
	budgets("96 hidden")


# --------------------------------------------------------------- recovery --

func _test_recovery() -> void:
	var wall := add_wall(Vector3(1.7, 1.0, 0.0), Vector3(0.2, 3.0, 3.0))
	var hidden := hidden_row(16, 4, 2.1, -0.15, 0.1, 0.1)
	await physics_frame
	await advance_for(1.0, 0)
	check(effect.shots_fired == 0 and effect.refusal_count() == hidden.size(), "only hidden targets: no shot, all %d refused (%d)"
		% [hidden.size(), effect.refusal_count()])
	# A refused target walks into the open: the refusal is dropped at once.
	var walker := hidden[0]
	walker.global_position = Vector3(0.0, 0.0, -3.5)
	await physics_frame
	var moved_after: float = await advance_for(1.0, 0, 1)
	check(moved_after <= 0.35, "a refused target that moved into the open is shot promptly (%.2f s)" % moved_after)
	check(last_target() == walker.get_instance_id() and not effect.is_refused(walker.get_instance_id()),
		"the moved target, no longer refused")
	walker.global_position = Vector3(0.0, 0.0, -40.0)
	# The wall disappears: the remaining hidden targets are reached within the
	# documented memory (+ one cadence interval + one retry).
	wall.free()
	await physics_frame
	var shots_before := effect.shots_fired
	var freed_after: float = await advance_for(4.0, 0, shots_before + 1)
	check(freed_after <= Rules.REFUSAL_MEMORY + Rules.BASE_INTERVAL + Rules.SEARCH_RETRY + STEP * 2.0,
		"a removed wall frees the refused targets within the memory (%.2f s)" % freed_after)
	var reached := false
	for body in hidden:
		reached = reached or last_target() == body.get_instance_id()
	check(reached, "the shot aims at a formerly hidden target")
	# A player move > 1 m drops every refusal at the next search.
	add_wall(Vector3(1.7, 1.0, 0.0), Vector3(0.2, 3.0, 8.0))
	await physics_frame
	await advance_for(2.0, 0)
	var pruned_before := effect.refusals_pruned
	var refused_before := effect.refusal_count()
	var blocked_before := effect.los_blocked
	hero.global_position = Vector3(-1.2, 0.0, 0.0)
	await physics_frame
	await advance_for(0.15, 0)
	check(refused_before >= Rules.LOS_RAY_BUDGET and effect.refusals_pruned - pruned_before >= refused_before,
		"a player move of 1.2 m dropped every refusal (%d of %d)" % [effect.refusals_pruned - pruned_before, refused_before])
	check(effect.los_blocked > blocked_before and effect.refusal_count() >= 1 and effect.shots_fired == shots_before + 1,
		"the lines are re-tested from the new place (still hidden: no shot)")
	budgets("recovery")


# --------------------------------------------------------------- ordinary --

func _test_ordinary() -> void:
	add_wall(Vector3(1.7, 1.0, 0.0), Vector3(0.2, 3.0, 3.0))
	var hidden := add_target(Vector3(2.2, 0.0, 0.0))
	var near := add_target(Vector3(0.0, 0.0, -2.6))
	var other := add_target(Vector3(-3.2, 0.0, 0.5))
	await physics_frame
	await advance_for(3.0, 0, 3)
	var log_entries: Array[Dictionary] = effect.fire_log()
	var all_near := log_entries.size() >= 3
	var alternating := true
	for index in range(log_entries.size()):
		all_near = all_near and int(log_entries[index]["target"]) == near.get_instance_id()
		if index > 0:
			alternating = alternating and int(log_entries[index]["revolver"]) != int(log_entries[index - 1]["revolver"])
	check(all_near, "the nearest VISIBLE target is chosen every time (the nearer hidden one is not)")
	check(alternating, "ranks 0-II still alternate the revolvers")
	check(effect.full_queries == 0 and effect.rejects_recorded == 0, "no full query: no reject memory in an ordinary scene")
	check(effect.los_blocked >= 1 and effect.is_refused(hidden.get_instance_id()), "the hidden one was refused once and remembered")
	check(is_zero_approx(float(hidden.get("hits_taken"))), "the hidden one is never hit")
	# Rank III: two different targets every tick.
	var ticks_before := effect.ticks
	var distinct_before := effect.distinct_target_ticks
	await advance_for(3.0, 3)
	var ticks := effect.ticks - ticks_before
	check(ticks >= 3 and effect.distinct_target_ticks - distinct_before == ticks,
		"rank III: different targets preferred every tick (%d / %d)" % [effect.distinct_target_ticks - distinct_before, ticks])
	check(float(other.get("damage_taken")) > 0.0 and float(near.get("damage_taken")) > 0.0, "both visible targets take damage")
	budgets("ordinary")


# ----------------------------------------------------------------- paging --

func _test_paging() -> void:
	var blockers := hidden_row(150, 10, 1.5, -1.4, 0.1, 0.2, false)
	# Added LAST (typically the last broadphase entry).
	var valid := add_target(Vector3(-2.0, 0.0, 0.0))
	await physics_frame
	var first: float = await advance_for(2.0, 0, 1)
	check(first <= Rules.REJECT_MEMORY + Rules.SEARCH_RETRY,
		"150 undamageable bodies cannot hide the valid one beyond the 32-result subset (%.2f s)" % first)
	check(last_target() == valid.get_instance_id(), "the shot aims at the valid target")
	check(effect.full_queries >= 1 and effect.rejects_recorded >= Rules.CANDIDATE_BUDGET,
		"full queries remembered their unusable bodies (%d)" % effect.rejects_recorded)
	check(effect.refusals_recorded == 0, "no ray was spent on an unusable body")
	var hits := 0
	for body in blockers:
		hits += int(body.get("hits_taken"))
	check(hits == 0, "no undamageable body was hit")
	await advance_for(3.0, 0)
	check(effect.shots_fired >= 3, "the valid target keeps being shot (%d)" % effect.shots_fired)
	budgets("150 undamageable")


# -------------------------------------------------------------- lifecycle --

func _test_lifecycle() -> void:
	add_wall(Vector3(1.7, 1.0, 0.0), Vector3(0.2, 3.0, 3.0))
	var _hidden := hidden_row(16, 4, 2.1, -0.15, 0.1, 0.1)
	await physics_frame
	await advance_for(0.5, 0)
	check(effect.refusal_count() > 0, "refusals exist (%d)" % effect.refusal_count())
	effect.reset_transient()
	check(effect.refusal_count() == 0, "area travel clears the refusal memory")
	await advance_for(0.5, 0)
	var snap := effect.snapshot()
	check(snap.has("refusals") and snap.has("max_refusals") and snap.has("refusal_skips") and snap.has("paged_queries")
		and snap.has("full_queries") and snap.has("max_excluded"), "the snapshot reports the search memory")
	check(int(snap["refusals"]) == effect.refusal_count() and int(snap["refusals"]) > 0, "rebuilt after travel")
	effect.close()
	check(effect.refusal_count() == 0 and effect.closed, "close clears it for good")
