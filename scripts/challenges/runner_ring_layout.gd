class_name RunnerRingLayout
extends RefCounted

# ---------------------------------------------------------------------------
# RunnerRingLayout: the bounded, incremental placement plan of ONE Endless
# Runner ring (RunnerRingEncounter). All world access goes through a
# SiteProbe (one native query per call, counted); nothing scans the scene,
# no navigation is built and nothing is spawned here.
#
# GEOMETRY (frozen at begin(); the centre is the player's feet then)
#   gap         ONE deliberate opening of gap_degrees centred on gap_angle.
#               No slot is ever planned (or re-planned) inside it.
#   radius      max(ring_radius, count * min_slot_spacing / (TAU - gap)),
#               clamped to max_radius. Shipped: 24/32/40 Runners on 11 m
#               (spacing 2.52 / 1.89 / 1.51 m between neighbouring slots).
#   slot i      nominal angle gap_angle + gap/2 + step * (i + 0.5), with
#               step = (TAU - gap) / count, so the ring is evenly spaced on
#               the remaining arc and both gap edges sit half a step away.
#
# STAGES (step() spends at most `budget` queries per call; resumes later)
#   GAP    up to GAP_CANDIDATES lane directions (from a seeded start angle,
#          evenly around the circle). A lane is valid when its end point
#          (radius + escape_margin out) lies inside the area bounds, has
#          floor, and a PLAYER-SIZED sphere (escape_probe_radius) sweeps from
#          the centre to it without touching scenery (SiteProbe.path_clear).
#          No valid lane -> FAILED (a ring with no reachable exit defers).
#   SLOTS  each slot tries its nominal point, then up to slot_alternates
#          alternates on its own spoke: radius + RADIAL_SHIFT, radius -
#          RADIAL_SHIFT (1.8 m: a shipped cactus collider is 1.0 m wide plus
#          the 0.6 m slot probe, and its 0.38 m offset means one of the two
#          sides always clears a cactus standing on the nominal point), then
#          angle + step/2 at radius + 2 * RADIAL_SHIFT. The innermost
#          candidate stays ring_radius - 1.8 m (9.2 m shipped) from the
#          centre, far outside contact range. A
#          candidate needs: outside the gap, inside the bounds (WALL_MARGIN),
#          reserved_clearance from every reserved event space, MIN_SLOT_GAP
#          from its planned neighbours, floor (one ray) and a scenery-free
#          cylinder of slot_probe_radius (one shape query). A slot without a
#          valid candidate -> FAILED (the whole attempt defers; the frozen
#          count is never silently shrunk at planning time).
#
# SPAWN-TIME CHECKS (called by the encounter, bounded per frame)
#   revalidate()  player clearance (math), bounds and scenery (one query)
#   replan()      at most REPLAN_CANDIDATES alternates on the same arc
#                 segment (radius +/- RADIAL_SHIFT, then +/- step/3 combined
#                 with them; never in the gap, never within
#                 slot_player_clearance of the player), floor + clearance
#                 each; null when none fits (the slot is then dropped).
# ---------------------------------------------------------------------------

enum Stage { IDLE, GAP, SLOTS, DONE, FAILED }

const GAP_CANDIDATES := 8
const WALL_MARGIN := 1.5
const MIN_SLOT_GAP := 0.9
const QUERIES_PER_CANDIDATE := 2
const REPLAN_CANDIDATES := 4
const RADIAL_SHIFT := 1.8

var rules: RunnerRingRules
var stage: Stage = Stage.IDLE
var center := Vector3.ZERO
var count: int = 0
var radius: float = 11.0
var gap_angle: float = 0.0
var gap_half: float = 0.0
var step_angle: float = 0.0
var escape_end := Vector3.ZERO
var slots: Array[Vector3] = []
var failure: String = ""
# Diagnostics: queries spent by this plan and the frames it took.
var queries: int = 0
var frames: int = 0
var max_frame_queries: int = 0
var candidates_tried: int = 0

var _bounds := Rect2()
var _reserved: Array = []
var _gap_start: float = 0.0
var _gap_try: int = 0
var _slot_index: int = 0
var _candidate: int = 0


func begin(ring_center: Vector3, ring_count: int, ring_rules: RunnerRingRules, bounds: Rect2, reserved: Array,
		start_angle: float) -> void:
	rules = ring_rules
	center = ring_center
	count = clampi(ring_count, 1, RunnerRingRules.MAX_RING_COUNT)
	gap_half = deg_to_rad(rules.gap_degrees) * 0.5
	var arc := TAU - gap_half * 2.0
	radius = clampf(maxf(rules.ring_radius, float(count) * rules.min_slot_spacing / arc), rules.ring_radius,
		rules.max_radius)
	step_angle = arc / float(count)
	_bounds = bounds
	_reserved = reserved.duplicate()
	_gap_start = start_angle if is_finite(start_angle) else 0.0
	_gap_try = 0
	_slot_index = 0
	_candidate = 0
	slots.clear()
	failure = ""
	queries = 0
	frames = 0
	max_frame_queries = 0
	candidates_tried = 0
	stage = Stage.GAP


func is_finished() -> bool:
	return stage == Stage.DONE or stage == Stage.FAILED


func succeeded() -> bool:
	return stage == Stage.DONE


func step(probe: SiteProbe, budget: int) -> bool:
	# Spend at most `budget` queries; true once DONE or FAILED.
	if is_finished() or stage == Stage.IDLE:
		return is_finished()
	frames += 1
	var start := probe.queries
	# Evaluations are bounded too (an unbound probe answers without queries).
	var evaluations := 0
	var max_evaluations := maxi(budget, 1) * 2
	while not is_finished() and evaluations < max_evaluations:
		if probe.queries - start + QUERIES_PER_CANDIDATE > budget:
			break
		evaluations += 1
		if stage == Stage.GAP:
			_try_gap(probe)
		else:
			_try_slot(probe)
	var spent := probe.queries - start
	queries += spent
	max_frame_queries = maxi(max_frame_queries, spent)
	return is_finished()


func _try_gap(probe: SiteProbe) -> void:
	if _gap_try >= GAP_CANDIDATES:
		_fail("no reachable escape lane through any gap direction")
		return
	var angle := _gap_start + TAU * float(_gap_try) / float(GAP_CANDIDATES)
	_gap_try += 1
	candidates_tried += 1
	var end := RingTelegraph.ring_point(center, angle, radius + rules.escape_margin, center.y)
	if AreaBounds.is_bounded(_bounds) and not AreaBounds.contains(_bounds, end, WALL_MARGIN):
		return
	if not probe.path_clear(center, end, rules.escape_probe_radius):
		return
	var ground: Variant = probe.floor_at(end)
	if not (ground is Vector3):
		return
	gap_angle = angle
	escape_end = ground
	stage = Stage.SLOTS


func _try_slot(probe: SiteProbe) -> void:
	if _slot_index >= count:
		stage = Stage.DONE
		return
	if _candidate > rules.slot_alternates:
		_fail("slot %d has no safe point" % _slot_index)
		return
	var point := candidate_point(_slot_index, _candidate)
	_candidate += 1
	candidates_tried += 1
	var ground: Variant = _evaluate(probe, point, slots, true)
	if ground is Vector3:
		slots.append(ground)
		_slot_index += 1
		_candidate = 0
		if _slot_index >= count:
			stage = Stage.DONE


func nominal_angle(index: int) -> float:
	return gap_angle + gap_half + step_angle * (float(index) + 0.5)


func candidate_point(index: int, candidate: int) -> Vector3:
	# 0 nominal, 1 radius + shift, 2 radius - shift, 3 angle + step/2 at
	# radius + 2 * shift (see SLOTS).
	var angle := nominal_angle(index)
	var ring := radius
	match candidate:
		1:
			ring += RADIAL_SHIFT
		2:
			ring -= RADIAL_SHIFT
		3:
			angle += step_angle * 0.5
			ring += RADIAL_SHIFT * 2.0
	return RingTelegraph.ring_point(center, angle, ring, center.y)


func in_gap(point: Vector3) -> bool:
	# Horizontal angle of `point` around the centre lies inside the gap.
	var angle := atan2(point.z - center.z, point.x - center.x)
	return absf(angle_difference(gap_angle, angle)) < gap_half


func _evaluate(probe: SiteProbe, point: Vector3, neighbours: Array, check_neighbours: bool) -> Variant:
	# One candidate: math gates first (no query), then floor + clearance.
	if in_gap(point):
		return null
	if AreaBounds.is_bounded(_bounds) and not AreaBounds.contains(_bounds, point, WALL_MARGIN):
		return null
	for other: Variant in _reserved:
		if other is Vector3 and RingTelegraph.flat_distance(point, other) < rules.reserved_clearance:
			return null
	if check_neighbours and not neighbours.is_empty():
		if RingTelegraph.flat_distance(point, neighbours[neighbours.size() - 1]) < MIN_SLOT_GAP \
				or RingTelegraph.flat_distance(point, neighbours[0]) < MIN_SLOT_GAP:
			return null
	var ground: Variant = probe.floor_at(point)
	if not (ground is Vector3):
		return null
	if not probe.area_clear(ground, rules.slot_probe_radius):
		return null
	return ground


func revalidate(probe: SiteProbe, point: Vector3, feet: Vector3) -> bool:
	# Spawn-time check of a frozen slot (see SPAWN-TIME CHECKS).
	if RingTelegraph.flat_distance(point, feet) < rules.slot_player_clearance:
		return false
	if AreaBounds.is_bounded(_bounds) and not AreaBounds.contains(_bounds, point, WALL_MARGIN):
		return false
	return probe.area_clear(point, rules.slot_probe_radius)


func replan(probe: SiteProbe, index: int, feet: Vector3, reserved: Array) -> Variant:
	# A replacement point on the same arc segment (see SPAWN-TIME CHECKS).
	_reserved = reserved.duplicate()
	var angle := nominal_angle(index)
	var options := [Vector2(angle, radius + RADIAL_SHIFT), Vector2(angle, radius - RADIAL_SHIFT),
		Vector2(angle + step_angle / 3.0, radius + RADIAL_SHIFT), Vector2(angle - step_angle / 3.0, radius - RADIAL_SHIFT)]
	for option_index in range(mini(REPLAN_CANDIDATES, options.size())):
		var option: Vector2 = options[option_index]
		var point := RingTelegraph.ring_point(center, option.x, option.y, center.y)
		candidates_tried += 1
		if RingTelegraph.flat_distance(point, feet) < rules.slot_player_clearance:
			continue
		var ground: Variant = _evaluate(probe, point, [], false)
		if ground is Vector3:
			return ground
	return null


func _fail(reason: String) -> void:
	failure = reason
	stage = Stage.FAILED


func snapshot() -> Dictionary:
	return {"stage": Stage.keys()[stage], "count": count, "radius": snappedf(radius, 0.001),
		"gap_degrees": snappedf(rad_to_deg(gap_half * 2.0), 0.01), "gap_angle": snappedf(gap_angle, 0.0001),
		"spacing": snappedf(step_angle * radius, 0.001), "planned": slots.size(), "failure": failure,
		"queries": queries, "frames": frames, "max_frame_queries": max_frame_queries,
		"candidates": candidates_tried}
