extends Node

# ---------------------------------------------------------------------------
# NecropolisHordeController: the Endless procession horde of a world whose
# MapDefinition carries a NecropolisHordePlan (today only the Necropolis;
# docs/ARCHITECTURE.md "Procession horde"). Composed by the Arena only for
# such a world AND only in Endless; advanced once per PLAYING frame BEFORE
# the Necromancers, the Demi-mutated Reapers and the SpawnDirector, so this
# frame's hold and reservation already count for all of them. Pause, modals,
# travel and RESULT never advance it (everything simply freezes).
#
# WHEN
# One EncounterTimer (the plan's ODDS policy on the CALLER clock, i.e. the
# Arena's active seconds; its own seeded stream) rolls from 600 s on, once per
# 30 eligible seconds, 10 % + 5 points per miss, at most 40 %. Eligible means
# the director's schedule runs (spawning_enabled; a clean test arena never
# gets a horde). Blocked (no roll, no credited time) while:
#   - the Arena reports a window (block_reason: a boss event or live boss, a
#     due victory, a timeline hold, ANOTHER owner's arrival hold, an
#     encounter's scripted activity)
#   - a boss event may begin within boss_lookahead_seconds (next_boss), so the
#     horde never stacks with the regular boss at 600 s or any later slot
#   - boss_relief_seconds have not passed since the last boss window
# After a horde that brought Walkers the timer stays CONSUMED for
# cooldown_seconds (>= 120 s) and is then re-armed (chance back to 10 %).
#
# PLACEMENT (an accepted chance stays PENDING until it is placed)
#   formation  ONE side per event, ABOVE (-Z, top of the screen) or BELOW
#              (+Z): `rows` arcs of arc_degrees around the player from
#              inner_radius outwards (off-screen), points spacing apart. A
#              point must lie inside the walls (wall_margin) and off solid
#              scenery (obstacle_margin). A side is viable with at least
#              min_walkers points AND escape room: escape_depth metres of
#              floor to the opposite wall plus one open probe 5 m away.
#              Near an edge only the open side remains; with both open, a
#              side that fits the whole wave wins, ties by the own stream.
#   capacity   size = min(max_walkers, free ordinary slots, points). Nothing
#              is ever evicted. When the cap is short (late runs saturate it)
#              ordinary arrivals are held for at most muster_seconds while
#              kills and distance cleanup free slots; then the wave starts
#              with at least min_walkers or is DEFERRED (retry_seconds; after
#              max_attempts the chance is declined and rolling resumes one
#              roll interval later).
#   reserve    SpawnDirector.reserve_slots (all or nothing) only when the
#              warning starts, i.e. warning_seconds ahead of the arrival,
#              never longer. At the rush it may grow (never shrink) with
#              capacity freed meanwhile.
#
# WARNING -> RUSH (the bounded pressure window, muster + warning + rush hold)
#   The director's arrival hold (owner OWNER) pauses ordinary arrivals; the
#   Necromancers and the Demi-mutated Reapers see it as their existing
#   "arrival_hold" pressure window (no caster or Reaper arrives, pending
#   graves are cancelled). Warning: the authored procession standards
#   (plan.standard) are planted in three pixel steps on the arrival side of
#   the player, always inside the camera view, and march with a stepped hop
#   in the last second; the localized HUD banner names the side and counts
#   whole seconds over a 6-step bar; plan.warning_sound tolls once through
#   GameAudio. Rush: spawns_per_frame ordinary Walkers per frame through
#   spawn_definition with the reservation (REGULAR provenance, the director's
#   health and XP curve: ordinary rewarded kills). Every point is re-checked
#   on arrival (walls, scenery, spawn_clearance from the player NOW); an
#   unsafe or refused point is skipped and the unused remainder released.
#   The hold ends rush_hold_seconds after the warning; the director discards
#   its bank on release, so nothing bursts afterwards.
#
# INTERRUPTIONS: any block during the muster ends it (the accepted chance
# waits); during the warning or rush the hold AND the reservation are
# released at once, standards and HUD hidden. A warning that ended before any
# Walker arrived waits cancel_cooldown_seconds; a rush that delivered Walkers
# counts as a horde (full cooldown). A foreign area, the Arena leaving the
# tree (Restart, Title, reset) and the run result end it the same way; at
# most one horde exists (one owner key, one state machine).
#
# PER FRAME: idle frames make one block query and one timer tick; formation
# scans run once per placement attempt, never per frame.
# ---------------------------------------------------------------------------

const PlanScript := preload("res://scripts/definitions/necropolis_horde_plan.gd")
const DamageSource := preload("res://scripts/combat/damage_source.gd")

enum State { IDLE, MUSTER, WARNING, RUSH }

# Owner key of the director hold and reservation (one horde at a time).
const OWNER := &"necropolis_horde"
# Stamp on every horde Walker (the wave number); nothing gameplay reads it.
const WAVE_META := &"procession_wave"
# The arrival side as the sign of the world Z direction.
const SIDE_NONE := 0
const SIDE_ABOVE := -1
const SIDE_BELOW := 1
const STANDARD_COUNT := 3
# The standards plant in PLANT_STEPS stepped heights, one per PLANT_STEP_SECONDS.
const PLANT_STEPS := 3
const PLANT_STEP_SECONDS := 0.1
# Last-second march: a hop of HOP_HEIGHT toggled every MARCH_STEP_SECONDS.
const MARCH_SECONDS := 1.0
const MARCH_STEP_SECONDS := 1.0 / 6.0
const HOP_HEIGHT := 0.12
# Flank standards stand this far behind the centre one (a chevron).
const FLANK_SETBACK := 0.8
const STANDARD_WALL_MARGIN := 1.0
const BAR_STEPS := 6
const ESCAPE_PROBE_DISTANCE := 5.0
const ESCAPE_PROBE_MARGIN := 0.6
const ESCAPE_PROBE_ANGLE := 0.7

var plan: Resource = null
var source_plan: Resource = null
var director: SpawnDirector = null
var player: Node3D = null
var hud: Node = null
var clock: Callable
var block_reason: Callable
var next_boss: Callable
var bounds: Rect2 = Rect2()
var blocked: Array[Rect2] = []
var enabled := false
# Set only by an authorized debug fixture's DebugHooks (see debug_summon).
var debug_enabled := false
var _debug_side: int = SIDE_NONE
var timer: EncounterTimer = null
var rng := RandomNumberGenerator.new()

var state: int = State.IDLE
var side: int = SIDE_NONE
var anchor := Vector3.ZERO
var points: Array[Vector3] = []
var wave_id: int = 0
var _candidates: Array[Vector3] = []
var _spawn_index: int = 0
var _wave_spawned: int = 0
var _target: int = 0
var _muster_left: float = 0.0
var _warning_left: float = 0.0
var _warning_age: float = 0.0
var _rush_left: float = 0.0
var _retry_at: float = 0.0
var _cooldown_until: float = 0.0
var _tick_resume_at: float = 0.0
var _relief_until: float = -INF
var _attempts: int = 0
var _hold_since: float = -1.0
var _hud_shown := false
var _standards: Array[Node3D] = []

# Diagnostics (tests / inspector; gameplay never reads them).
var hordes_started: int = 0
var hordes_completed: int = 0
var walkers_spawned: int = 0
var spawns_skipped: int = 0
var spawns_refused: int = 0
var musters: int = 0
var deferrals: int = 0
var deferred_capacity: int = 0
var deferred_formation: int = 0
var declines: int = 0
var cancellations: int = 0
var last_wave_size: int = 0
var last_side: int = SIDE_NONE
var last_block := &""
var longest_hold: float = 0.0
var reservation_peak: int = 0


func setup(spawn_director: SpawnDirector, player_node: Node3D, hud_node: Node, world: MapDefinition,
		run_clock: Callable, block_query: Callable, boss_query: Callable, seed_value: int = 0) -> void:
	director = spawn_director
	player = player_node
	hud = hud_node
	clock = run_clock
	block_reason = block_query
	next_boss = boss_query
	source_plan = world.horde_plan if world != null else null
	if source_plan != null and source_plan.get_script() == PlanScript and bool(source_plan.call(&"is_usable")):
		plan = source_plan.call(&"sanitized")
	var timer_seed := seed_value * 6271 + 43 if seed_value != 0 else randi()
	timer = EncounterTimer.new(plan.get(&"timing") if plan != null else null, timer_seed)
	if seed_value != 0:
		rng.seed = seed_value * 3557 + 61
	else:
		rng.randomize()


func is_configured() -> bool:
	return plan != null and director != null and timer != null


func set_area_context(area_bounds: Rect2, area_blocked: Array, area_map: MapDefinition) -> void:
	# Arena._apply_area_context: only an area of the plan's own world hosts it.
	bounds = area_bounds
	blocked.clear()
	for item: Variant in area_blocked:
		if item is Rect2:
			blocked.append(item)
	enabled = is_configured() and area_map != null and area_map.horde_plan == source_plan
	if not enabled and state != State.IDLE:
		_interrupt(_now(), &"area")


func is_active() -> bool:
	# A muster, warning or rush is running (the Arena's encounter exclusion).
	return state != State.IDLE


func is_pressure_active() -> bool:
	return director != null and director.is_arrival_held(OWNER)


func _exit_tree() -> void:
	# Restart, Title or reset: never leave a hold or reservation behind.
	if director != null and is_instance_valid(director):
		director.release_owner(OWNER)


# ------------------------------------------------------------------ frame --

func advance(delta: float) -> void:
	# One PLAYING frame (Arena.advance_frame, before the Necromancers).
	if not enabled or not is_finite(delta) or delta < 0.0:
		return
	var now := _now()
	var reason := _block(now)
	match state:
		State.IDLE:
			_advance_idle(delta, now, reason)
		State.MUSTER:
			_advance_muster(delta, now, reason)
		State.WARNING:
			_advance_warning(delta, now, reason)
		State.RUSH:
			_advance_rush(delta, now, reason)


func _block(now: float) -> StringName:
	# The run's windows (Arena), then the boss relief and look-ahead.
	var reason: StringName = StringName(block_reason.call()) if block_reason.is_valid() else &""
	if reason == &"boss":
		_relief_until = now + float(plan.get(&"boss_relief_seconds"))
	elif reason == &"" and now < _relief_until:
		reason = &"boss_relief"
	elif reason == &"" and next_boss.is_valid():
		var next_at := float(next_boss.call(now))
		if is_finite(next_at) and next_at - now < float(plan.get(&"boss_lookahead_seconds")):
			reason = &"boss_due"
	last_block = reason
	return reason


func _advance_idle(delta: float, now: float, reason: StringName) -> void:
	if timer.is_consumed():
		# The cooldown is the owner's: the timer simply does not tick meanwhile.
		if now < _cooldown_until:
			return
		timer.rearm()
	if now < _cooldown_until or now < _tick_resume_at:
		return
	if timer.is_waiting():
		if not timer.tick_clock(now, delta, director.spawning_enabled, reason != &""):
			return
		_attempts = 0
		_retry_at = now
	if not timer.is_pending() or reason != &"" or not director.spawning_enabled or now < _retry_at:
		return
	_try_begin(now)


func _try_begin(now: float) -> void:
	# A placement attempt for the accepted chance (once, not per frame).
	var choice := choose_formation(_feet(), int(plan.get(&"max_walkers")))
	if choice.is_empty():
		_defer(now, &"formation")
		return
	_target = mini(int(plan.get(&"max_walkers")), (choice.points as Array).size())
	if free_ordinary_slots() >= _target:
		_begin_warning(now)
		return
	if float(plan.get(&"muster_seconds")) <= 0.0:
		_begin_warning(now)
		return
	# MUSTER: hold ordinary arrivals so attrition frees room; nothing evicted.
	state = State.MUSTER
	_muster_left = float(plan.get(&"muster_seconds"))
	_hold(now)
	musters += 1


func _advance_muster(delta: float, now: float, reason: StringName) -> void:
	if reason != &"" or not director.spawning_enabled:
		_interrupt(now, reason)
		return
	_muster_left -= delta
	var free := free_ordinary_slots()
	if free >= _target or (_muster_left <= 0.0 and free >= int(plan.get(&"min_walkers"))):
		_begin_warning(now)
	elif _muster_left <= 0.0:
		_defer(now, &"capacity")


func _begin_warning(now: float) -> void:
	# The genuine start: formation from the player's position NOW, the
	# all-or-nothing reservation, the hold, then the visible warning.
	var free := free_ordinary_slots()
	var wanted := mini(int(plan.get(&"max_walkers")), free)
	var choice := choose_formation(_feet(), wanted)
	if choice.is_empty():
		_defer(now, &"formation")
		return
	var found: Array[Vector3] = choice.points
	var count := mini(wanted, found.size())
	if count < int(plan.get(&"min_walkers")):
		_defer(now, &"capacity")
		return
	if not director.reserve_slots(OWNER, count):
		_defer(now, &"capacity")
		return
	_hold(now)
	timer.consume()
	side = int(choice.side)
	anchor = _feet()
	_candidates = found
	points = pick_spread(found, count)
	reservation_peak = maxi(reservation_peak, count)
	wave_id += 1
	_wave_spawned = 0
	_spawn_index = 0
	_attempts = 0
	hordes_started += 1
	last_side = side
	state = State.WARNING
	_warning_left = float(plan.get(&"warning_seconds"))
	_warning_age = 0.0
	_ensure_standards()
	_update_standards()
	GameAudio.play_sfx(StringName(plan.get(&"warning_sound")))
	_update_hud()


func _advance_warning(delta: float, now: float, reason: StringName) -> void:
	if reason != &"":
		_interrupt(now, reason)
		return
	_warning_left -= delta
	_warning_age += delta
	if _warning_left <= 0.0:
		_begin_rush(now)
		return
	_update_standards()
	_update_hud()


func _begin_rush(now: float) -> void:
	# Capacity freed during the warning may complete the wave (grow only; a
	# refused request keeps the current reservation).
	var want := mini(int(plan.get(&"max_walkers")), _candidates.size())
	var extra := free_ordinary_slots()
	if want > points.size() and extra > 0:
		var grown := mini(want, points.size() + extra)
		if director.reserve_slots(OWNER, grown):
			points = pick_spread(_candidates, grown)
			reservation_peak = maxi(reservation_peak, grown)
	state = State.RUSH
	_rush_left = float(plan.get(&"rush_hold_seconds"))
	_hide_standards()
	_spawn_batch(now)
	_update_hud()


func _advance_rush(delta: float, now: float, reason: StringName) -> void:
	if reason != &"":
		_interrupt(now, reason)
		return
	_spawn_batch(now)
	_rush_left -= delta
	if _spawn_index >= points.size() and _rush_left <= 0.0:
		_finish(now)
		return
	_update_hud()


func _spawn_batch(now: float) -> void:
	var budget := int(plan.get(&"spawns_per_frame"))
	var definition: EnemyDefinition = plan.get(&"walker")
	while budget > 0 and _spawn_index < points.size():
		var point := points[_spawn_index]
		_spawn_index += 1
		budget -= 1
		if not is_safe_spawn(point):
			spawns_skipped += 1
			continue
		var modifiers := {"reservation": OWNER, "provenance": DamageSource.PROVENANCE_REGULAR,
			"setup": _mark_walker}
		if director.model != null:
			modifiers["health_multiplier"] = director.model.health_multiplier(now)
			modifiers["xp_reward"] = director.model.xp_for(definition.xp_reward, now, false)
		if director.reserved_slots(OWNER) <= 0 or director.spawn_definition(definition, modifiers, point) == null:
			spawns_refused += 1
			continue
		_wave_spawned += 1
		walkers_spawned += 1
	if _spawn_index >= points.size():
		# Whatever was not consumed goes back at once (the hold stays).
		director.release_slots(OWNER)


func _mark_walker(enemy: Node3D) -> void:
	# Runs inside spawn_definition BEFORE the Walker is announced or added.
	enemy.set_meta(WAVE_META, wave_id)


# ------------------------------------------------------------ transitions --

func _hold(now: float) -> void:
	if not director.is_arrival_held(OWNER):
		_hold_since = now
	director.set_arrival_hold(OWNER, true)


func _release(now: float) -> void:
	if _hold_since >= 0.0:
		longest_hold = maxf(longest_hold, now - _hold_since)
	_hold_since = -1.0
	director.release_owner(OWNER)
	_hide_standards()
	_hide_hud()


func _finish(now: float) -> void:
	# A rush that ran its course: a horde (full cooldown).
	_release(now)
	hordes_completed += 1
	last_wave_size = _wave_spawned
	_cooldown_until = now + float(plan.get(&"cooldown_seconds"))
	_reset_wave()


func _interrupt(now: float, reason: StringName) -> void:
	# Any block, a foreign area or a disabled schedule ends the running phase.
	var was := state
	_release(now)
	cancellations += 1
	last_block = reason
	if was == State.MUSTER:
		# Nothing was announced: the accepted chance waits for the next try.
		_retry_at = now
	elif _wave_spawned > 0:
		last_wave_size = _wave_spawned
		_cooldown_until = now + float(plan.get(&"cooldown_seconds"))
	else:
		_cooldown_until = now + float(plan.get(&"cancel_cooldown_seconds"))
	_reset_wave()


func _defer(now: float, kind: StringName) -> void:
	_release(now)
	deferrals += 1
	if kind == &"formation":
		deferred_formation += 1
	else:
		deferred_capacity += 1
	_attempts += 1
	if _attempts >= int(plan.get(&"max_attempts")):
		# Drop the accepted chance; rolling resumes one roll interval later.
		timer.decline()
		declines += 1
		_attempts = 0
		_tick_resume_at = now + float((plan.get(&"timing") as EncounterTimingPolicy).roll_interval_seconds)
	else:
		_retry_at = now + float(plan.get(&"retry_seconds"))
	_reset_wave()


func _reset_wave() -> void:
	state = State.IDLE
	side = SIDE_NONE
	points.clear()
	_candidates.clear()
	_spawn_index = 0
	_wave_spawned = 0


func debug_force_ready() -> bool:
	# Test / fixture hook: accept the chance without a roll (an authorized
	# preview). Placement, capacity, blockers and cooldowns still apply.
	return timer != null and timer.force_accept()


func debug_summon(wanted_side: int) -> String:
	# ISOLATED DEBUG FIXTURE ONLY (debug_enabled is set by the fixture's
	# DebugHooks; ordinary runs refuse). Starts the real warning NOW from the
	# chosen side (SIDE_ABOVE / SIDE_BELOW). Skips only time gates: the roll,
	# the cooldown, the boss relief and the director's spawning switch. A boss
	# event, other activity, a boss due within the look-ahead (it would cancel
	# the march), the escape rule, placement and capacity still refuse.
	if not debug_enabled or not enabled or timer == null or plan == null:
		return "the procession horde exists only in Necropolis Endless runs"
	if state != State.IDLE:
		return "a horde is already %s" % String(State.keys()[state]).to_lower()
	if wanted_side != SIDE_ABOVE and wanted_side != SIDE_BELOW:
		return "choose the side above or below the player"
	var now := _now()
	_relief_until = -INF
	var reason := _block(now)
	if reason != &"":
		return "blocked (%s): finish the boss or the running activity first" % reason
	if not has_escape(_feet(), wanted_side):
		return "no escape room opposite that side here; walk toward the centre"
	if formation_points(_feet(), wanted_side).size() < int(plan.get(&"min_walkers")):
		return "not enough open floor on that side here"
	if free_ordinary_slots() < int(plan.get(&"min_walkers")):
		return "the live cap is full; clear enemies or raise the limit"
	_cooldown_until = -INF
	_tick_resume_at = -INF
	if timer.is_consumed():
		timer.rearm()
	if timer.is_waiting():
		timer.force_accept()
	_debug_side = wanted_side
	_begin_warning(now)
	_debug_side = SIDE_NONE
	return "" if state == State.WARNING else "the horde was deferred (capacity or formation)"


# -------------------------------------------------------------- formation --

func choose_formation(center: Vector3, wanted: int) -> Dictionary:
	# {"side", "points"} of a viable side, or {} (see PLACEMENT).
	var options: Array[Dictionary] = []
	for candidate_side: int in [SIDE_ABOVE, SIDE_BELOW]:
		if _debug_side != SIDE_NONE and candidate_side != _debug_side:
			continue
		if not has_escape(center, candidate_side):
			continue
		var found := formation_points(center, candidate_side)
		if found.size() >= int(plan.get(&"min_walkers")):
			options.append({"side": candidate_side, "points": found})
	if options.is_empty():
		return {}
	var full: Array[Dictionary] = []
	for option in options:
		if (option.points as Array).size() >= wanted:
			full.append(option)
	if full.size() > 1:
		return full[rng.randi_range(0, full.size() - 1)]
	if full.size() == 1:
		return full[0]
	var best := options[0]
	for option in options:
		if (option.points as Array).size() > (best.points as Array).size():
			best = option
	return best


func formation_points(center: Vector3, toward: int) -> Array[Vector3]:
	# Every safe point of the semicircle on one side, inner row first.
	var result: Array[Vector3] = []
	var arc := deg_to_rad(float(plan.get(&"arc_degrees")))
	var spacing := float(plan.get(&"spacing"))
	for row in range(int(plan.get(&"rows"))):
		var radius := float(plan.get(&"inner_radius")) + float(row) * float(plan.get(&"row_gap"))
		var count := maxi(2, floori(arc * radius / spacing) + 1)
		for index in range(count):
			var angle := -arc * 0.5 + arc * float(index) / float(count - 1)
			var point := Vector3(center.x + sin(angle) * radius, center.y,
				center.z + float(toward) * cos(angle) * radius)
			if is_safe_spawn(point, center):
				result.append(point)
	return result


func has_escape(center: Vector3, toward: int) -> bool:
	# The opposite side keeps escape_depth of floor and one open probe.
	if not AreaBounds.is_bounded(bounds):
		return true
	var away := float(-toward)
	var room := (bounds.end.y - center.z) if away > 0.0 else (center.z - bounds.position.y)
	if room < float(plan.get(&"escape_depth")):
		return false
	for turn: float in [0.0, -ESCAPE_PROBE_ANGLE, ESCAPE_PROBE_ANGLE]:
		var probe := Vector3(center.x + sin(turn) * ESCAPE_PROBE_DISTANCE, center.y,
			center.z + away * cos(turn) * ESCAPE_PROBE_DISTANCE)
		if AreaBounds.is_placeable(bounds, blocked, probe, ESCAPE_PROBE_MARGIN):
			return true
	return false


func is_safe_spawn(point: Vector3, from: Variant = null) -> bool:
	# Placement AND arrival rule: inside the walls, off solid scenery and
	# spawn_clearance away from the player (from = a planning centre).
	if not point.is_finite():
		return false
	if AreaBounds.is_bounded(bounds) and not AreaBounds.contains(bounds, point, float(plan.get(&"wall_margin"))):
		return false
	if not AreaBounds.is_clear(blocked, point, float(plan.get(&"obstacle_margin"))):
		return false
	var feet: Vector3 = from if from is Vector3 else _feet()
	return Vector2(point.x - feet.x, point.z - feet.z).length() >= float(plan.get(&"spawn_clearance"))


static func pick_spread(source: Array[Vector3], count: int) -> Array[Vector3]:
	# `count` points spread evenly over the whole list (all rows and angles).
	var result: Array[Vector3] = []
	if count >= source.size():
		result.assign(source)
		return result
	for index in range(count):
		result.append(source[floori((float(index) + 0.5) * float(source.size()) / float(count))])
	return result


# ------------------------------------------------------------------ queries --

func free_ordinary_slots() -> int:
	if director == null:
		return 0
	return director.get_ordinary_cap() - director.live_enemy_count() - director.reserved_slot_total()


func wave_walkers() -> int:
	# Walkers that arrived in the running wave (0 between hordes).
	return _wave_spawned


func _now() -> float:
	return float(clock.call()) if clock.is_valid() else 0.0


func _feet() -> Vector3:
	return player.global_position if is_instance_valid(player) else Vector3.ZERO


func snapshot() -> Dictionary:
	return {"enabled": enabled, "state": state, "side": side, "anchor": anchor, "points": points.size(), "wave": wave_id,
		"started": hordes_started, "completed": hordes_completed, "spawned": walkers_spawned,
		"skipped": spawns_skipped, "refused": spawns_refused, "musters": musters, "deferrals": deferrals,
		"declines": declines, "cancellations": cancellations, "last_wave": last_wave_size,
		"reserved": director.reserved_slots(OWNER) if director != null else 0, "held": is_pressure_active(),
		"timer": timer.snapshot() if timer != null else {}}


# ------------------------------------------------------------ presentation --

func _ensure_standards() -> void:
	# Built once per controller from the authored banner scene, then reused.
	if not _standards.is_empty() or not (plan.get(&"standard") is PackedScene):
		return
	for index in range(STANDARD_COUNT):
		var node := (plan.get(&"standard") as PackedScene).instantiate() as Node3D
		if node == null:
			return
		node.name = "ProcessionStandard%d" % index
		node.top_level = true
		node.visible = false
		add_child(node)
		_standards.append(node)


func _update_standards() -> void:
	# A chevron of standards between the player and the arrival side, always
	# inside the camera view; heights and the march hop are stepped.
	var feet := _feet()
	var forward := Vector3(0.0, 0.0, float(side))
	var plant := mini(PLANT_STEPS, floori(_warning_age / PLANT_STEP_SECONDS) + 1)
	var height := float(plant) / float(PLANT_STEPS)
	var hop := 0.0
	if _warning_left <= MARCH_SECONDS and floori(_warning_age / MARCH_STEP_SECONDS) % 2 == 1:
		hop = HOP_HEIGHT
	for index in range(_standards.size()):
		var offset := float(index - 1)
		var at := feet + forward * (float(plan.get(&"standard_distance")) + FLANK_SETBACK * absf(offset)) \
			+ Vector3(offset * float(plan.get(&"standard_spread")), 0.0, 0.0)
		if AreaBounds.is_bounded(bounds):
			at = AreaBounds.clamp_point(bounds, at, STANDARD_WALL_MARGIN)
		at.y = feet.y + hop
		_standards[index].global_transform = Transform3D(Basis.from_scale(Vector3(1.0, height, 1.0)), at)
		_standards[index].visible = true


func _hide_standards() -> void:
	for standard in _standards:
		standard.visible = false


func visible_standards() -> int:
	var count := 0
	for standard in _standards:
		if standard.visible:
			count += 1
	return count


func standard_positions() -> Array[Vector3]:
	var result: Array[Vector3] = []
	for standard in _standards:
		if standard.visible:
			result.append(standard.global_position)
	return result


func _update_hud() -> void:
	# The shared Endless objective region (RunHUD.update_timed_event): the
	# banner names the side and counts whole seconds over a stepped bar.
	if hud == null or not is_instance_valid(hud) or not hud.has_method(&"update_timed_event"):
		return
	if state == State.WARNING:
		var seconds := maxi(1, ceili(_warning_left - 0.0001))
		var progress := clampf(1.0 - _warning_left / float(plan.get(&"warning_seconds")), 0.0, 1.0)
		var stepped := floorf(progress * float(BAR_STEPS)) / float(BAR_STEPS)
		var banner: Dictionary
		if side == SIDE_ABOVE:
			banner = LocText.msg("PROCESSION FROM ABOVE  {seconds}s\nBreak away downward!", {"seconds": seconds})
		else:
			banner = LocText.msg("PROCESSION FROM BELOW  {seconds}s\nBreak away upward!", {"seconds": seconds})
		hud.update_timed_event(banner, [], stepped)
		_hud_shown = true
	elif state == State.RUSH:
		hud.update_timed_event(null, [LocText.msg("The procession marches: keep moving!")], -1.0)
		_hud_shown = true


func _hide_hud() -> void:
	if _hud_shown and hud != null and is_instance_valid(hud) and hud.has_method(&"update_timed_event"):
		hud.update_timed_event(null, [], -1.0)
	_hud_shown = false
