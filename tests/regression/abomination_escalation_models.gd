extends SceneTree

# ---------------------------------------------------------------------------
# ABOMINATION ESCALATION - PURE MODELS: no scene, no node, no autoload
# identifier (only class models: AbominationEscalation, HazardShape,
# BossAttackPattern, BossDefinition, HazardDefinition). Every quake geometry
# check runs on AbominationEscalation.plan_quake(), the exact function the
# boss calls on windup entry.
#
#   tuning        shipped values, sanitized COPY, hostile/NaN/INF boundaries,
#                 the pattern copy forced to QUAKE, no shared-resource mutation
#   stage_gate    stage 1 never, stage 2..99 the SAME bounded upgrade (no
#                 compounding), disabled data, a later first_stage
#   geometry      6 ARC pieces, radii 3/6/9 +/- 0.5, two opposite gaps per ring
#                 on one axis facing the player bearing, >= 3.6 m free chord
#                 at every INNER edge, free annuli, no carpet, determinism
#   timeline      first warning 1.4 s, 0.5 s stagger, 0.35 s bands, never two
#                 bands active at once, hold == last band end
#   corridors     continuous radial corridors (body radius included) and a
#                 timed straight walk out at 4.5 / 6 / 8 m/s that crosses every
#                 ring WHILE it is active; every band point escapes in <= 0.6 m
#   wall_clip     a wall cutting the outer rings: clip carried, nothing hurts
#                 or is drawn beyond the wall, the opposite corridor stays open
#   shape_override  HazardShape.active_override: default none (Pursuer and
#                 every older piece unchanged), bounded, NaN safe
#   enums_data    appended enum values stable (QUAKE = 6, Style.QUAKE = 3), the
#                 data pattern and its overlap with the shipped charge/slam
#   shared        the shipped Abomination BossDefinition and the escalation
#                 resource are byte-for-byte the same after copies/escalation;
#                 health/XP/recovery stage scaling unchanged
#
# Run (from the project root, after a fresh import):
#   <godot_console.exe> --headless --path . --audio-driver Dummy \
#       --script res://tests/regression/abomination_escalation_models.gd
# Prints "SECTION <name>" markers, "SECTION <name> checks=N" totals and
# "ABOMINATION ESCALATION MODELS checks=N failures=M sections=K/K"; exits 1 on
# any failure or a section below its minimum ("FAIL: SECTION INCOMPLETE").
# ---------------------------------------------------------------------------

const ESCALATION_PATH := "res://data/bosses/dune_abomination_escalation.tres"
const ABOMINATION_BOSS_PATH := "res://data/bosses/dune_abomination.tres"
const PURSUER_TUNING_PATH := "res://data/bosses/gravebound_pursuer_tuning.tres"
const PLAYER_RADIUS := 0.45
# Abomination body contact capsule (1.1 + 0.05) + the player's capsule radius.
const BOSS_CONTACT_REACH := 1.6
const SECTION_MINIMUMS := {
	"tuning": 40, "stage_gate": 16, "geometry": 30, "timeline": 10, "corridors": 14, "wall_clip": 10,
	"shape_override": 10, "enums_data": 14, "shared": 14,
}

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


func near(a: float, b: float, epsilon: float = 0.0005) -> bool:
	return absf(a - b) <= epsilon


func angle_near(a: float, b: float, epsilon: float = 0.0005) -> bool:
	return absf(wrapf(a - b, -PI, PI)) <= epsilon


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	_test_tuning()
	_test_stage_gate()
	_test_geometry()
	_test_timeline()
	_test_corridors()
	_test_wall_clip()
	_test_shape_override()
	_test_enums_data()
	_test_shared()
	var complete := 0
	for name_value: String in SECTION_MINIMUMS:
		var count := int(section_counts.get(name_value, 0))
		print("SECTION %s checks=%d" % [name_value, count])
		if count < int(SECTION_MINIMUMS[name_value]):
			failures += 1
			print("FAIL: SECTION INCOMPLETE %s (%d < %d)" % [name_value, count, int(SECTION_MINIMUMS[name_value])])
		else:
			complete += 1
	print("ABOMINATION ESCALATION MODELS checks=%d failures=%d sections=%d/%d" % [checks, failures, complete,
		SECTION_MINIMUMS.size()])
	quit(0 if failures == 0 and complete == SECTION_MINIMUMS.size() else 1)


# ---------------------------------------------------------------- helpers --

func shipped() -> AbominationEscalation:
	return load(ESCALATION_PATH) as AbominationEscalation


func plan(tune: AbominationEscalation, center: Vector2, bearing: float, clip: Rect2 = Rect2()) -> Array[HazardShape]:
	return tune.plan_quake(center, bearing, clip)


func contained_by_any(pieces: Array[HazardShape], point: Vector2, margin: float = 0.0) -> bool:
	for piece in pieces:
		if piece.contains_xz(point, margin):
			return true
	return false


func active_window(tune: AbominationEscalation, piece: HazardShape) -> Vector2:
	# [start, end) of a piece's ACTIVE phase, seconds after the windup start
	# (HazardDefinition warning = first warning, + the piece's extra_warning).
	var start := tune.quake_first_warning_seconds + piece.extra_warning
	return Vector2(start, start + piece.active_override)


func escape_distance(pieces: Array[HazardShape], from: Vector2) -> float:
	# Shortest straight walk (16 headings, 5 cm steps) to a point inside NO
	# piece; INF if none within 12 m.
	var best := INF
	for heading in range(16):
		var angle := TAU * float(heading) / 16.0
		var step := Vector2(cos(angle), sin(angle))
		var walked := 0.0
		while walked <= 12.0:
			if not contained_by_any(pieces, from + step * walked):
				best = minf(best, walked)
				break
			walked += 0.05
	return best


func pattern_fields(pattern: BossAttackPattern) -> Dictionary:
	if pattern == null:
		return {}
	return {"id": pattern.id, "kind": int(pattern.kind), "weight": pattern.weight, "min": pattern.min_range,
		"max": pattern.max_range, "telegraph": pattern.telegraph_seconds, "recovery": pattern.recovery_seconds,
		"cooldown": pattern.cooldown_seconds, "charge_speed": pattern.charge_speed, "charge_distance": pattern.charge_distance,
		"pulse_count": pattern.pulse_count, "tell": pattern.telegraph_sound, "attack": pattern.attack_sound,
		"display": pattern.display_name}


func boss_fields(definition: BossDefinition) -> Dictionary:
	var patterns: Array = []
	for pattern in definition.patterns:
		patterns.append(pattern_fields(pattern))
	return {"approach": definition.approach_speed, "catch_up": definition.catch_up_speed, "turn": definition.turn_rate_degrees,
		"catch_distance": definition.catch_up_distance, "patterns": patterns, "health_growth": definition.health_growth_per_stage,
		"xp_growth": definition.xp_growth_per_stage, "recovery_shrink": definition.recovery_shrink_per_stage}


# ----------------------------------------------------------------- tuning --

func _test_tuning() -> void:
	begin("tuning")
	var source := shipped()
	check(source != null, "the shipped escalation data loads as AbominationEscalation")
	if source == null:
		return
	var before := source.snapshot()
	var pattern_before := pattern_fields(source.quake_pattern)
	var tune := source.sanitized()
	check(tune != source and tune.quake_pattern != source.quake_pattern, "sanitized() returns a COPY with a copied pattern")
	check(tune.enabled and tune.boss_id == &"dune_abomination" and tune.first_stage == 2, "enabled for the Abomination from stage 2")
	check(near(tune.speed_multiplier, 1.15) and near(tune.max_speed, 6.0), "x1.15, hard cap 6 m/s")
	check(tune.quake_radii == PackedFloat32Array([3.0, 6.0, 9.0]) and near(tune.quake_band_width, 1.0), "radii 3/6/9 m, bands 1 m")
	check(near(tune.quake_gap_meters, 3.6) and near(tune.quake_gap_offset_degrees, 0.0), "3.6 m gaps facing the player")
	check(near(tune.quake_first_warning_seconds, 1.4) and near(tune.quake_stagger_seconds, 0.5)
		and near(tune.quake_active_seconds, 0.35), "1.4 s first warning, 0.5 s stagger, 0.35 s bands")
	check(near(tune.quake_fade_seconds, 0.3) and near(tune.quake_resolve_grace_seconds, 1.5) and tune.quake_max_skips == 2,
		"0.3 s fade, 1.5 s resolve grace, max 2 skips")
	check(tune.quake_strike_sound == &"abomination_quake_strike", "strike cue id")
	var pattern := tune.quake_pattern
	check(pattern != null and int(pattern.kind) == BossAttackPattern.Kind.QUAKE and pattern.id == &"boss_quake",
		"the pattern copy is the QUAKE kind, id boss_quake")
	check(pattern != null and pattern.attack_sound == &"" and pattern.telegraph_sound == &"abomination_quake_tell",
		"the pattern plays the tell once and no attack cue")
	check(pattern != null and pattern.telegraph_seconds >= AbominationEscalation.HARD_MIN_QUAKE_WARNING, "pattern telegraph floor")
	check(source.snapshot() == before and pattern_fields(source.quake_pattern) == pattern_before,
		"sanitized() never mutates the shared resource or its pattern")
	# Hostile values.
	var hostile := AbominationEscalation.new()
	hostile.first_stage = 1
	check(hostile.sanitized().first_stage == 2, "first_stage 1 is raised to 2 (stage 1 never escalates)")
	hostile.first_stage = -40
	check(hostile.sanitized().first_stage == 2, "a negative first_stage is raised to 2")
	hostile.first_stage = 100000
	check(hostile.sanitized().first_stage == AbominationEscalation.HARD_MAX_STAGE, "a huge first_stage is bounded")
	hostile.speed_multiplier = 3.0
	check(near(hostile.sanitized().speed_multiplier, AbominationEscalation.HARD_MAX_SPEED_MULTIPLIER), "x3.0 is capped at x1.3")
	hostile.speed_multiplier = NAN
	check(near(hostile.sanitized().speed_multiplier, 1.15), "NaN multiplier falls back to x1.15")
	hostile.speed_multiplier = 0.4
	check(near(hostile.sanitized().speed_multiplier, 1.0), "the escalation never SLOWS the boss")
	hostile.max_speed = 50.0
	check(near(hostile.sanitized().max_speed, 6.0), "max speed 50 is capped at 6")
	hostile.max_speed = INF
	check(near(hostile.sanitized().max_speed, 6.0), "INF max speed falls back to 6")
	hostile.quake_radii = PackedFloat32Array([1.0, 2.0, 50.0, 7.0])
	check(hostile.sanitized().quake_radii == PackedFloat32Array([3.0, 6.0, 9.0]), "crowded/huge radii fall back to 3/6/9")
	hostile.quake_radii = PackedFloat32Array([NAN, INF])
	check(hostile.sanitized().quake_radii == PackedFloat32Array([3.0, 6.0, 9.0]), "non-finite radii fall back")
	hostile.quake_radii = PackedFloat32Array([4.0, 4.5, 9.0])
	check(hostile.sanitized().quake_radii == PackedFloat32Array([3.0, 6.0, 9.0]), "bands without a free annulus fall back")
	hostile.quake_radii = PackedFloat32Array([9.0, 3.0, 6.0])
	check(hostile.sanitized().quake_radii == PackedFloat32Array([3.0, 6.0, 9.0]), "unsorted radii are sorted")
	hostile.quake_radii = PackedFloat32Array([4.0, 8.0, 12.0, 16.0, 20.0])
	check(hostile.sanitized().ring_count() <= AbominationEscalation.MAX_RINGS, "at most three rings")
	hostile.quake_band_width = 10.0
	check(near(hostile.sanitized().quake_band_width, 1.5), "band width capped at 1.5 m")
	hostile.quake_band_width = NAN
	check(near(hostile.sanitized().quake_band_width, 1.0), "NaN band width falls back to 1 m")
	hostile.quake_gap_meters = 0.5
	check(near(hostile.sanitized().quake_gap_meters, AbominationEscalation.HARD_MIN_GAP), "gaps never below 3.6 m")
	hostile.quake_gap_meters = 30.0
	check(near(hostile.sanitized().quake_gap_meters, AbominationEscalation.HARD_MAX_GAP), "gaps bounded above")
	hostile.quake_gap_offset_degrees = 400.0
	check(near(hostile.sanitized().quake_gap_offset_degrees, 90.0), "gap offset bounded to 90 deg")
	hostile.quake_first_warning_seconds = 0.1
	check(near(hostile.sanitized().quake_first_warning_seconds, AbominationEscalation.HARD_MIN_QUAKE_WARNING),
		"first warning floor 1.3 s")
	hostile.quake_first_warning_seconds = NAN
	check(near(hostile.sanitized().quake_first_warning_seconds, 1.4), "NaN warning falls back to 1.4 s")
	hostile.quake_stagger_seconds = 0.01
	check(near(hostile.sanitized().quake_stagger_seconds, AbominationEscalation.HARD_MIN_STAGGER), "stagger floor 0.4 s")
	hostile.quake_active_seconds = 2.0
	var squeezed := hostile.sanitized()
	check(squeezed.quake_active_seconds <= squeezed.quake_stagger_seconds - 0.1 + 0.0001,
		"active stays below the stagger (never two bands at once): %.2f" % squeezed.quake_active_seconds)
	hostile.quake_active_seconds = 0.01
	check(near(hostile.sanitized().quake_active_seconds, AbominationEscalation.HARD_MIN_ACTIVE), "active floor 0.2 s")
	hostile.quake_resolve_grace_seconds = 100.0
	check(near(hostile.sanitized().quake_resolve_grace_seconds, 4.0), "resolve grace bounded (never a lock)")
	hostile.quake_resolve_grace_seconds = -1.0
	check(hostile.sanitized().quake_resolve_grace_seconds >= 0.25, "resolve grace has a floor")
	hostile.quake_max_skips = 0
	check(hostile.sanitized().quake_max_skips == 1, "max skips floor 1")
	hostile.quake_max_skips = 99
	check(hostile.sanitized().quake_max_skips == 6, "max skips ceiling 6")
	var wrong := BossAttackPattern.new()
	wrong.kind = BossAttackPattern.Kind.CHARGE
	wrong.telegraph_seconds = 0.1
	wrong.attack_sound = &"boss_charge"
	wrong.weight = NAN
	hostile.quake_pattern = wrong
	var forced := hostile.sanitized().quake_pattern
	check(forced != null and int(forced.kind) == BossAttackPattern.Kind.QUAKE and forced.attack_sound == &""
		and forced.telegraph_seconds >= 1.3 and is_finite(forced.weight), "a wrong-kind pattern is forced to a fair QUAKE copy")
	check(int(wrong.kind) == BossAttackPattern.Kind.CHARGE and wrong.attack_sound == &"boss_charge",
		"...and the authored pattern itself is untouched")
	check(AbominationEscalation.new().sanitized().quake_pattern == null, "no pattern in the data = no quake (never invented)")


# ------------------------------------------------------------- stage gate --

func _test_stage_gate() -> void:
	begin("stage_gate")
	var tune := shipped().sanitized()
	for stage in [-3, 0, 1]:
		check(not tune.applies_to_stage(stage), "stage %d never escalates" % stage)
	for stage in [2, 3, 4, 5, 10, 99, 1000]:
		check(tune.applies_to_stage(stage), "stage %d escalates" % stage)
	check(near(tune.scaled_speed(2.8), 3.22, 0.001), "approach 2.8 -> 3.22 m/s")
	check(near(tune.scaled_speed(5.0), 5.75, 0.001), "catch-up 5.0 -> 5.75 m/s")
	check(near(tune.scaled_speed(5.5), 6.0, 0.0001) and tune.scaled_speed(100.0) <= 6.0, "hard capped at 6 m/s")
	check(tune.scaled_speed(NAN) <= 6.0 and is_finite(tune.scaled_speed(NAN)), "NaN speed stays finite and bounded")
	# The SAME bounded upgrade at every stage: the factor depends on no stage.
	var compounded := 2.8 * pow(tune.speed_multiplier, 3.0)
	check(tune.scaled_speed(2.8) < compounded - 0.5, "no per-stage compounding (stage 4 is not 2.8 x 1.15^3)")
	var disabled := shipped().sanitized()
	disabled.enabled = false
	check(not disabled.applies_to_stage(2) and not disabled.applies_to_stage(50), "enabled = false: never")
	var later := AbominationEscalation.new()
	later.first_stage = 4
	var later_tune := later.sanitized()
	check(not later_tune.applies_to_stage(2) and not later_tune.applies_to_stage(3) and later_tune.applies_to_stage(4),
		"a later first_stage is honoured")


# --------------------------------------------------------------- geometry --

func _test_geometry() -> void:
	begin("geometry")
	var tune := shipped().sanitized()
	var center := Vector2(10.0, -4.0)
	var bearing := 0.7
	var pieces := plan(tune, center, bearing)
	var axis := tune.gap_axis(bearing)
	check(angle_near(axis, bearing), "the gap axis is the snapshotted player bearing (offset 0)")
	check(pieces.size() == 6 and tune.piece_count() == 6 and pieces.size() <= AbominationEscalation.MAX_PIECES,
		"six pieces (3 rings x 2 arcs), within the budget")
	var shapes_ok := true
	for index in range(pieces.size()):
		var piece := pieces[index]
		var piece_ring := tune.ring_of_piece(index)
		var ring_radius := float(tune.quake_radii[piece_ring])
		if piece.kind != HazardShape.Kind.ARC or piece.style != HazardShape.Style.QUAKE or piece.anchor.distance_to(center) > 0.0001 \
				or not near(piece.inner_radius, ring_radius - 0.5) or not near(piece.outer_radius, ring_radius + 0.5) \
				or not near(piece.extra_warning, 0.5 * float(piece_ring)) or not near(piece.active_override, 0.35) or piece.clip != Rect2():
			shapes_ok = false
	check(shapes_ok, "every piece: ARC, QUAKE style, centred, radius +/- 0.5 m, staggered warning, 0.35 s override, no clip")
	for ring in range(tune.ring_count()):
		var first := pieces[ring * 2]
		var second := pieces[ring * 2 + 1]
		var gap := tune.gap_angle(ring)
		var inner := tune.inner_radius(ring)
		check(angle_near(first.start_angle, axis + gap * 0.5) and angle_near(second.start_angle, axis + PI + gap * 0.5),
			"ring %d: arcs start right after the two gaps" % ring)
		check(near(first.sweep, PI - gap) and near(second.sweep, PI - gap), "ring %d: two equal arcs" % ring)
		check(tune.gap_chord(ring) >= 3.6 - 0.0001 and near(2.0 * inner * sin(gap * 0.5), 3.6, 0.001),
			"ring %d: free chord %.3f m at the INNER edge" % [ring, tune.gap_chord(ring)])
		# The chord measured through the hurt test itself, at the inner edge.
		var inner_edge := inner + 0.001
		var inside_gap := true
		var outside_gap := true
		for side in [-1.0, 1.0]:
			for gap_index in range(2):
				var gap_center := axis + PI * float(gap_index)
				var edge_in := gap_center + float(side) * (gap * 0.5 - 0.01)
				var edge_out := gap_center + float(side) * (gap * 0.5 + 0.02)
				if contained_by_any(pieces, center + Vector2(cos(edge_in), sin(edge_in)) * inner_edge):
					inside_gap = false
				if not contained_by_any(pieces, center + Vector2(cos(edge_out), sin(edge_out)) * inner_edge):
					outside_gap = false
		check(inside_gap, "ring %d: both gaps are free up to their edges (hurt test)" % ring)
		check(outside_gap, "ring %d: the band starts right at the gap edge (no wider hole)" % ring)
		var mid := float(tune.quake_radii[ring])
		var side_point := center + Vector2(cos(axis + PI * 0.5), sin(axis + PI * 0.5)) * mid
		var hits := 0
		for piece in pieces:
			if piece.contains_xz(side_point):
				hits += 1
		check(hits == 1, "ring %d: the band off the axis is covered by exactly one arc" % ring)
	# Gap centres face the player and away; annuli between bands are free.
	var annuli_free := true
	for radius in [0.5, 1.5, 2.4, 3.6, 4.5, 5.4, 6.6, 7.5, 8.4, 9.6, 10.5]:
		for spoke in range(24):
			var angle := TAU * float(spoke) / 24.0
			if contained_by_any(pieces, center + Vector2(cos(angle), sin(angle)) * float(radius)):
				annuli_free = false
	check(annuli_free, "the inner disc, the annuli between bands and the outside are never covered")
	var axis_free := true
	for step in range(0, 121):
		for gap_index in range(2):
			var direction := Vector2(cos(axis + PI * float(gap_index)), sin(axis + PI * float(gap_index)))
			if contained_by_any(pieces, center + direction * (float(step) * 0.1)):
				axis_free = false
	check(axis_free, "both gap axes are free from the centre to 12 m")
	var total_area := 0.0
	for piece in pieces:
		total_area += piece.area_estimate()
	var disc_area := PI * pow(tune.outer_radius(tune.ring_count() - 1), 2.0)
	check(total_area < disc_area * 0.35, "no carpet: bands cover %.0f%% of the 9.5 m disc" % (100.0 * total_area / disc_area))
	var ring_coverage_ok := true
	for ring in range(tune.ring_count()):
		var covered := pieces[ring * 2].sweep + pieces[ring * 2 + 1].sweep
		if covered >= TAU - 0.5:
			ring_coverage_ok = false
	check(ring_coverage_ok, "no ring is ever closed")
	var again := plan(tune, center, bearing)
	var same := again.size() == pieces.size()
	for index in range(mini(again.size(), pieces.size())):
		if again[index].snapshot() != pieces[index].snapshot() or again[index] == pieces[index]:
			same = false
	check(same, "deterministic: the same snapshot plans the same pieces (fresh objects)")
	var turned := plan(tune, center, bearing + 1.0)
	check(angle_near(turned[0].start_angle, pieces[0].start_angle + 1.0), "the axis follows only the snapshotted bearing")
	check(plan(tune, Vector2(NAN, 0.0), 0.0).is_empty(), "a non-finite centre plans nothing")
	check(plan(tune, center, NAN).size() == 6, "a NaN bearing still plans a fair quake (axis 0)")
	# Distinct from the Pursuer's Burial Ring.
	var pursuer := (load(PURSUER_TUNING_PATH) as PursuerTuning).sanitized()
	check(pursuer.ring_radii != tune.quake_radii and not near(pursuer.ring_stagger_seconds, tune.quake_stagger_seconds),
		"other radii and stagger than the Burial Ring (5/7/9 m, 0.35 s)")
	check(HazardShape.Style.QUAKE != HazardShape.Style.BONES, "its own QUAKE look, not the Pursuer's bones")
	var shifted := AbominationEscalation.new()
	shifted.quake_gap_offset_degrees = 30.0
	var shifted_tune := shifted.sanitized()
	check(angle_near(shifted_tune.gap_axis(0.0), deg_to_rad(30.0)), "a documented data offset rotates the axis")


# --------------------------------------------------------------- timeline --

func _test_timeline() -> void:
	begin("timeline")
	var tune := shipped().sanitized()
	var pieces := plan(tune, Vector2.ZERO, 0.0)
	check(tune.quake_first_warning_seconds >= 1.3, "first warning >= 1.3 s")
	var starts: Array[float] = []
	for ring in range(tune.ring_count()):
		starts.append(active_window(tune, pieces[ring * 2]).x)
	check(near(starts[0], 1.4) and near(starts[1], 1.9) and near(starts[2], 2.4), "bands burst at 1.4 / 1.9 / 2.4 s")
	var pair_ok := true
	for ring in range(tune.ring_count()):
		if active_window(tune, pieces[ring * 2]) != active_window(tune, pieces[ring * 2 + 1]):
			pair_ok = false
	check(pair_ok, "both arcs of a ring burst together")
	var max_simultaneous := 0
	var active_samples := 0
	var time_value := 0.0
	while time_value <= 4.0:
		var active_rings := {}
		for index in range(pieces.size()):
			var window := active_window(tune, pieces[index])
			if time_value >= window.x and time_value < window.y:
				active_rings[tune.ring_of_piece(index)] = true
		max_simultaneous = maxi(max_simultaneous, active_rings.size())
		if not active_rings.is_empty():
			active_samples += 1
		time_value += 1.0 / 240.0
	check(max_simultaneous == 1, "never two bands active at once (max %d)" % max_simultaneous)
	check(active_samples > 0, "the bands really are active for a while")
	for ring in range(tune.ring_count() - 1):
		check(active_window(tune, pieces[ring * 2]).y < active_window(tune, pieces[(ring + 1) * 2]).x - 0.1,
			"ring %d ends >= 0.1 s before ring %d starts" % [ring, ring + 1])
	check(near(tune.last_ring_end(), 2.75) and near(tune.attack_hold_seconds(), 1.35), "last band ends at 2.75 s; hold 1.35 s")
	check(near(tune.quake_first_warning_seconds + tune.attack_hold_seconds(), tune.last_ring_end()),
		"windup + planted hold == the last band's end (no overlap with a later attack)")
	var definition := HazardDefinition.new()
	definition.active_seconds = 0.35
	check(near(definition.sanitized().active_seconds, 0.5), "a plain definition floors 0.35 s at 0.5 s (why the override exists)")


# -------------------------------------------------------------- corridors --

func _test_corridors() -> void:
	begin("corridors")
	var tune := shipped().sanitized()
	var center := Vector2(-3.0, 7.0)
	var bearing := -2.2
	var pieces := plan(tune, center, bearing)
	var axis := tune.gap_axis(bearing)
	for gap_index in range(2):
		var direction := Vector2(cos(axis + PI * float(gap_index)), sin(axis + PI * float(gap_index)))
		var body_clear := true
		for step in range(int(BOSS_CONTACT_REACH * 10.0), 111):
			if contained_by_any(pieces, center + direction * (float(step) * 0.1), PLAYER_RADIUS):
				body_clear = false
		check(body_clear, "corridor %d: a 0.45 m body walks from the boss's reach to 11 m without touching a band" % gap_index)
	# Timed straight walks: start next to the boss when ring 1 bursts (the
	# worst moment) and walk out along the axis at a constant walking speed.
	for speed in [4.5, 6.0, 8.0]:
		var dt := 1.0 / 120.0
		var start_time := tune.quake_first_warning_seconds
		var time_value := start_time
		var radius := BOSS_CONTACT_REACH + 0.4
		var touched := false
		var crossed_active := {}
		var direction := Vector2(cos(axis), sin(axis))
		while radius <= 10.5:
			var point := center + direction * radius
			for index in range(pieces.size()):
				var window := active_window(tune, pieces[index])
				var piece_ring := tune.ring_of_piece(index)
				if time_value >= window.x and time_value < window.y:
					if pieces[index].contains_xz(point):
						touched = true
					if radius >= tune.inner_radius(piece_ring) and radius <= tune.outer_radius(piece_ring):
						crossed_active[piece_ring] = true
			time_value += dt
			radius += float(speed) * dt
		check(not touched, "%.1f m/s: walking straight out is never inside an ACTIVE band" % float(speed))
		check(crossed_active.size() >= 1, "%.1f m/s: the walk passes at least one band WHILE it is active (%d)"
			% [float(speed), crossed_active.size()])
		check(time_value - start_time < 3.0, "%.1f m/s: out of the 10.5 m field in %.2f s" % [float(speed), time_value - start_time])
	# Every marked point is a short step from safety.
	var worst := 0.0
	for ring in range(tune.ring_count()):
		for spoke in range(24):
			var angle := axis + TAU * float(spoke) / 24.0
			for offset in [-0.45, 0.0, 0.45]:
				var point := center + Vector2(cos(angle), sin(angle)) * (float(tune.quake_radii[ring]) + float(offset))
				if contained_by_any(pieces, point):
					worst = maxf(worst, escape_distance(pieces, point))
	check(worst <= tune.quake_band_width * 0.5 + 0.1, "every band point escapes within %.2f m" % worst)
	check(worst / 4.5 < tune.quake_first_warning_seconds * 0.25, "...in a fraction of the warning even at 4.5 m/s")
	# Negative control: standing still on a band (off the axis) IS hit.
	var victim := center + Vector2(cos(axis + PI * 0.5), sin(axis + PI * 0.5)) * 6.0
	var hit_window := false
	for index in range(pieces.size()):
		if pieces[index].contains_xz(victim):
			var window := active_window(tune, pieces[index])
			hit_window = near(window.x, 1.9) and tune.ring_of_piece(index) == 1
	check(hit_window, "standing still on the 6 m band is inside ring 2, active 1.9-2.25 s")


# --------------------------------------------------------------- wall clip --

func _test_wall_clip() -> void:
	begin("wall_clip")
	var tune := shipped().sanitized()
	var center := Vector2(20.0, 5.0)
	# A wall 7 m east of the centre cuts ring 3 and grazes ring 2's outside.
	var clip := Rect2(Vector2(center.x - 40.0, center.y - 40.0), Vector2(47.0, 80.0))
	var pieces := plan(tune, center, 0.0, clip)
	check(pieces.size() == 6, "a bounded room keeps all six pieces")
	var clip_ok := true
	for piece in pieces:
		if piece.clip != clip:
			clip_ok = false
	check(clip_ok, "every piece carries the wall rect")
	var beyond_free := true
	for spoke in range(-6, 7):
		var angle := PI * float(spoke) / 24.0
		for radius in [7.5, 8.6, 9.0, 9.4]:
			var point := center + Vector2(cos(angle), sin(angle)) * float(radius)
			if point.x > clip.end.x and contained_by_any(pieces, point):
				beyond_free = false
	check(beyond_free, "nothing hurts beyond the wall")
	var vertices_inside := true
	var triangles := 0
	for piece in pieces:
		var fill := piece.fill_triangles(0.03)
		triangles += floori(float(fill.size()) / 3.0)
		for vertex in fill:
			var world := Vector2(vertex.x, vertex.z) + piece.anchor
			if world.x > clip.end.x + 0.001 or world.x < clip.position.x - 0.001 or world.y > clip.end.y + 0.001 \
					or world.y < clip.position.y - 0.001:
				vertices_inside = false
		for vertex in piece.rim_triangles(0.05):
			var world := Vector2(vertex.x, vertex.z) + piece.anchor
			if world.x > clip.end.x + 0.001:
				vertices_inside = false
	check(vertices_inside and triangles > 0, "the drawn fill/rim ends at the wall (%d fill triangles)" % triangles)
	var inside_band := center + Vector2(0.0, 9.0)
	check(contained_by_any(pieces, inside_band), "inside the room the 9 m band still hurts")
	var away_clear := true
	for step in range(16, 111):
		if contained_by_any(pieces, center + Vector2(-1.0, 0.0) * (float(step) * 0.1), PLAYER_RADIUS):
			away_clear = false
	check(away_clear, "the corridor away from the wall stays open")
	var bounded_segments := true
	for piece in pieces:
		if piece.fill_triangles(0.03).size() > HazardShape.MAX_SEGMENTS * 6:
			bounded_segments = false
	check(bounded_segments, "meshes stay bounded (<= MAX_SEGMENTS cells per piece)")
	check(not contained_by_any(pieces, Vector2(clip.end.x + 0.5, center.y)), "the wall line itself never hurts outside")
	check(tune.plan_quake(center, 0.0, Rect2()).size() == 6 and tune.plan_quake(center, 0.0, Rect2())[0].clip == Rect2(),
		"the open desert keeps the unclipped rect")
	var unclipped := tune.plan_quake(center, 0.0, Rect2())
	var beyond_open := false
	for piece in unclipped:
		# 9.18 m out at 29 deg: off the gap, past the (absent) wall line.
		if piece.contains_xz(center + Vector2(8.0, 4.5)):
			beyond_open = true
	check(beyond_open, "control: without the wall the 9 m band does reach there")


# ---------------------------------------------------------- shape override --

func _test_shape_override() -> void:
	begin("shape_override")
	var plain := HazardShape.new()
	check(near(plain.active_override, -1.0) and not plain.has_active_override(), "default: no override")
	var arc := HazardShape.arc(Vector2.ZERO, 4.5, 5.5, 0.0, 1.0)
	check(not arc.has_active_override() and not arc.sanitized().has_active_override(),
		"an older producer's arc (the Pursuer's path) carries none")
	var lane := HazardShape.lane(Vector2.ZERO, 0.0, 3.0, 0.75)
	check(not lane.has_active_override(), "lanes carry none")
	for case_value: Array in [[0.35, 0.35], [0.05, HazardShape.HARD_MIN_ACTIVE_OVERRIDE], [9.0, HazardShape.HARD_MAX_ACTIVE_OVERRIDE]]:
		var shape := HazardShape.new()
		shape.active_override = float(case_value[0])
		check(near(shape.sanitized().active_override, float(case_value[1])), "override %.2f -> %.2f" % [float(case_value[0]),
			float(case_value[1])])
	for bad: float in [NAN, INF, -3.0, 0.0]:
		var shape := HazardShape.new()
		shape.active_override = bad
		check(not shape.sanitized().has_active_override(), "override %s means none" % str(bad))
	check(HazardShape.new().snapshot().has("active_override"), "the snapshot reports the override")


# ------------------------------------------------------------- enums/data --

func _test_enums_data() -> void:
	begin("enums_data")
	check(BossAttackPattern.Kind.CHARGE == 0 and BossAttackPattern.Kind.SLAM == 1 and BossAttackPattern.Kind.VOLLEY == 2,
		"shipped kinds keep 0/1/2")
	check(BossAttackPattern.Kind.CLEAVE == 3 and BossAttackPattern.Kind.FURROW == 4 and BossAttackPattern.Kind.RING == 5,
		"Pursuer kinds keep 3/4/5")
	# The Gravekeeper's SHOVEL / PORTALS / GATES are appended AFTER the quake,
	# then the Forgotten King's JUDGEMENT / SEALS after them.
	check(BossAttackPattern.Kind.QUAKE == 6 and BossAttackPattern.Kind.SHOVEL == 7 and BossAttackPattern.Kind.GATES == 9
		and BossAttackPattern.Kind.JUDGEMENT == 10 and BossAttackPattern.Kind.SEALS == 11
		and BossAttackPattern.Kind.size() == 12, "QUAKE appended as 6; later kinds only appended after it")
	check(HazardShape.Style.PLAIN == 0 and HazardShape.Style.BLADE == 1 and HazardShape.Style.BONES == 2
		and HazardShape.Style.QUAKE == 3, "Style.QUAKE appended as 3")
	check(HazardShape.Kind.SECTOR == 0 and HazardShape.Kind.LANE == 1 and HazardShape.Kind.ARC == 2, "shape kinds unchanged")
	var source := shipped()
	var pattern := source.quake_pattern
	# The pattern name is a stable message key with its English en.po text.
	check(pattern != null and int(pattern.kind) == 6 and pattern.display_name == "pursuer.grave_quake"
		and LocText.is_key(pattern.display_name) and LocText.source(pattern.display_name) == "Grave Quake",
		"data: kind 6, \"Grave Quake\"")
	check(pattern != null and near(pattern.min_range, 2.0) and near(pattern.max_range, 10.0) and pattern.weight > 0.0,
		"data: 2-10 m, positive weight")
	var abomination := load(ABOMINATION_BOSS_PATH) as BossDefinition
	check(abomination != null and abomination.patterns.size() == 2, "the shipped Abomination still authors two patterns")
	var charge := abomination.patterns[0].sanitized()
	var slam := abomination.patterns[1].sanitized()
	check(int(charge.kind) == 0 and int(slam.kind) == 1, "charge and slam kinds")
	var quake := pattern.sanitized()
	check(quake.min_range < slam.max_range and quake.max_range > charge.min_range,
		"the quake overlaps both ranges, so every move keeps competing")
	check(quake.max_range < charge.max_range, "beyond 10 m only the charge fits (it stays the gap closer)")
	check(quake.id != charge.id and quake.id != slam.id, "a distinct pattern id")
	check(AbominationEscalation.QUAKE_HAZARD_ID == &"abomination_quake", "the quake hazard id")
	var foreign_ids: Array[StringName] = [&"pursuer_cleave", &"pursuer_furrow", &"pursuer_ring", &"infectious_puddle"]
	if slam.slam_hazard != null:
		foreign_ids.append(slam.slam_hazard.id)
	if slam.pulse_hazard != null:
		foreign_ids.append(slam.pulse_hazard.id)
	check(not foreign_ids.has(AbominationEscalation.QUAKE_HAZARD_ID), "it shares no id with another owner's hazards")
	check(AbominationEscalation.MAX_PIECES == 6 and AbominationEscalation.GAPS_PER_RING == 2, "budget: 6 pieces, 2 gaps per ring")


# ----------------------------------------------------------------- shared --

func _test_shared() -> void:
	begin("shared")
	var abomination := load(ABOMINATION_BOSS_PATH) as BossDefinition
	check(abomination != null, "the shipped Abomination definition loads")
	if abomination == null:
		return
	var before := boss_fields(abomination)
	check(near(abomination.approach_speed, 2.8) and near(abomination.catch_up_speed, 5.0), "shipped speeds 2.8 / 5.0")
	var tune := shipped().sanitized()
	# The exact escalation steps the boss performs, on a sanitized COPY.
	var copy := abomination.sanitized()
	copy.approach_speed = tune.scaled_speed(copy.approach_speed)
	copy.catch_up_speed = clampf(maxf(tune.scaled_speed(copy.catch_up_speed), copy.approach_speed), 0.5, BossDefinition.HARD_MAX_SPEED)
	copy.patterns.append(tune.quake_pattern)
	check(near(copy.approach_speed, 3.22, 0.001) and near(copy.catch_up_speed, 5.75, 0.001) and copy.patterns.size() == 3,
		"the escalated COPY: 3.22 / 5.75 m/s and three patterns")
	check(boss_fields(abomination) == before, "the shared BossDefinition is untouched (speeds, patterns, scaling)")
	check(abomination.patterns.size() == 2 and copy.patterns[0] != abomination.patterns[0], "patterns are copies, not the shared ones")
	var fresh := abomination.sanitized()
	check(near(fresh.approach_speed, 2.8) and fresh.patterns.size() == 2, "a later copy (stage 1 or 4) starts from the shipped data")
	check(near(copy.turn_rate_degrees, abomination.turn_rate_degrees), "turn rate unchanged")
	var charge_ok := near(copy.patterns[0].charge_speed, abomination.patterns[0].sanitized().charge_speed) \
		and near(copy.patterns[0].charge_distance, abomination.patterns[0].sanitized().charge_distance) \
		and near(copy.patterns[0].get_windup_seconds(), abomination.patterns[0].sanitized().get_windup_seconds())
	check(charge_ok, "charge speed, distance and windup unchanged")
	var slam_ok := copy.patterns[1].pulse_count == abomination.patterns[1].sanitized().pulse_count \
		and near(copy.patterns[1].get_windup_seconds(), abomination.patterns[1].sanitized().get_windup_seconds())
	check(slam_ok, "slam pulse count and windup unchanged")
	check(near(abomination.stage_health_multiplier(2), 1.6) and near(abomination.stage_health_multiplier(4), 2.8),
		"stage health x1.6 (stage 2) / x2.8 (stage 4) as shipped")
	check(abomination.stage_xp(2) == 50 and abomination.stage_xp(4) == 70, "stage XP 50 / 70 as shipped")
	check(near(abomination.stage_recovery_scale(2), 0.92) and near(abomination.stage_recovery_scale(4), 0.76),
		"recovery scale 0.92 / 0.76 as shipped")
	var source := shipped()
	var snapshot_before := source.snapshot()
	var pattern_before := pattern_fields(source.quake_pattern)
	for index in range(20):
		var throwaway := source.sanitized()
		throwaway.speed_multiplier = 1.3
		throwaway.quake_pattern.weight = 99.0
		throwaway.plan_quake(Vector2(float(index), 0.0), float(index), Rect2())
	check(source.snapshot() == snapshot_before and pattern_fields(source.quake_pattern) == pattern_before,
		"20 sanitized copies, plans and edits leave the shared escalation data untouched")
	var copy_a := source.sanitized()
	var copy_b := source.sanitized()
	copy_a.quake_pattern.min_range = 7.0
	check(copy_b.quake_pattern.min_range != 7.0, "two copies never share a pattern")
	check(boss_fields(abomination) == before, "the Abomination data is still untouched at the end")
