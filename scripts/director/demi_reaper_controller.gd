extends Node

# ---------------------------------------------------------------------------
# DemiReaperController: the run-owned arrivals of the Demi-mutated Reaper in a
# world whose MapDefinition carries a DemiReaperPlan (today only the
# Necropolis; docs/ARCHITECTURE.md "Demi-mutated Reaper"). Composed by the
# Arena only for such a world, in every run mode; advanced once per PLAYING
# frame right before the SpawnDirector (after the Necromancers). Pause,
# modals, travel, SECURED and RESULT never advance it.
#
# ARRIVALS
# From plan.first_arrival_seconds of REAL active run time (the Arena clock,
# not the director's Timed pacing clock) it keeps up to plan.max_alive living
# Reapers, one arrival per plan.arrival_interval_seconds at most. Each one
# comes through SpawnDirector.spawn_definition (an off-screen, wall- and
# scenery-checked point, the hard cap and every slot reservation respected)
# with REGULAR provenance, the director's health curve and XP policy, so a
# genuine kill is an ordinary rewarded kill (XP shard, drops, Coins, medkits,
# progress facts, Ultimate charge) through the Arena's single kill pipeline.
# An arrival also needs a free slot under the director's ordinary cap (boss
# and Cistern pressure included). SpawnDirector.spawning_enabled = false (a
# clean test arena) stops arrivals as it stops the ordinary schedule. The
# Reaper is never listed in a spawn stage, so the seeded ordinary mix and its
# RNG draws are unchanged.
#
# PRESSURE WINDOWS: while the Arena's pause_reason answers non-empty (a boss
# event or live boss, a due Survival victory, a timeline or encounter arrival
# hold, another encounter's scripted activity) nothing arrives. Living
# Reapers keep fighting; boss pressure thins them like any ordinary enemy.
#
# LIFETIME: a Reaper is forgotten on `defeated` and on `tree_exiting` (death,
# distance cleanup, cap replacement, travel clear-up, secured retirement,
# teardown), so the cap always counts living bodies only. The controller owns
# no views, timers or reservations; it is freed with the Arena.
# ---------------------------------------------------------------------------

const PlanScript := preload("res://scripts/definitions/demi_reaper_plan.gd")
const DamageSource := preload("res://scripts/combat/damage_source.gd")

var plan: Resource = null
var source_plan: Resource = null
var director: SpawnDirector = null
var clock: Callable
var pause_reason: Callable
var bounds: Rect2 = Rect2()
var enabled := false

# Tracked Reapers by instance id (ids only: a freed body is never held in a
# typed variable; instance_from_id answers null for it).
var _reapers: Dictionary = {}
var _next_arrival: float = 0.0
var _paused := false

# Diagnostics (tests / inspector; gameplay never reads them).
var reapers_spawned: int = 0
var arrivals_refused: int = 0
var reapers_lost: int = 0
var pressure_pauses: int = 0


func setup(spawn_director: SpawnDirector, world: MapDefinition, run_clock: Callable, pause_query: Callable) -> void:
	director = spawn_director
	clock = run_clock
	pause_reason = pause_query
	source_plan = world.demi_reaper_plan if world != null else null
	if source_plan != null and source_plan.get_script() == PlanScript and bool(source_plan.call(&"is_usable")):
		plan = source_plan.call(&"sanitized")


func is_configured() -> bool:
	return plan != null and director != null


func set_area_context(area_bounds: Rect2, area_map: MapDefinition) -> void:
	# Arena._apply_area_context: only an area of the plan's own world hosts it.
	bounds = area_bounds
	enabled = is_configured() and area_map != null and area_map.demi_reaper_plan == source_plan
	for id: int in _reapers.keys():
		var reaper: Object = instance_from_id(id)
		if _alive(reaper):
			_prepare_reaper(reaper as Node3D)


# ------------------------------------------------------------------ frame --

func advance(delta: float) -> void:
	# One PLAYING frame (Arena.advance_frame, before the SpawnDirector). The
	# schedule reads the run clock; delta only validates the frame.
	if not enabled or not is_finite(delta) or delta < 0.0:
		return
	_prune()
	var reason: Variant = pause_reason.call() if pause_reason.is_valid() else &""
	if String(reason) != "":
		if not _paused:
			pressure_pauses += 1
		_paused = true
		return
	_paused = false
	_advance_arrivals(float(clock.call()) if clock.is_valid() else 0.0)


func _advance_arrivals(now: float) -> void:
	if not director.spawning_enabled:
		return
	if now < float(plan.get(&"first_arrival_seconds")) or now < _next_arrival:
		return
	if living_reapers() >= int(plan.get(&"max_alive")):
		return
	if spawn_reaper(now) == null:
		arrivals_refused += 1
		_next_arrival = now + float(plan.get(&"arrival_retry_seconds"))
	else:
		_next_arrival = now + float(plan.get(&"arrival_interval_seconds"))


# --------------------------------------------------------------- arrivals --

func spawn_reaper(now: float, at_position: Variant = null) -> Node3D:
	# The one Reaper path (the schedule above; tests may pass a point). The
	# cap, the ordinary capacity and the hard cap are always respected; null =
	# refused.
	if not is_configured() or living_reapers() >= int(plan.get(&"max_alive")) or free_ordinary_slots() < 1:
		return null
	var definition: EnemyDefinition = plan.get(&"reaper")
	var modifiers := {"provenance": DamageSource.PROVENANCE_REGULAR, "setup": _prepare_reaper}
	if director.model != null:
		modifiers["health_multiplier"] = director.model.health_multiplier(now)
		modifiers["xp_reward"] = director.model.xp_for(definition.xp_reward, now, false)
	var enemy := director.spawn_definition(definition, modifiers, at_position)
	if enemy == null:
		return null
	var id := enemy.get_instance_id()
	_reapers[id] = true
	enemy.defeated.connect(_on_reaper_defeated.bind(id))
	enemy.tree_exiting.connect(forget_reaper.bind(id), CONNECT_ONE_SHOT)
	reapers_spawned += 1
	return enemy


func _prepare_reaper(enemy: Node3D) -> void:
	# Runs inside spawn_definition BEFORE the body enters the tree, and again
	# for every living Reaper on an area change.
	if is_instance_valid(enemy) and enemy.has_method(&"bind_room"):
		enemy.call(&"bind_room", bounds, float(plan.get(&"wall_margin")))


func _on_reaper_defeated(_enemy: Node3D, reaper_id: int) -> void:
	forget_reaper(reaper_id)


func forget_reaper(reaper_id: int) -> void:
	# Death or removal of a Reaper (idempotent).
	if _reapers.erase(reaper_id):
		reapers_lost += 1


# ------------------------------------------------------------------ counts --

func living_reapers() -> int:
	var count := 0
	for id: int in _reapers:
		if _alive(instance_from_id(id)):
			count += 1
	return count


func tracked_reapers() -> int:
	return _reapers.size()


func free_ordinary_slots() -> int:
	if director == null:
		return 0
	return director.get_ordinary_cap() - director.live_enemy_count() - director.reserved_slot_total()


func _prune() -> void:
	# Defensive: anything already gone is forgotten (signals normally did it).
	for id: int in _reapers.keys():
		if not _alive(instance_from_id(id)):
			forget_reaper(id)


static func _alive(node: Object) -> bool:
	return is_instance_valid(node) and node is Node3D and (node as Node3D).is_inside_tree() \
		and not (node as Node3D).is_queued_for_deletion() and not bool(node.get(&"is_dead"))


func snapshot() -> Dictionary:
	return {"enabled": enabled, "reapers": living_reapers(), "spawned": reapers_spawned, "refused": arrivals_refused,
		"lost": reapers_lost, "pauses": pressure_pauses, "next_arrival": _next_arrival}
