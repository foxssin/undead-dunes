class_name InsightDiscoveryField
extends Node3D

# ---------------------------------------------------------------------------
# InsightDiscoveryField: the world side of the connected Insight quest (one
# per arena). The quest's STATE (stations, segments, rewards) lives in
# RunState.insight.quest (InsightQuestState); this node only probes the world,
# hands results to it and draws placeholder visuals. Stable reward ownership
# is NOT stored here. No site has collision/AI; a silhouette never creates a
# hidden enemy.
#
# SURFACE ONLY. Every station, trail mark, prompt and hint exists only while
# the current area is InsightQuestState.AREA. In another area (the Cistern)
# every node is removed (not merely hidden), nothing is sampled and nothing
# can be targeted; returning rebuilds the actual quest state once (no new
# reward: claims live in the ledger).
#
# PER FRAME (advance, PLAYING only; the Arena never calls it under a modal)
#   1. progress sample: quest.sample(player, delta) (continuity-checked, see
#      InsightQuestState DIRECTIONAL TRAIL)
#   2. at most ONE bounded placement task: the heading search of an open
#      segment, or the placement of a due station (rules.probes_per_frame
#      candidates, each <= 1 floor ray + 3 small sphere probes on world layer
#      1); a failed cycle waits rules.retry_seconds of active play
#   3. node sync after a milestone/rank/identity change, hints, prompts and
#      the trail compass
#
# PLACEMENT (independent quest RNG: hash of the area seed, the station and
# the cycle; combat/loot/boss streams are untouched)
#   trace_1    ring (first_trace_min..max radius) around the player once
#              Insight 1 is met and its timer accepted (InsightQuestState
#              TIMING; the cache, shrine and mirror are timed the same way:
#              needs_placement() answers false until then, so no task runs)
#   heading    for a segment from station P: heading_candidates evenly spaced
#              directions from a random start; the frozen WAYPOINT is
#              P + heading x (segment_distance + lead_distance). A candidate
#              needs a safe waypoint (map bounds, floor ray, obstacle probe,
#              KEEP_CLEAR from portal/oasis/boss/chest points, STATION_SPACING
#              from the other stations); a clear path (two probes at 1/3 and
#              2/3) is preferred, a cactus on the line is accepted (the player
#              walks around it; the corridor allows the detour). No global
#              path search, no wall crossing checks beyond these probes: the
#              surface is an open desert with small cacti.
#   station    revealed at the frozen waypoint once the segment ARRIVED and
#              the rank gate is met. Within PHYSICS_RANGE of the player the
#              point is re-probed (jitter rings around the waypoint if it is
#              obstructed now); farther away the waypoint validated at freeze
#              time is used as is (the desert floor is flat and its cacti are
#              deterministic per tile). After MAX_STRICT_CYCLES failed cycles a
#              RELAXED ring around the player (hard safety only) is used, so a
#              promised station is never gated behind an unreachable point.
#   mirror     a ring of mirror_radius around the Echo Shrine (relaxed around
#              the player after MAX_STRICT_CYCLES failed cycles)
#   Failing placement never fakes a completion and never loses a milestone.
# ---------------------------------------------------------------------------

signal notice(message: Dictionary)

const DEFINITIONS := [
	preload("res://data/insight/lost_trace_1.tres"),
	preload("res://data/insight/lost_trace_2.tres"),
	preload("res://data/insight/lost_trace_3.tres"),
	preload("res://data/insight/memory_cache.tres"),
	preload("res://data/insight/echo_shrine.tres"),
	preload("res://data/insight/thirsting_saint.tres"),
]
const MAX_AREAS := 16
# The Memory Cache placeholder chest: [box size, offset, colour] per part.
# Reward chests (scripts/rewards/reward_chest_controller.gd) build the SAME
# geometry from this table with their own shared, immutable materials.
const CACHE_MODEL := [
	[Vector3(0.85, 0.55, 0.55), Vector3(0, 0.3, 0), Color(0.3, 0.85, 0.95, 0.42)],
	[Vector3(0.9, 0.08, 0.08), Vector3(0, 0.55, 0), Color(1, 0.8, 0.4, 0.7)],
]
const WORLD_MASK := 1
const PROBE_RADIUS := 0.9
const PATH_PROBE_RADIUS := 0.6
const PROBE_HEIGHT := 1.05
const RAY_UP := 2.5
const RAY_DOWN := 2.5
const MAX_FLOOR_STEP := 0.6
const KEEP_CLEAR := 5.0
const STATION_SPACING := 6.0
const PLAYER_CLEARANCE := 3.5
const WALL_MARGIN := 2.0
# Beyond this distance the surface floor of a point may not be loaded.
const PHYSICS_RANGE := 40.0
const MAX_STRICT_CYCLES := 3
const RELAXED_RADII := [4.5, 6.0, 7.5]
const HINT_RANGE := 9.0
const NOTICE_RANGE := 14.0
const FOOTPRINTS := 6
const FOOTPRINT_SPACING := 1.4
const COMPASS_DISTANCE := 2.2
const TRAIL_COLOR := Color(0.95, 0.85, 0.55, 0.75)
const TRACE_COLOR := Color(0.3, 0.85, 0.95, 0.42)

var state: RunState
var player: Node3D
var area: StringName = &""
var bounds := Rect2()
var seed_value := 0
# Station id -> live node (current area only).
var sites: Dictionary = {}
# Read-only view kept for older inspectors/tests: the quest's frozen points.
var placements: Dictionary:
	get:
		return state.insight.quest.placements() if state != null else {}
# Arena supplies this hint; the field never decides whether a boss/trial
# blocks an interaction. The gameplay boundary validates that separately.
var block_hint := ""
# func() -> Array: points other content occupies (portal, oasis, boss
# marker, chests). Never includes this field's own stations.
var reserved_points_provider: Callable

var _seen: Dictionary = {}
var _dirty := true
var _synced_rank := -1
var _synced_human := true
var _task_wait := 0.0
var _task_key := ""
var _task_index := 0
var _task_cycle := 0
var _task_fallback: Variant = null
var _compass: Node3D
var _ray: PhysicsRayQueryParameters3D
var _probe: PhysicsShapeQueryParameters3D
var _path_probe: PhysicsShapeQueryParameters3D
var _arrived_notice := ""

# Diagnostics (tests and the debug inspector; never read by gameplay).
var probes_used: int = 0
var max_probes_in_frame: int = 0
var heading_cycles_failed: int = 0
var placement_cycles_failed: int = 0
var relaxed_placements: int = 0
var notices_sent: int = 0
var samples: int = 0


func configure(run: RunState, actor: Node3D, source_seed: int) -> void:
	if state != null:
		if state.insight.quest.milestone_changed.is_connected(_mark_dirty):
			state.insight.quest.milestone_changed.disconnect(_mark_dirty)
		if state.insight.changed.is_connected(_mark_dirty):
			state.insight.changed.disconnect(_mark_dirty)
	state = run
	player = actor
	seed_value = source_seed if source_seed != 0 else int(randi())
	state.insight.quest.milestone_changed.connect(_mark_dirty)
	state.insight.changed.connect(_mark_dirty)
	_ray = PhysicsRayQueryParameters3D.new()
	_ray.collision_mask = WORLD_MASK
	_probe = PhysicsShapeQueryParameters3D.new()
	var sphere := SphereShape3D.new()
	sphere.radius = PROBE_RADIUS
	_probe.shape = sphere
	_probe.collision_mask = WORLD_MASK
	_path_probe = PhysicsShapeQueryParameters3D.new()
	var small := SphereShape3D.new()
	small.radius = PATH_PROBE_RADIUS
	_path_probe.shape = small
	_path_probe.collision_mask = WORLD_MASK


static func get_definition(id: StringName) -> InsightDiscoveryDefinition:
	for definition: InsightDiscoveryDefinition in DEFINITIONS:
		if definition.id == id:
			return definition
	return null


func quest() -> InsightQuestState:
	return state.insight.quest if state != null else null


func is_quest_area() -> bool:
	return area == InsightQuestState.AREA


func set_area_context(id: StringName, area_bounds: Rect2) -> void:
	if area != id:
		# Remove before deferred deletion: old visuals disconnect now and
		# cannot remain visible/interactive during the destination's fade-in.
		_clear_nodes()
		_reset_task()
		_arrived_notice = ""
	area = id
	bounds = area_bounds
	_dirty = true
	# Arrivals, returns and failed loads are never continuous movement.
	if state != null:
		state.insight.quest.mark_discontinuity()


func mark_discontinuity() -> void:
	# Debug teleports, spawn repositions and travel: no progress across it.
	if state != null:
		state.insight.quest.mark_discontinuity()


func _mark_dirty() -> void:
	_dirty = true


# ---------------------------------------------------------------- per frame --

func advance(delta: float = 0.0) -> void:
	# Arena (via DiscoveryController) calls this only while PLAYING.
	if state == null or not is_instance_valid(player) or not player.is_inside_tree():
		return
	if not is_quest_area():
		if not sites.is_empty():
			_clear_nodes()
		return
	var quest_state := quest()
	if quest_state.sample(player.global_position, delta):
		_dirty = true
	samples += 1
	_run_task(delta)
	ensure_sites()
	_update_presentation()


func ensure_sites() -> void:
	# Node sync (and older callers' "place what is due now"): bounded, never
	# rerolls anything. Off the surface every node is gone.
	if state == null or not is_instance_valid(player) or not player.is_inside_tree():
		return
	if not is_quest_area():
		_clear_nodes()
		return
	var rank := state.insight.get_rank()
	var human := state.mutations.is_human()
	if not _dirty and rank == _synced_rank and human == _synced_human:
		return
	_dirty = false
	_synced_rank = rank
	_synced_human = human
	var quest_state := quest()
	var wanted: Array[StringName] = []
	for definition: InsightDiscoveryDefinition in DEFINITIONS:
		var id: StringName = definition.id
		if not definition.allows(area) or not quest_state.is_visible_station(id, rank):
			continue
		if not state.insight.can_access(definition.required_rank, human, StringName(definition.identity)):
			continue
		if id == InsightQuestState.STATION_MIRROR and state.insight.has_discovered(definition.claim_id(area)):
			continue
		wanted.append(id)
	for id: StringName in sites.keys():
		if not wanted.has(id) or _needs_rebuild(id):
			var node: Node3D = sites[id]
			remove_child(node)
			node.queue_free()
			sites.erase(id)
	for id in wanted:
		if not sites.has(id):
			var point: Variant = quest_state.get_placement(id)
			if point is Vector3:
				_build_site(get_definition(id), point)
	_update_trail()


func _needs_rebuild(id: StringName) -> bool:
	# A trace switches from "examine me" to "investigated" once completed.
	var node: Node3D = sites.get(id, null)
	return node != null and bool(node.get_meta(&"completed", false)) != quest().is_completed(id)


# ------------------------------------------------------------ interaction --

func nearest() -> StringName:
	# Only AVAILABLE stations of the surface within reach can be examined.
	# Proximity is checked again by the model on both open and commit.
	if not is_quest_area():
		return &""
	var closest := &""
	var distance := InsightDiscoveryModel.INTERACT_DISTANCE + 0.00001
	var rank := state.insight.get_rank()
	for id: StringName in sites:
		var node: Node3D = sites[id]
		if not node.is_visible_in_tree() or not quest().is_available(id, rank):
			continue
		var candidate := player.global_position.distance_to(node.global_position)
		if candidate < distance:
			distance = candidate
			closest = id
	return closest


func get_point(id: StringName) -> Variant:
	# Query used by the controller and explicit debug visits; only an
	# AVAILABLE, visible station of the current (surface) area answers.
	if not is_quest_area() or not sites.has(id) or not quest().is_available(id, state.insight.get_rank()):
		return null
	var node: Node3D = sites[id]
	# Explicit Variant branches (no Vector3/null ternary): an invisible site
	# answers null exactly like a missing one.
	if not node.is_visible_in_tree():
		return null
	return node.global_position


func reserved_points() -> Array[Vector3]:
	# Placed stations and the open segment's frozen waypoint of the CURRENT
	# area: other content keeps clear of them. Read-only query.
	var points: Array[Vector3] = []
	if state == null or not is_quest_area():
		return points
	var quest_state := quest()
	for point: Variant in quest_state.placements().values():
		if point is Vector3:
			points.append(point)
	var segment := quest_state.segment()
	if int(segment.get("state", InsightQuestState.Segment.NONE)) >= InsightQuestState.Segment.WALKING:
		points.append(segment.get("waypoint", Vector3.ZERO))
	return points


func snapshot() -> Dictionary:
	return {"area": area, "seed": seed_value, "placements": placements, "live_sites": sites.size(),
		"seen": _seen.keys(), "probes": probes_used, "max_probes_in_frame": max_probes_in_frame,
		"heading_cycles_failed": heading_cycles_failed, "placement_cycles_failed": placement_cycles_failed,
		"relaxed_placements": relaxed_placements, "notices": notices_sent, "task": _task_key}


# ------------------------------------------------------------------ tasks --

func _reset_task() -> void:
	_task_key = ""
	_task_index = 0
	_task_cycle = 0
	_task_wait = 0.0
	_task_fallback = null


func _run_task(delta: float) -> void:
	# ONE bounded placement task per frame (see PLACEMENT).
	var quest_state := quest()
	var rank := state.insight.get_rank()
	var key := ""
	var segment := quest_state.segment()
	var segment_state := int(segment.get("state", InsightQuestState.Segment.NONE))
	if segment_state == InsightQuestState.Segment.HEADING:
		if not quest_state.is_segment_anchored():
			# Legacy adapter only: anchor the open segment where the player is.
			quest_state.anchor_segment(player.global_position)
			return
		key = "heading:" + String(segment.get("to", &""))
	else:
		for station in [quest_state.next_station(), InsightQuestState.STATION_MIRROR]:
			if quest_state.needs_placement(station, rank):
				key = "place:" + String(station)
				break
	if key.is_empty():
		_reset_task()
		return
	if key != _task_key:
		_reset_task()
		_task_key = key
	if _task_wait > 0.0:
		_task_wait = maxf(0.0, _task_wait - maxf(0.0, delta))
		return
	if key.begins_with("heading:"):
		_heading_step(segment)
	else:
		_placement_step(StringName(key.substr(6)), rank)


func _cycle_rng(salt: String) -> RandomNumberGenerator:
	# Independent quest stream (see PLACEMENT): area seed, task and cycle.
	var rng := RandomNumberGenerator.new()
	rng.seed = hash([seed_value, "insight_quest", salt, _task_cycle])
	return rng


func _heading_step(segment: Dictionary) -> void:
	var rules := quest().rules
	var from2: Vector2 = segment.get("from", Vector2.ZERO)
	var origin := Vector3(from2.x, player.global_position.y, from2.y)
	var count := rules.heading_candidates
	var start := _cycle_rng("heading:" + String(segment.get("to", &""))).randf_range(0.0, TAU)
	var budget := rules.probes_per_frame
	var used := 0
	while used < budget and _task_index < count:
		var angle := start + TAU * float(_task_index) / float(count)
		_task_index += 1
		used += 1
		var heading := Vector2(cos(angle), sin(angle))
		var raw := origin + Vector3(heading.x, 0.0, heading.y) * rules.waypoint_distance()
		var waypoint: Variant = _safe_point(raw, true, true)
		if not (waypoint is Vector3):
			continue
		if _path_clear(origin, waypoint):
			_freeze(heading, waypoint)
			return
		if _task_fallback == null:
			_task_fallback = [heading, waypoint]
	_note_probes(used)
	if _task_index >= count:
		if _task_fallback is Array:
			var chosen: Array = _task_fallback
			_freeze(chosen[0], chosen[1])
			return
		heading_cycles_failed += 1
		_task_cycle += 1
		_task_index = 0
		_task_wait = rules.retry_seconds


func _freeze(heading: Vector2, waypoint: Vector3) -> void:
	if quest().freeze_heading(heading, waypoint):
		_reset_task()
		_dirty = true


func _placement_step(station: StringName, rank: int) -> void:
	var quest_state := quest()
	var rules := quest_state.rules
	var feet := player.global_position
	var candidates: Array[Vector3] = []
	var relaxed := _task_cycle >= MAX_STRICT_CYCLES
	var rng := _cycle_rng("place:" + String(station))
	var start := rng.randf_range(0.0, TAU)
	if relaxed:
		for radius: float in RELAXED_RADII:
			for slot in range(8):
				var angle := start + TAU * float(slot) / 8.0
				candidates.append(feet + Vector3(cos(angle), 0.0, sin(angle)) * radius)
	elif station == InsightQuestState.STATION_TRACE_1:
		var radius := rng.randf_range(rules.first_trace_min_radius, rules.first_trace_max_radius)
		for slot in range(rules.heading_candidates):
			var angle := start + TAU * float(slot) / float(rules.heading_candidates)
			candidates.append(feet + Vector3(cos(angle), 0.0, sin(angle)) * radius)
	elif station == InsightQuestState.STATION_MIRROR:
		var shrine: Variant = quest_state.get_placement(InsightQuestState.STATION_SHRINE)
		var center: Vector3 = shrine if shrine is Vector3 else feet
		for slot in range(rules.heading_candidates):
			var angle := start + TAU * float(slot) / float(rules.heading_candidates)
			candidates.append(center + Vector3(cos(angle), 0.0, sin(angle)) * rules.mirror_radius)
	else:
		var waypoint: Vector3 = quest_state.segment().get("waypoint", feet)
		# Far from the player the waypoint validated at freeze time is used
		# as is (see PLACEMENT): no floor may be loaded out there.
		if _flat(waypoint, feet) > PHYSICS_RANGE:
			if quest_state.record_placement(station, waypoint, rank):
				_on_placed(station)
			return
		for ring: float in rules.station_jitter:
			if ring <= 0.0:
				candidates.append(waypoint)
				continue
			for slot in range(6):
				var angle := start + TAU * float(slot) / 6.0
				candidates.append(waypoint + Vector3(cos(angle), 0.0, sin(angle)) * ring)
	var budget := rules.probes_per_frame
	var used := 0
	while used < budget and _task_index < candidates.size():
		var candidate := candidates[_task_index]
		_task_index += 1
		used += 1
		candidate.y = feet.y
		var point: Variant = _safe_point(candidate, not relaxed, not relaxed)
		if point is Vector3 and quest_state.record_placement(station, point, rank):
			if relaxed:
				relaxed_placements += 1
			_note_probes(used)
			_on_placed(station)
			return
	_note_probes(used)
	if _task_index >= candidates.size():
		placement_cycles_failed += 1
		_task_cycle += 1
		_task_index = 0
		_task_wait = rules.retry_seconds


func _on_placed(station: StringName) -> void:
	_reset_task()
	_dirty = true
	var seen_key := String(area) + ":" + String(station)
	if _seen.has(seen_key):
		return
	_seen[seen_key] = true
	notices_sent += 1
	GameAudio.play_sfx(&"insight_reveal")
	var definition := get_definition(station)
	if definition == null or definition.visual_kind == "traces":
		notice.emit(LocText.msg("Dune Sight reveals the Lost Tracks. Approach to examine them."))
		return
	notice.emit(LocText.msg("Dune Sight reveals a {site}. Approach to examine it.",
		{"site": LocText.msg(definition.display_name)}))


func _note_probes(count: int) -> void:
	probes_used += count
	max_probes_in_frame = maxi(max_probes_in_frame, count)


# ------------------------------------------------------------------ probes --

func _safe_point(candidate: Vector3, spaced: bool, keep_clear: bool) -> Variant:
	# Hard safety (bounds, not on the player, floor, no obstacle) plus, when
	# asked, the cosmetic spacing from reserved points and other stations.
	if not candidate.is_finite() or not AreaBounds.contains(bounds, candidate, WALL_MARGIN):
		return null
	if _flat(candidate, player.global_position) < PLAYER_CLEARANCE:
		return null
	if keep_clear and reserved_points_provider.is_valid():
		var external: Variant = reserved_points_provider.call()
		if external is Array:
			for other: Variant in external:
				if other is Vector3 and _flat(candidate, other) < KEEP_CLEAR:
					return null
	if spaced:
		for other: Variant in quest().placements().values():
			if other is Vector3 and _flat(candidate, other) < STATION_SPACING:
				return null
	return _grounded(candidate)


func _grounded(candidate: Vector3) -> Variant:
	# One floor ray and one obstacle probe on world layer 1 (placement time
	# only). Without a physics world the bounds checks alone decide.
	var space := _space()
	if space == null:
		return candidate
	_ray.from = candidate + Vector3(0.0, RAY_UP, 0.0)
	_ray.to = candidate - Vector3(0.0, RAY_DOWN, 0.0)
	var hit := space.intersect_ray(_ray)
	if hit.is_empty():
		return null
	var normal: Vector3 = hit.get("normal", Vector3.ZERO)
	var ground: Vector3 = hit.get("position", candidate)
	if normal.y < 0.7 or absf(ground.y - candidate.y) > MAX_FLOOR_STEP:
		return null
	_probe.transform = Transform3D(Basis.IDENTITY, ground + Vector3(0.0, PROBE_HEIGHT, 0.0))
	if not space.intersect_shape(_probe, 1).is_empty():
		return null
	return ground


func _path_clear(from: Vector3, to: Vector3) -> bool:
	# Two small probes along the line (preference only, see PLACEMENT).
	var space := _space()
	if space == null:
		return true
	for fraction in [1.0 / 3.0, 2.0 / 3.0]:
		var point := from.lerp(to, float(fraction))
		_path_probe.transform = Transform3D(Basis.IDENTITY, Vector3(point.x, to.y + PROBE_HEIGHT, point.z))
		if not space.intersect_shape(_path_probe, 1).is_empty():
			return false
	return true


func _space() -> PhysicsDirectSpaceState3D:
	if player.is_inside_tree() and player.get_world_3d() != null:
		return player.get_world_3d().direct_space_state
	return null


static func _flat(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()


# ------------------------------------------------------------ presentation --

func _update_presentation() -> void:
	var rank := state.insight.get_rank()
	for id: StringName in sites:
		var node: Node3D = sites[id]
		if not node.is_visible_in_tree():
			continue
		var definition := get_definition(id)
		var distance := player.global_position.distance_to(node.global_position)
		var available := quest().is_available(id, rank)
		var label := node.get_node("Hint") as Label3D
		label.visible = distance <= HINT_RANGE and available
		var prompt := node.get_node("InteractionPrompt") as Sprite3D
		prompt.visible = false
		var text := LocText.translate(definition.display_name)
		if available and distance <= InsightDiscoveryModel.INTERACT_DISTANCE:
			if block_hint.is_empty():
				prompt.visible = true
			else:
				text += "\n" + LocText.translate(block_hint)
		if label.text != text:
			label.text = text
	_update_compass()
	_update_arrival_notice(rank)


func _update_arrival_notice(rank: int) -> void:
	# ONE short toast when a walked segment arrives but the next station needs
	# a higher Insight rank (no repeated flood: keyed by station and rank).
	var quest_state := quest()
	var segment := quest_state.segment()
	if int(segment.get("state", 0)) != InsightQuestState.Segment.ARRIVED:
		return
	var station := StringName(segment.get("to", &""))
	var needed := InsightQuestState.required_rank(station)
	if rank >= needed:
		return
	var key := String(station) + ":" + str(rank)
	if _arrived_notice == key:
		return
	_arrived_notice = key
	notices_sent += 1
	notice.emit(LocText.msg("The trail goes on, but your sight fails here. Insight {rank} is needed.", {"rank": needed}))


func objective() -> Variant:
	# A SHORT objective line for the HUD (LocText descriptor) or null. Hidden
	# at Insight 0 and once nothing is left to do.
	if state == null or state.insight.get_rank() <= 0:
		return null
	var quest_state := quest()
	var rank := state.insight.get_rank()
	if not is_quest_area():
		if quest_state.next_station() != &"" or (quest_state.mirror_revealed() \
				and not state.insight.has_discovered(&"insight.thirsting_saint")):
			return LocText.msg("Insight quest: continues on the surface")
		return null
	var next := quest_state.next_station()
	var traces := quest_state.traces_completed()
	if next == &"":
		if quest_state.mirror_revealed() and not state.insight.has_discovered(&"insight.thirsting_saint"):
			return LocText.msg("Mirrored Oasis revealed (optional)")
		return null
	var segment := quest_state.segment()
	var segment_state := int(segment.get("state", InsightQuestState.Segment.NONE))
	if StringName(segment.get("to", &"")) == next and segment_state == InsightQuestState.Segment.HEADING:
		return LocText.msg("Lost Tracks {count}/3: reading the tracks...", {"count": traces})
	if StringName(segment.get("to", &"")) == next and segment_state == InsightQuestState.Segment.WALKING:
		var metres := ceili(quest_state.segment_remaining())
		if next == InsightQuestState.STATION_CACHE:
			return LocText.msg("Follow the last tracks: {metres} m", {"metres": metres})
		if next == InsightQuestState.STATION_SHRINE:
			return LocText.msg("Follow the memory to the shrine: {metres} m", {"metres": metres})
		return LocText.msg("Lost Tracks {count}/3: follow the tracks, {metres} m", {"count": traces, "metres": metres})
	if rank < InsightQuestState.required_rank(next):
		return LocText.msg("Insight {rank} needed to see where the trail leads", {"rank": InsightQuestState.required_rank(next)})
	var point: Variant = quest_state.get_placement(next)
	if point is Vector3:
		var definition := get_definition(next)
		return LocText.msg("Examine the {site}: {metres} m", {"site": LocText.msg(definition.display_name),
			"metres": ceili(_flat(point, player.global_position))})
	return LocText.msg("Lost Tracks {count}/3: searching the sand...", {"count": traces})


# ----------------------------------------------------------------- visuals --

func _update_trail() -> void:
	# Footprints + a chevron from the station the open segment starts at,
	# along its FROZEN heading (completed traces keep pointing the way).
	var quest_state := quest()
	var segment := quest_state.segment()
	var frozen := int(segment.get("state", 0)) >= InsightQuestState.Segment.WALKING
	for id: StringName in sites:
		var node: Node3D = sites[id]
		var trail := node.get_node_or_null(^"Trail") as Node3D
		if trail != null:
			node.remove_child(trail)
			trail.queue_free()
	if not frozen:
		return
	var from: Vector2 = segment.get("from", Vector2.ZERO)
	var heading: Vector2 = segment.get("heading", Vector2.RIGHT)
	for id: StringName in sites:
		var node: Node3D = sites[id]
		if Vector2(node.global_position.x, node.global_position.z).distance_to(from) > 0.5:
			continue
		var trail := Node3D.new()
		trail.name = "Trail"
		node.add_child(trail)
		# Local +Z along the frozen heading (x, z).
		trail.rotation.y = atan2(heading.x, heading.y)
		for step in range(FOOTPRINTS):
			_box(trail, Vector3(0.16, 0.02, 0.3), Vector3(0.22 if step % 2 == 0 else -0.22, 0.03,
				1.2 + float(step) * FOOTPRINT_SPACING), TRAIL_COLOR)
		_chevron(trail, 1.2 + float(FOOTPRINTS) * FOOTPRINT_SPACING, TRAIL_COLOR)


func _update_compass() -> void:
	# A small ground chevron ahead of the player along the frozen heading,
	# only while that segment is being walked (the search direction).
	var segment := quest().segment()
	var walking := int(segment.get("state", 0)) == InsightQuestState.Segment.WALKING
	if not walking:
		if _compass != null:
			_compass.visible = false
		return
	if _compass == null:
		_compass = Node3D.new()
		_compass.name = "TrailCompass"
		add_child(_compass)
		_chevron(_compass, 0.0, TRAIL_COLOR)
	var heading: Vector2 = segment.get("heading", Vector2.RIGHT)
	_compass.visible = true
	_compass.global_position = player.global_position + Vector3(heading.x, 0.0, heading.y) * COMPASS_DISTANCE \
		+ Vector3(0.0, 0.02, 0.0)
	_compass.rotation = Vector3(0.0, atan2(heading.x, heading.y), 0.0)


func _clear_nodes() -> void:
	for node in sites.values():
		remove_child(node)
		node.queue_free()
	sites.clear()
	if _compass != null:
		remove_child(_compass)
		_compass.queue_free()
		_compass = null
	_synced_rank = -1
	_dirty = true


func _build_site(definition: InsightDiscoveryDefinition, point: Vector3) -> void:
	# A plain visual node (no collision); its presence is decided by the
	# quest in ensure_sites(). The fallback meshes are replaceable placeholders.
	var gate := Node3D.new()
	gate.name = String(definition.id)
	var completed := quest().is_completed(definition.id)
	gate.set_meta(&"completed", completed)
	add_child(gate)
	gate.global_position = point
	sites[definition.id] = gate
	var custom: Node = definition.visual_scene.instantiate() if definition.visual_scene != null else null
	if custom is Node3D:
		gate.add_child(custom)
	else:
		if custom != null:
			custom.free()
		_build_placeholder(gate, definition.visual_kind, completed)
	var label := Label3D.new()
	label.name = "Hint"
	# advance() writes already translated text every frame.
	label.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	label.text = LocText.translate(definition.display_name)
	label.position.y = 3.0
	label.pixel_size = 0.01
	label.font_size = 28
	label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	label.modulate = Color(0.65, 0.95, 1.0)
	label.visible = false
	gate.add_child(label)
	var prompt := WorldPrompt.new()
	prompt.name = "InteractionPrompt"
	prompt.position.y = 2.1
	prompt.visible = false
	gate.add_child(prompt)


func _build_placeholder(parent: Node3D, kind: String, completed: bool = false) -> void:
	var cyan := TRACE_COLOR
	match kind:
		"traces":
			# Investigated traces fade to a faint ring of prints.
			var tone := Color(cyan.r, cyan.g, cyan.b, 0.22) if completed else cyan
			for step in range(6):
				_box(parent, Vector3(0.16, 0.025, 0.32), Vector3(0.25 if step % 2 == 0 else -0.25,
					0.04, float(step) * 0.45 - 1.1), tone)
			if not completed:
				var shape := CapsuleMesh.new()
				shape.radius = 0.22
				shape.height = 1.4
				_mesh(parent, shape, Vector3(0, 0.9, -1.6), Color(0.5, 0.8, 1, 0.18))
				_box(parent, Vector3(0.9, 0.06, 0.35), Vector3(0.0, 0.05, 0.6), Color(0.62, 0.5, 0.35, 0.8))
		"cache":
			for part: Array in CACHE_MODEL:
				_box(parent, part[0], part[1], part[2])
		"shrine":
			_box(parent, Vector3(1.3, 0.15, 1.3), Vector3(0, 0.1, 0), cyan)
			_box(parent, Vector3(0.5, 1.3, 0.5), Vector3(0, 0.8, 0), Color(0.55, 0.45, 0.8, 0.5))
			var orb := SphereMesh.new()
			orb.radius = 0.24
			orb.height = 0.48
			_mesh(parent, orb, Vector3(0, 1.7, 0), Color(1, 0.85, 0.4, 0.75))
		"mirror":
			# A still, sky-coloured pool ringed by pale stones, with
			# an UPSIDE-DOWN kneeling figure "under" the surface (the Saint's
			# reflection). Purely cosmetic: no collision, area or script.
			var pool := CylinderMesh.new()
			pool.top_radius = 1.6
			pool.bottom_radius = 1.6
			pool.height = 0.02
			pool.radial_segments = 32
			_mesh(parent, pool, Vector3(0, 0.03, 0), Color(0.55, 0.85, 1.0, 0.55))
			for index in range(8):
				var angle := TAU * float(index) / 8.0
				_box(parent, Vector3(0.32, 0.22, 0.32), Vector3(cos(angle) * 1.85, 0.11, sin(angle) * 1.85),
					Color(0.92, 0.88, 0.78, 0.8))
			_box(parent, Vector3(0.7, 0.01, 1.0), Vector3(0, 0.045, -0.1), Color(0.75, 0.95, 1.0, 0.3))
			var head := CylinderMesh.new()
			head.top_radius = 0.2
			head.bottom_radius = 0.2
			head.height = 0.01
			_mesh(parent, head, Vector3(0, 0.05, 0.55), Color(0.85, 0.97, 1.0, 0.35))
			var halo := CylinderMesh.new()
			halo.top_radius = 0.34
			halo.bottom_radius = 0.34
			halo.height = 0.008
			_mesh(parent, halo, Vector3(0, 0.048, 0.55), Color(1.0, 0.9, 0.55, 0.35))


func _chevron(parent: Node3D, forward: float, color: Color) -> void:
	# Two flat bars forming a ">" pointing along the parent's +Z.
	for side in [-1.0, 1.0]:
		var bar := MeshInstance3D.new()
		var shape := BoxMesh.new()
		shape.size = Vector3(0.12, 0.02, 0.7)
		bar.mesh = shape
		bar.position = Vector3(0.22 * float(side), 0.035, forward - 0.22)
		bar.rotation.y = -0.6 * float(side)
		bar.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		bar.material_override = _material(color)
		parent.add_child(bar)


func _box(parent: Node3D, size: Vector3, offset: Vector3, color: Color) -> void:
	var shape := BoxMesh.new()
	shape.size = size
	_mesh(parent, shape, offset, color)


func _mesh(parent: Node3D, shape: Mesh, offset: Vector3, color: Color) -> void:
	var visual := MeshInstance3D.new()
	visual.mesh = shape
	visual.position = offset
	visual.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	visual.material_override = _material(color)
	parent.add_child(visual)


static func _material(color: Color) -> StandardMaterial3D:
	var material := StandardMaterial3D.new()
	material.albedo_color = color
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	return material
