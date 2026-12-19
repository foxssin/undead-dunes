extends Node

# ---------------------------------------------------------------------------
# NecromancerController: the run-owned Necromancer pressure of a world whose
# MapDefinition carries a NecromancerPlan (today only the Necropolis;
# docs/ARCHITECTURE.md "Necromancer"). Composed by the Arena only for such a
# world, in every run mode; advanced once per PLAYING frame right before the
# SpawnDirector, so this frame's reservations already count for ordinary
# arrivals. Pause, modals, travel, SECURED and RESULT never advance it.
#
# ARRIVALS
# From plan.first_arrival_seconds of REAL active run time (the Arena clock,
# not the director's Timed pacing clock) it keeps up to plan.max_casters
# living casters. Each one comes through SpawnDirector.spawn_definition (an
# off-screen, wall- and scenery-checked point, the hard cap and every slot
# reservation respected) with REGULAR provenance, the director's health
# curve and XP policy, so its genuine kill is an ordinary rewarded kill. A
# caster also needs a free slot under the director's ordinary cap (boss and
# Cistern pressure included). SpawnDirector.spawning_enabled = false (a clean
# test arena) stops arrivals as it stops the ordinary schedule.
#
# RAISING (per living caster, its own clock, active time only)
# Every plan.raise_interval_seconds (first at plan.first_raise_seconds of the
# caster's life) it may raise up to plan.raise_count Walkers:
#   room     min(raise_count, per-caster cap - living children, global cap -
#            living raised Walkers (orphans included) - every pending grave,
#            free slots under the ordinary cap)
#   graves   points 1.8..3.6 m around the caster from this controller's OWN
#            RNG stream (never the director's): inside the walls, off solid
#            scenery, away from the player, other graves and living bodies
#   reserve  SpawnDirector.reserve_slots(owner, n), all or nothing; a refusal
#            skips the raise (retry after raise_retry_seconds)
#   warning  a pixel jade grave per point for plan.warning_seconds (a stepped
#            countdown fill); the caster glows while casting
#   release  each grave is re-checked (walls, scenery, player clearance,
#            bodies, caps); a safe one spawns ONE plan.minion through the
#            owner's reservation, the rest is skipped; the reservation
#            remainder is always released
# A caster that dies or leaves the tree (death, distance cleanup, cap
# replacement, travel clear-up, secured retirement, teardown) cancels its
# pending graves at once and frees its reservation; its living Walkers stay
# (orphans) and keep counting towards the global cap until they are gone.
#
# PRESSURE WINDOWS: while the Arena's pause_reason answers non-empty (a boss
# event or live boss, a due Survival victory, a timeline or encounter
# arrival hold, another encounter's scripted activity) nothing arrives,
# no raise clock runs and every pending grave is cancelled (skipped, not
# delayed), so a boss or exclusive encounter never meets a backlog.
#
# RAISED WALKERS (attribution, set by the spawn's setup Callable, i.e. BEFORE
# enemy_spawned and add_child)
#   the plain shipped Walker definition and scene (no ordinary Walker is
#   changed), the existing PROVENANCE_SUMMONED stamp and summoned_enemies
#   group (no qualified-time hits, no Ultimate charge, no Coin / medkit),
#   xp_reward 0, plus RAISED_GROUP and RAISED_BY_META. The Arena's kill
#   pipeline sends a death carrying that mark to its reward-free branch: no
#   kill count, XP shard, drops, Coins, medkits, progress kill facts,
#   mastery, Ultimate charge or on-kill procs (proc state is cleaned up
#   only). The Walkers' melee and flesh throw stay fully dangerous.
#
# PRESENTATION: the graves reuse the specialist ground shader
# (EnemySpecialistPixelArt.STYLE_GRAVE_CIRCLE, 0.1 m cells, no TIME, no soft
# gradient). Views are prewarmed lazily into a small bounded pool under this
# node (never under Effects, which travel clears) and reused; a release plays
# three ACTIVE then three REMNANT frames at 12 fps, a cancel just hides.
# ---------------------------------------------------------------------------

const PlanScript := preload("res://scripts/definitions/necromancer_plan.gd")
const DamageSource := preload("res://scripts/combat/damage_source.gd")
const Art := preload("res://scripts/presentation/enemy_specialist_pixel_art.gd")

const SUMMONED_GROUP := &"summoned_enemies"
const RAISED_GROUP := &"raised_minions"
const RAISED_BY_META := &"raised_by"
const OWNER_PREFIX := "necromancer:"
const GRAVE_LIFT := 0.05
# Countdown fill quantised to this many steps (pixel-stepped, no smooth sweep).
const WARNING_STEPS := 6
const CUE_FRAMES := Art.ACTIVE_FRAMES + Art.REMNANT_FRAMES


class Grave:
	var point := Vector3.ZERO
	var view: MeshInstance3D = null


class Caster:
	var id: int = 0
	var node: Node3D = null
	var owner_key: StringName = &""
	var clock: float = 0.0
	var warning_left: float = 0.0
	var graves: Array[Grave] = []


var plan: Resource = null
var source_plan: Resource = null
var director: SpawnDirector = null
var player: Node3D = null
var enemies: Node3D = null
var clock: Callable
var pause_reason: Callable
var bounds: Rect2 = Rect2()
var blocked: Array[Rect2] = []
var enabled := false
var rng := RandomNumberGenerator.new()

var _casters: Dictionary = {}
var _minions: Dictionary = {}
var _next_arrival: float = 0.0
var _paused := false
var _views: Array[MeshInstance3D] = []
# Release cues in flight: view -> age (seconds).
var _cues: Dictionary = {}

# Diagnostics (tests / inspector; gameplay never reads them).
var casters_spawned: int = 0
var arrivals_refused: int = 0
var casters_lost: int = 0
var raises_started: int = 0
var raises_skipped: int = 0
var graves_shown: int = 0
var graves_unsafe: int = 0
var graves_refused: int = 0
var graves_cancelled: int = 0
var minions_raised: int = 0
var pressure_pauses: int = 0
var views_created: int = 0


func setup(spawn_director: SpawnDirector, player_node: Node3D, enemy_root: Node3D, world: MapDefinition,
		run_clock: Callable, pause_query: Callable, seed_value: int = 0) -> void:
	director = spawn_director
	player = player_node
	enemies = enemy_root
	clock = run_clock
	pause_reason = pause_query
	source_plan = world.necromancer_plan if world != null else null
	if source_plan != null and source_plan.get_script() == PlanScript and bool(source_plan.call(&"is_usable")):
		plan = source_plan.call(&"sanitized")
	if seed_value != 0:
		rng.seed = seed_value * 4241 + 29
	else:
		rng.randomize()


func is_configured() -> bool:
	return plan != null and director != null


func set_area_context(area_bounds: Rect2, area_blocked: Array, area_map: MapDefinition) -> void:
	# Arena._apply_area_context: only an area of the plan's own world hosts it.
	bounds = area_bounds
	blocked.clear()
	for item: Variant in area_blocked:
		if item is Rect2:
			blocked.append(item)
	enabled = is_configured() and area_map != null and area_map.necromancer_plan == source_plan
	if not enabled:
		cancel_all()
		for view: MeshInstance3D in _cues.keys():
			_hide_view(view)
	for record: Caster in _casters.values():
		if is_instance_valid(record.node) and record.node.has_method(&"bind_room"):
			record.node.call(&"bind_room", bounds, float(plan.get(&"edge_preferred_distance")),
				float(plan.get(&"edge_min_distance")))


static func is_raised_minion(enemy: Node) -> bool:
	# The explicit mark the Arena's kill pipeline keys on (never a guess).
	return is_instance_valid(enemy) and enemy.is_in_group(RAISED_GROUP) and enemy.has_meta(RAISED_BY_META)


# ------------------------------------------------------------------ frame --

func advance(delta: float) -> void:
	# One PLAYING frame (Arena.advance_frame, before the SpawnDirector).
	if not enabled or not is_finite(delta) or delta < 0.0:
		return
	_advance_cues(delta)
	_prune()
	var reason: Variant = pause_reason.call() if pause_reason.is_valid() else &""
	if String(reason) != "":
		if not _paused:
			pressure_pauses += 1
			cancel_all()
		_paused = true
		return
	_paused = false
	var now := float(clock.call()) if clock.is_valid() else 0.0
	_advance_arrivals(now)
	for record: Caster in _casters.values():
		_advance_caster(record, delta, now)


func _advance_arrivals(now: float) -> void:
	# Arrivals belong to the director's schedule: its spawning_enabled switch
	# (a clean test arena) stops them too. Raises of living casters go on.
	if not director.spawning_enabled:
		return
	if now < float(plan.get(&"first_arrival_seconds")) or now < _next_arrival:
		return
	if living_casters() >= int(plan.get(&"max_casters")):
		return
	if spawn_caster(now) == null:
		arrivals_refused += 1
		_next_arrival = now + float(plan.get(&"arrival_retry_seconds"))
	else:
		_next_arrival = now + float(plan.get(&"arrival_interval_seconds"))


func _advance_caster(record: Caster, delta: float, now: float) -> void:
	if not _alive(record.node):
		return
	record.clock -= delta
	if record.graves.is_empty():
		if record.clock <= 0.0:
			if _start_raise(record):
				record.clock = float(plan.get(&"raise_interval_seconds"))
			else:
				raises_skipped += 1
				record.clock = float(plan.get(&"raise_retry_seconds"))
		return
	record.warning_left -= delta
	var total := float(plan.get(&"warning_seconds"))
	var progress := clampf(1.0 - record.warning_left / total, 0.0, 1.0)
	var stepped := floorf(progress * float(WARNING_STEPS)) / float(WARNING_STEPS)
	for grave in record.graves:
		_set_progress(grave.view, stepped)
	if record.node.has_method(&"set_cast_progress"):
		record.node.call(&"set_cast_progress", progress)
	if record.warning_left <= 0.0:
		_release(record, now)


# --------------------------------------------------------------- arrivals --

func spawn_caster(now: float, at_position: Variant = null) -> Node3D:
	# The one caster path (the schedule above; tests may pass a point). Caps,
	# capacity and the hard cap are always respected; null = refused.
	if not is_configured() or living_casters() >= int(plan.get(&"max_casters")) or free_ordinary_slots() < 1:
		return null
	var caster_definition: EnemyDefinition = plan.get(&"caster")
	var modifiers := {"provenance": DamageSource.PROVENANCE_REGULAR, "setup": _prepare_caster}
	if director.model != null:
		modifiers["health_multiplier"] = director.model.health_multiplier(now)
		modifiers["xp_reward"] = director.model.xp_for(caster_definition.xp_reward, now, false)
	var enemy := director.spawn_definition(caster_definition, modifiers, at_position)
	if enemy == null:
		return null
	var record := Caster.new()
	record.id = enemy.get_instance_id()
	record.node = enemy
	record.owner_key = StringName(OWNER_PREFIX + str(record.id))
	record.clock = float(plan.get(&"first_raise_seconds"))
	_casters[record.id] = record
	enemy.defeated.connect(_on_caster_defeated.bind(record.id))
	enemy.tree_exiting.connect(drop_caster.bind(record.id), CONNECT_ONE_SHOT)
	casters_spawned += 1
	return enemy


func _prepare_caster(enemy: Node3D) -> void:
	if enemy.has_method(&"bind_room"):
		enemy.call(&"bind_room", bounds, float(plan.get(&"edge_preferred_distance")), float(plan.get(&"edge_min_distance")))


func _on_caster_defeated(_enemy: Node3D, caster_id: int) -> void:
	drop_caster(caster_id)


func drop_caster(caster_id: int) -> void:
	# Death or removal of a caster: its pending graves end NOW (idempotent).
	var record: Caster = _casters.get(caster_id, null)
	if record == null:
		return
	_cancel_graves(record)
	_casters.erase(caster_id)
	casters_lost += 1


# ----------------------------------------------------------------- raising --

func _start_raise(record: Caster) -> bool:
	var room := mini(int(plan.get(&"raise_count")), int(plan.get(&"max_children_per_caster")) - children_of(record.id))
	room = mini(room, int(plan.get(&"max_minions_total")) - living_minions() - pending_graves())
	room = mini(room, free_ordinary_slots())
	if room <= 0:
		return false
	var points := find_graves(record.node.global_position, room)
	if points.is_empty() or not director.reserve_slots(record.owner_key, points.size()):
		return false
	for point in points:
		var grave := Grave.new()
		grave.point = point
		grave.view = _show_view(point)
		record.graves.append(grave)
	record.warning_left = float(plan.get(&"warning_seconds"))
	graves_shown += points.size()
	raises_started += 1
	if record.node.has_method(&"set_casting"):
		record.node.call(&"set_casting", true)
	return true


func find_graves(center: Vector3, count: int) -> Array[Vector3]:
	var chosen: Array[Vector3] = []
	var low := float(plan.get(&"grave_min_distance"))
	var high := float(plan.get(&"grave_max_distance"))
	for _grave in range(count):
		for _try in range(int(plan.get(&"grave_tries"))):
			var angle := rng.randf() * TAU
			var distance := lerpf(low, high, rng.randf())
			var point := Vector3(center.x + cos(angle) * distance, center.y, center.z + sin(angle) * distance)
			if is_safe_grave(point, chosen):
				chosen.append(point)
				break
	return chosen


func is_safe_grave(point: Vector3, others: Array[Vector3] = [], exclude: Caster = null) -> bool:
	# Placement AND release rule: inside the walls, off solid scenery, away
	# from the player, from other graves (pending ones of every caster except
	# `exclude`, plus `others`) and from every living body.
	if not point.is_finite():
		return false
	if AreaBounds.is_bounded(bounds) and not AreaBounds.contains(bounds, point, float(plan.get(&"grave_wall_margin"))):
		return false
	if not AreaBounds.is_clear(blocked, point, float(plan.get(&"grave_obstacle_margin"))):
		return false
	if is_instance_valid(player) and _flat(point, player.global_position) < float(plan.get(&"grave_player_clearance")):
		return false
	var spacing := float(plan.get(&"grave_spacing"))
	for other in others:
		if _flat(point, other) < spacing:
			return false
	for record: Caster in _casters.values():
		if record == exclude:
			continue
		for grave in record.graves:
			if _flat(point, grave.point) < spacing:
				return false
	if enemies != null:
		var clearance := float(plan.get(&"grave_body_clearance"))
		for body in enemies.get_children():
			if body is Node3D and not bool(body.get(&"is_dead")) and _flat(point, (body as Node3D).global_position) < clearance:
				return false
	return true


func _release(record: Caster, now: float) -> void:
	if record.node.has_method(&"set_casting"):
		record.node.call(&"set_casting", false)
	var graves := record.graves.duplicate()
	record.graves.clear()
	var raised := false
	for grave: Grave in graves:
		var allowed := children_of(record.id) < int(plan.get(&"max_children_per_caster")) \
			and living_minions() + pending_graves() < int(plan.get(&"max_minions_total"))
		if not allowed or not is_safe_grave(grave.point, [], record):
			graves_unsafe += 1
			_hide_view(grave.view)
			continue
		var modifiers := {"reservation": record.owner_key, "provenance": DamageSource.PROVENANCE_SUMMONED,
			"xp_reward": 0, "setup": _mark_minion.bind(record.id)}
		if director.model != null:
			modifiers["health_multiplier"] = director.model.health_multiplier(now)
		var minion := director.spawn_definition(plan.get(&"minion") as EnemyDefinition, modifiers, grave.point)
		if minion == null:
			graves_refused += 1
			_hide_view(grave.view)
			continue
		_track_minion(minion, record.id)
		_play_cue(grave.view)
		raised = true
	# Whatever was not consumed goes back to the director (never leaks).
	director.release_owner(record.owner_key)
	# One release per successful cast, even when several graves opened.
	if raised and _alive(record.node) and record.node.has_method(&"release_cast"):
		record.node.call(&"release_cast")


func _mark_minion(enemy: Node3D, caster_id: int) -> void:
	# Runs inside spawn_definition BEFORE the enemy is announced or added.
	enemy.add_to_group(SUMMONED_GROUP)
	enemy.add_to_group(RAISED_GROUP)
	enemy.set_meta(RAISED_BY_META, caster_id)


func _track_minion(minion: Node3D, caster_id: int) -> void:
	var id := minion.get_instance_id()
	_minions[id] = caster_id
	minion.defeated.connect(_on_minion_defeated.bind(id))
	minion.tree_exiting.connect(forget_minion.bind(id), CONNECT_ONE_SHOT)
	minions_raised += 1


func _on_minion_defeated(_enemy: Node3D, minion_id: int) -> void:
	forget_minion(minion_id)


func forget_minion(minion_id: int) -> void:
	_minions.erase(minion_id)


func _cancel_graves(record: Caster) -> void:
	if not record.graves.is_empty():
		graves_cancelled += record.graves.size()
		for grave in record.graves:
			_hide_view(grave.view)
		record.graves.clear()
	if director != null:
		director.release_owner(record.owner_key)
	if is_instance_valid(record.node) and record.node.has_method(&"set_casting"):
		record.node.call(&"set_casting", false)


func cancel_all() -> void:
	# Pressure windows, a foreign area and the secured finale: every pending
	# grave ends without a Walker; the casters keep their raise clocks.
	for record: Caster in _casters.values():
		_cancel_graves(record)


func debug_ready_raise(caster: Node3D) -> void:
	# Test / fixture hook: the caster's next raise is due on the next frame.
	# Every gate (caps, capacity, placement, pressure windows) still applies.
	var record: Caster = _casters.get(caster.get_instance_id() if is_instance_valid(caster) else 0, null)
	if record != null:
		record.clock = 0.0


# ------------------------------------------------------------------ counts --

func living_casters() -> int:
	var count := 0
	for record: Caster in _casters.values():
		if _alive(record.node):
			count += 1
	return count


func living_minions() -> int:
	var count := 0
	for id: int in _minions:
		if _alive(instance_from_id(id) as Node3D):
			count += 1
	return count


func children_of(caster_id: int) -> int:
	var count := 0
	for id: int in _minions:
		if int(_minions[id]) == caster_id and _alive(instance_from_id(id) as Node3D):
			count += 1
	return count


func pending_graves() -> int:
	var count := 0
	for record: Caster in _casters.values():
		count += record.graves.size()
	return count


func free_ordinary_slots() -> int:
	if director == null:
		return 0
	return director.get_ordinary_cap() - director.live_enemy_count() - director.reserved_slot_total()


func tracked_minions() -> int:
	return _minions.size()


func _prune() -> void:
	# Defensive: anything already gone is forgotten (signals normally did it).
	for id: int in _casters.keys():
		var record: Caster = _casters[id]
		if not _alive(record.node):
			drop_caster(id)
	for id: int in _minions.keys():
		if not is_instance_valid(instance_from_id(id)):
			_minions.erase(id)


static func _alive(node: Node3D) -> bool:
	return is_instance_valid(node) and node.is_inside_tree() and not node.is_queued_for_deletion() \
		and not bool(node.get(&"is_dead"))


static func _flat(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()


# ---------------------------------------------------------------- graves --

func _acquire_view() -> MeshInstance3D:
	for view in _views:
		if not view.visible and not _cues.has(view):
			return view
	var view := MeshInstance3D.new()
	view.name = "Grave%d" % _views.size()
	view.mesh = Art.ground_plane()
	view.material_override = Art.new_ground_material(Art.STYLE_GRAVE_CIRCLE)
	view.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	view.top_level = true
	view.visible = false
	add_child(view)
	_views.append(view)
	views_created += 1
	return view


func _show_view(point: Vector3) -> MeshInstance3D:
	var view := _acquire_view()
	var radius := float(plan.get(&"grave_radius"))
	var half := Art.circle_half_extent(radius)
	view.global_transform = Transform3D(Basis.from_scale(Vector3(half * 2.0, 1.0, half * 2.0)),
		Vector3(point.x, point.y + GRAVE_LIFT, point.z))
	var material := view.material_override as ShaderMaterial
	material.set_shader_parameter(&"half_size", Vector2(half, half))
	material.set_shader_parameter(&"radius", radius)
	material.set_shader_parameter(&"phase", Art.PHASE_WARNING)
	material.set_shader_parameter(&"frame", 0)
	material.set_shader_parameter(&"progress", 0.0)
	view.visible = true
	return view


func _set_progress(view: MeshInstance3D, progress: float) -> void:
	if view != null:
		(view.material_override as ShaderMaterial).set_shader_parameter(&"progress", progress)


func _play_cue(view: MeshInstance3D) -> void:
	# The Walker rose: the grave cracks open (ACTIVE) and settles as soil.
	if view == null:
		return
	var material := view.material_override as ShaderMaterial
	material.set_shader_parameter(&"phase", Art.PHASE_ACTIVE)
	material.set_shader_parameter(&"frame", 0)
	_cues[view] = 0.0


func _advance_cues(delta: float) -> void:
	for view: MeshInstance3D in _cues.keys():
		var age := float(_cues[view]) + delta
		var index := Art.ground_frame(age, CUE_FRAMES)
		if index < 0:
			_hide_view(view)
			continue
		_cues[view] = age
		var material := view.material_override as ShaderMaterial
		if index < Art.ACTIVE_FRAMES:
			material.set_shader_parameter(&"phase", Art.PHASE_ACTIVE)
			material.set_shader_parameter(&"frame", index)
		else:
			material.set_shader_parameter(&"phase", Art.PHASE_REMNANT)
			material.set_shader_parameter(&"frame", index - Art.ACTIVE_FRAMES)


func _hide_view(view: MeshInstance3D) -> void:
	if view == null:
		return
	_cues.erase(view)
	(view.material_override as ShaderMaterial).set_shader_parameter(&"phase", Art.PHASE_HIDDEN)
	view.visible = false


func visible_warnings() -> int:
	# Graves currently in their WARNING phase (release cues excluded).
	var count := 0
	for record: Caster in _casters.values():
		for grave in record.graves:
			if grave.view != null and grave.view.visible:
				count += 1
	return count


func grave_points() -> Array[Vector3]:
	var points: Array[Vector3] = []
	for record: Caster in _casters.values():
		for grave in record.graves:
			points.append(grave.point)
	return points


func snapshot() -> Dictionary:
	return {"enabled": enabled, "casters": living_casters(), "minions": living_minions(), "pending": pending_graves(),
		"spawned": casters_spawned, "raises": raises_started, "skipped": raises_skipped, "raised": minions_raised,
		"unsafe": graves_unsafe, "refused": graves_refused, "cancelled": graves_cancelled, "lost": casters_lost,
		"pauses": pressure_pauses, "views": views_created}
