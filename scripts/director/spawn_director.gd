class_name SpawnDirector
extends Node

# ---------------------------------------------------------------------------
# SpawnDirector: the ONE owner of enemy arrivals.
#
# WHAT MOVED HERE FROM arena.gd
# Originally the arena ran a one-shot SpawnTimer whose interval shrank
# every 30 s down to a floor, picked a marker, chose a variant and also
# spawned, replaced and released the rescue carrier. All of that now lives
# here, and the SpawnTimer node is gone (there is no second spawn system):
#   - the normal spawn schedule: SpawnBudget (scripts/director/
#     spawn_budget.gd), a points budget that is advanced by THIS node;
#   - the random spawn-marker choice (twelve viewport-relative markers under
#     SpawnPoints, jittered along their edge, never the same marker twice in
#     a row) and the instancing of the right enemy scene;
#   - per-instance difficulty modifiers (health multiplier, elite flag, XP)
#     handed to Enemy.configure_spawn() BEFORE add_child(); the shared
#     EnemyDefinition resources are never modified;
#   - the rescue carrier: spawning it (one per infection episode, decided by
#     RunState), making room at the live cap by replacing the farthest
#     ordinary enemy, reusing a rescue cure that is still on the ground, and
#     releasing the marker when the player is cured another way.
#
# WHAT STAYS IN THE ARENA
# Run flow, kills/XP, cure pickups and drops, contact hits, hazards and the
# result screen. The arena calls this node at well-defined points:
#   _ready()                    configure(...)
#   _process() while PLAYING    provide_rescue(...) then advance(delta, time)
#   enemy killed                forget_carrier(enemy) for the marked carrier
#   infection cleared           release_rescue_carrier()
# and listens to enemy_spawned(enemy) to connect the enemy's signals
# (player_touched, defeated, hazard_requested). Because advance() is only
# called while PLAYING, pause/upgrade/result screens freeze the director
# completely: no income, no ticks, no arrivals.
#
# HARD CAPS
# max_enemies (default from DirectorRules.max_live_enemies, 240) is never
# exceeded, not even by the rescue carrier: at the cap the farthest ordinary
# enemy is removed with remove_child() + queue_free() and emits NOTHING (no
# kill, no XP, no cure drop, no death puddle), exactly like distance cleanup.
# A cap of 1 works: the carrier replaces the single ordinary enemy.
#
# TEST AND FUTURE-EVENT HOOKS
#   spawning_enabled   false stops the NORMAL schedule only (rescue still
#                      works); tests use it for a clean arena.
#   spawn_definition() the same instancing path for scripted spawns (the
#                      boss too); modifiers may carry a "setup" Callable that
#                      runs on the new instance BEFORE it enters the tree.
#   model / to_snapshot()  the seedable SpawnBudget behind the schedule.
#
# BOSS EVENTS
# The BossDirector does not stop this schedule. While an event is active it
# calls set_event_pressure(true, income_scale, live_cap, rescue_slots):
# ordinary income is scaled down and ordinary arrivals stop at
# min(max_enemies - rescue_slots, live_cap) live enemies (the boss counts as one), which
# keeps one slot free for the rescue carrier. A crowd that was already
# larger than that is thinned gradually (thin_crowd: farthest off-screen
# ordinary enemies dissolve, no rewards). Each ON/OFF transition discards
# the banked points, the tick phase and the planned pick, so the end of a
# boss fight never releases a saved-up wave. The boss is spawned through
# spawn_definition() with explicit modifiers (never elite, never from a map
# stage) after make_room_for_special() made a slot if the arena was full.
# Neither the rescue nor the boss ever removes the boss or a marked carrier.
#
# TIMED TIMELINE PRESSURE (Timed Survival only; scripts/timed/)
# The TimedEventController calls set_timeline_pressure(hold, income_scale)
# every PLAYING frame (defaults mean "no event"):
#   hold          the normal schedule earns and spends NOTHING (the Runner
#                 ring briefly pauses ordinary arrivals); markers still follow
#                 the camera and the rescue path is untouched
#   income_scale  multiplies ordinary income (the Vulture wave REPLACES part
#                 of the ordinary arrivals instead of stacking on top)
# Like boss pressure, every change discards the bank, tick phase and planned
# pick, so releasing a hold can never spend a saved-up burst. Boss pressure
# and timeline pressure combine (the smaller income wins).
# The controller also sets ONE pursuit_field (set_pursuit_field) that this
# node binds to every new enemy (bind_pursuit_field), like the terrain budget.
# It never changes arrivals, weights, RNG draws or caps.
#
# ENCOUNTER ADMISSION (generic; any RunEncounter through EncounterContext)
# Two keyed, owner-scoped controls, independent of spawning_enabled and of
# the Timed timeline pressure (so neither can overwrite the other):
#   set_arrival_hold(owner, hold)  while ANY owner holds, the normal schedule
#                 earns and spends nothing (like a timeline hold). Every change
#                 of the combined state discards the bank, tick phase and
#                 planned pick, so a released hold never spends a burst. Meant
#                 for a short creation batch only; owners release it on every
#                 exit path (release_owner()).
#   reserve_slots(owner, count)    claims `count` of the hard live cap for a
#                 scripted batch that was announced in advance. Only succeeds
#                 when that many slots are free NOW (live + every reservation
#                 <= max_enemies); nothing is ever evicted for it. While held,
#                 ordinary arrivals and unreserved scripted spawns treat the
#                 reserved slots as occupied; spawn_definition() with the
#                 modifier {"reservation": owner} consumes one of the owner's
#                 slots (the hard cap max_enemies is still checked). Boss
#                 definitions and the rescue carrier keep their own cap paths
#                 (make_room_for_special / _make_room) and ignore reservations,
#                 so the boss and the rescue always win a contested slot; the
#                 owner then simply finds the hard cap full and waits.
#   limit_reservation(owner, n)    shrinks (never grows) an unconsumed
#                 reservation, e.g. after a planned slot was dropped.
#   release_owner(owner)           drops the owner's hold AND its unconsumed
#                 reservation (idempotent; teardown-safe).
#
# PROTECTED ACTORS
# An enemy with is_event_protected (a required Timed obelisk guardian) is
# treated like the marked rescue carrier and the boss: cap replacement
# (_make_room) and crowd thinning never remove it, and distance cleanup
# exempts it (Enemy._is_despawn_exempt).
#
# AREAS (area travel)
# The arena keeps THIS director (same SpawnBudget instance, RNG, points,
# tick phase and statistics) when the player travels. It only calls:
#   set_map(map)          retarget the stage table. Only the map-dependent,
#                         UNSPENT planned pick is discarded (it may name an
#                         enemy the new map does not use); points, tick phase,
#                         RNG state, live counts and history stay. Stages keep
#                         using the GLOBAL run time (a cistern visit at 4:10
#                         uses the cistern's 240 s stage at once).
#   set_area_bounds(rect, distance, blocked) empty rect = the endless desert
#                         (the original marker rule, unchanged draw for draw).
#                         A bounded room validates every candidate: inside
#                         the walls (with SPAWN_WALL_MARGIN), clear of the
#                         area's solid scenery footprints (`blocked`, with
#                         SPAWN_OBSTACLE_MARGIN), off-screen and at least
#                         min_player_distance (8 m) from the player. At most
#                         MAX_MARKER_TRIES marker draws, then MAX_INTERIOR_TRIES
#                         random points on a ring 8-24 m around the player
#                         (inside the room); if all fail the spawn is
#                         SKIPPED (the normal schedule refunds the pick, the
#                         rescue retries next frame). No unavoidable on-screen
#                         pop, no spawn behind a wall, and never an unbounded
#                         loop, whatever the viewport size.
#   relocate_carrier()    the marked rescue carrier (same node, health and
#                         marker) is moved to a valid spawn point of the new
#                         area instead of being freed or re-created.
# ---------------------------------------------------------------------------

signal enemy_spawned(enemy: Node3D)

# Shared default enemy scene. Variants with an EnemyDefinition.scene (Jackal,
# Bloated) use their own scene, whose script extends enemy.gd.
const ENEMY_SCENE := preload("res://scenes/enemies/enemy.tscn")
# The rescue carrier is an ordinary Tank (same data, same AI) marked by
# Enemy.configure_cure_carrier().
const RESCUE_CARRIER_DEFINITION := preload("res://data/enemies/tank.tres")
const TERRAIN_BUDGET := preload("res://scripts/enemies/terrain_steering_budget.gd")
# REWARD PROVENANCE (DamageSource): stamped on every enemy at spawn, before
# it enters the tree. spawn_definition() takes the owner's "provenance"
# modifier (default regular); the rescue carrier and ordinary arrivals are
# regular.
const DamageSource := preload("res://scripts/combat/damage_source.gd")
const MARKER_HISTORY_LIMIT := 64
# Bounded-area placement (see AREAS).
const MAX_MARKER_TRIES := 6
const MAX_INTERIOR_TRIES := 10
const SPAWN_WALL_MARGIN := 1.5
# Distance a bounded arrival keeps from a blocked scenery footprint (the
# largest ordinary body radius plus air).
const SPAWN_OBSTACLE_MARGIN := 1.2
const OFF_SCREEN_GROW_PIXELS := 40.0
const INTERIOR_RING_WIDTH := 16.0

# Tuning (read-only; SpawnBudget sanitizes a copy).
@export var rules: DirectorRules = preload("res://data/run/standard_director_rules.tres")

var model: SpawnBudget
# Live-enemy cap. Defaults to the SHIPPED cap and is set from the sanitized
# rules (<= DirectorRules.SHIPPED_MAX_LIVE_ENEMIES, 240) in configure(); the
# Cistern pressure lowers it to its tier and restores the shipped surface cap
# on leaving. The setter only enforces the TECHNICAL guard
# (DirectorRules.HARD_MAX_LIVE_ENEMIES, 500) so an isolated research harness
# may raise it explicitly (e.g. to the rejected 300 candidate); no gameplay
# path assigns more than the shipped cap (see DirectorRules LIVE CAPS).
var max_enemies: int = DirectorRules.SHIPPED_MAX_LIVE_ENEMIES:
	set(value):
		max_enemies = clampi(value, 1, DirectorRules.HARD_MAX_LIVE_ENEMIES)
var spawning_enabled := true
# Debug fixture only (set through its DebugHooks, clamped there to
# DEBUG_RATE_MIN..DEBUG_RATE_MAX): scales the step the budget earns and ticks
# on. 1.0 (every ordinary run) leaves the step unchanged; the budget's own
# max_frame_delta hitch guard still applies to the scaled step.
const DEBUG_RATE_MIN := 0.25
const DEBUG_RATE_MAX := 3.0
var debug_rate_scale: float = 1.0:
	set(value):
		debug_rate_scale = clampf(value, DEBUG_RATE_MIN, DEBUG_RATE_MAX) if is_finite(value) else 1.0

# Boss-event pressure (see BOSS EVENTS). Set every PLAYING frame
# by the BossDirector; the defaults mean "no event".
var event_pressure_active := false
var event_income_scale: float = 1.0
var event_live_cap: int = DirectorRules.SHIPPED_MAX_LIVE_ENEMIES
var event_reserved_slots: int = 0
# Ordinary arrivals while an event was active (diagnostics for validation).
var event_arrivals: int = 0
# Enemies removed to make room for a boss (no kill, no XP, no drop).
var enemies_replaced_for_boss: int = 0
# Off-screen ordinary enemies dissolved by thin_crowd() during an event.
var enemies_thinned: int = 0
# Pressure ON/OFF transitions (each one discarded the budget's bank).
var event_transitions: int = 0
# Timed timeline pressure (see TIMED TIMELINE PRESSURE).
var timeline_hold := false
var timeline_income_scale: float = 1.0
var timeline_transitions: int = 0
# Ordinary director steps skipped by a timeline hold (diagnostics).
var timeline_held_steps: int = 0
# Encounter admission (see ENCOUNTER ADMISSION): owner -> true / owner -> slots.
var _arrival_holds: Dictionary = {}
var _slot_reservations: Dictionary = {}
# Diagnostics (validation only).
var arrival_hold_transitions: int = 0
var arrival_held_steps: int = 0
var reservations_granted: int = 0
var reservations_refused: int = 0
var reserved_spawns: int = 0

# The marked rescue carrier (null when none). See RESCUE CARRIER in arena.gd.
var rescue_carrier: Node3D = null
# Diagnostics (read by validation, never by gameplay).
var rescue_carriers_spawned: int = 0
var enemies_replaced_for_rescue: int = 0
var spawned_count: int = 0
var spawn_failures: int = 0
# Marker indices used, newest last (capped), to verify "no immediate repeat".
var marker_history: Array[int] = []

# Remember the last marker to avoid consecutive spawns at the same point.
const PRESSURE := preload("res://data/run/pursuit_profile.tres")
var last_spawn_index: int = -1
# Marker choice, edge jitter and per-enemy behavior seeds. Separate from the
# model's RNG so marker draws never shift the enemy sequence.
var marker_rng := RandomNumberGenerator.new()
# Live enemies per definition ID (for EnemyDefinition.max_alive). Kept up to
# date with each spawned enemy's tree_exiting signal.
var live_by_id: Dictionary = {}

# Run-owned bound on simultaneous specialist attacks (Combat and Identity).
# Handed to every enemy with bind_attack_budget() before it enters the tree;
# it lives exactly as long as this director, i.e. one run.
var attack_budget := SpecialistAttackBudget.new()
# Run-owned per-physics-tick bound on terrain-steering probes (enemy.gd
# TERRAIN STEERING). Handed to every enemy with bind_terrain_budget() before
# it enters the tree; it lives exactly as long as this director (one run).
var terrain_budget := TERRAIN_BUDGET.new()
# Timed Survival's run-owned Cursed Obelisk pursuit context (null in Endless
# and in plain test arenas). Set ONCE by TimedEventController.setup() and
# handed to every enemy with bind_pursuit_field() before it enters the tree.
# See scripts/timed/obelisk_zone_field.gd.
var pursuit_field: ObeliskZoneField = null

# See AREAS: empty rect = unbounded.
var area_bounds: Rect2 = Rect2()
# Solid scenery footprints of the current bounded area (see set_area_bounds).
var area_blocked: Array[Rect2] = []
var min_player_distance: float = 8.0
# Diagnostics: bounded placements that found no valid point (skipped).
var bounded_spawn_skips: int = 0
var carriers_relocated: int = 0
var map_retargets: int = 0

var _player: Node3D
var _camera: Camera3D
var _spawn_points: Node3D
var _enemies: Node3D
var _rescue_health_multiplier: float = 2.0
var _elapsed: float = 0.0


func configure(player: Node3D, camera: Camera3D, spawn_points: Node3D, enemies: Node3D,
		map: MapDefinition, seed_value: int = 0, rescue_health_multiplier: float = 2.0) -> void:
	# Called once by Arena._ready(). seed_value 0 randomizes (like the other
	# Arena seeds); a fixed seed reproduces both the enemy sequence (model)
	# and the marker sequence (marker_rng).
	_player = player
	_camera = camera
	_spawn_points = spawn_points
	_enemies = enemies
	_rescue_health_multiplier = rescue_health_multiplier
	model = SpawnBudget.new(rules, map, seed_value)
	max_enemies = model.rules.max_live_enemies
	if seed_value != 0:
		# Derived, different stream for markers; still fully reproducible.
		marker_rng.seed = seed_value * 7919 + 17
	else:
		marker_rng.randomize()


func set_pacing_scale(scale: float) -> void:
	# RunModePolicy.director_pacing_scale, once after configure() (see
	# SpawnBudget PACING CLOCK). advance() keeps receiving the REAL run time.
	if model != null:
		model.pacing_scale = scale


func get_pacing_time() -> float:
	# The pacing-clock position of the last advance() (diagnostics/tests).
	return model.pacing_time(_elapsed) if model != null else _elapsed


func advance(delta: float, elapsed: float) -> int:
	# One director step, called by Arena._process() ONLY while PLAYING.
	# Returns how many enemies arrived. Markers follow the camera even when
	# spawning is disabled, so scripted spawns stay off-screen too.
	_elapsed = elapsed
	if _spawn_points != null and _camera != null and is_instance_valid(_player):
		_spawn_points.update_positions(_camera, _player.global_position.y)
	if not spawning_enabled or model == null or _enemies == null:
		return 0
	if timeline_hold:
		# See TIMED TIMELINE PRESSURE: no income, no tick, no arrival.
		timeline_held_steps += 1
		return 0
	if not _arrival_holds.is_empty():
		# See ENCOUNTER ADMISSION: a scripted creation batch is running.
		arrival_held_steps += 1
		return 0
	var cap := get_ordinary_cap()
	var income_scale := event_income_scale if event_pressure_active else 1.0
	income_scale = minf(income_scale, timeline_income_scale)
	# Reserved slots count as occupied for ordinary arrivals (zero without a
	# reservation, so the ordinary draw sequence is unchanged).
	var reserved := reserved_slot_total()
	var budget_step := delta * debug_rate_scale if debug_rate_scale != 1.0 else delta
	var picks := model.advance(budget_step, elapsed, _enemies.get_child_count() + reserved, live_by_id, cap, income_scale)
	var spawned := 0
	for pick in picks:
		# The per-event cap is enforced here too (spawn_definition only knows
		# max_enemies), so a boss event can never be crowded by ordinary adds.
		var enemy: Node3D = null
		if _enemies.get_child_count() + reserved_slot_total() < cap:
			pick["ordinary_arrival"] = true
			enemy = spawn_definition(pick.get("definition", null), pick)
		if enemy == null:
			# No marker / no room after all: return the points to the bank.
			model.refund(pick)
			spawn_failures += 1
		else:
			spawned += 1
			if event_pressure_active:
				event_arrivals += 1
	return spawned


func set_event_pressure(active: bool, income_scale: float = 1.0, live_cap: int = 120, rescue_slots: int = 0) -> void:
	# Called by the BossDirector every PLAYING frame (see BOSS EVENTS). The
	# values are instance-local; the shared DirectorRules are never touched.
	# On every ON/OFF TRANSITION the budget's bank, tick phase and planned
	# pick are discarded, so neither the start nor the end of a boss event
	# can release points that were saved up under the other regime (no
	# stored burst when the boss dies).
	if active != event_pressure_active:
		event_transitions += 1
		if model != null:
			model.points = 0.0
			model.tick_accumulator = 0.0
			model.next_pick = {}
	event_pressure_active = active
	event_income_scale = clampf(income_scale, 0.0, 1.0) if is_finite(income_scale) else 1.0
	event_live_cap = clampi(live_cap, 1, DirectorRules.HARD_MAX_LIVE_ENEMIES)
	# (Parameter named rescue_slots: `reserved_slots` is the encounter
	# admission query below; the 4th positional argument is unchanged.)
	event_reserved_slots = clampi(rescue_slots, 0, 4)


func set_pursuit_field(field: ObeliskZoneField) -> void:
	# See pursuit_field. Enemies spawned from now on receive it; it carries no
	# effect until its owner activates it, so binding early changes nothing.
	pursuit_field = field


func set_timeline_pressure(hold: bool, income_scale: float = 1.0) -> void:
	# See TIMED TIMELINE PRESSURE. Instance-local; rules are never touched.
	var scale := clampf(income_scale, 0.0, 1.0) if is_finite(income_scale) else 1.0
	if hold != timeline_hold or not is_equal_approx(scale, timeline_income_scale):
		timeline_transitions += 1
		if model != null:
			model.points = 0.0
			model.tick_accumulator = 0.0
			model.next_pick = {}
	timeline_hold = hold
	timeline_income_scale = scale


static func is_protected_actor(enemy: Node) -> bool:
	# Never removed by cap replacement or crowd thinning (see PROTECTED ACTORS).
	# Every child of the Enemies container is an enemy.gd instance.
	return enemy.is_in_group(&"bosses") or bool(enemy.is_cure_carrier) or bool(enemy.is_event_protected)


func thin_crowd(max_removals: int, min_distance: float) -> int:
	# While a boss event is active and MORE ordinary enemies live
	# than the event cap allows, remove up to max_removals of the FARTHEST
	# ordinary enemies that are at least min_distance away AND off-screen,
	# so nobody sees them vanish. Exactly like distance cleanup: no kill, no
	# XP, no cure drop, no death puddle. The rescue carrier and the boss are
	# never removed; visible enemies are left for the player to fight.
	if not event_pressure_active or _enemies == null or not is_instance_valid(_player):
		return 0
	var removed := 0
	var cap := get_ordinary_cap()
	var min_sq := min_distance * min_distance
	while removed < max_removals and _enemies.get_child_count() > cap:
		var farthest: Node3D = null
		var best := min_sq
		for enemy in _enemies.get_children():
			if is_protected_actor(enemy) or enemy.is_dead:
				continue
			var offset: Vector3 = enemy.global_position - _player.global_position
			offset.y = 0.0
			var distance := offset.length_squared()
			if distance >= best and _is_off_screen(enemy):
				best = distance
				farthest = enemy
		if farthest == null:
			break
		_enemies.remove_child(farthest)
		farthest.queue_free()
		removed += 1
	enemies_thinned += removed
	return removed


func _is_off_screen(enemy: Node3D) -> bool:
	# Projected body centre outside the viewport grown by 60 px. Without a
	# usable camera (headless edge cases) only the distance rule applies.
	if _camera == null or not _camera.is_inside_tree() or not enemy.is_inside_tree():
		return true
	var point := enemy.global_position + Vector3.UP * 0.9
	if _camera.is_position_behind(point):
		return true
	var rect := _camera.get_viewport().get_visible_rect().grow(60.0)
	return not rect.has_point(_camera.unproject_position(point))


func get_ordinary_cap() -> int:
	# Live-enemy limit for ORDINARY arrivals right now (the boss and the
	# rescue carrier are placed through their own paths and only ever obey
	# max_enemies). Never below 1.
	if not event_pressure_active:
		return max_enemies
	return clampi(mini(max_enemies - event_reserved_slots, event_live_cap), 1, max_enemies)


func spawn_definition(definition: EnemyDefinition, modifiers: Dictionary = {}, at_position: Variant = null) -> Node3D:
	# The single instancing path (normal schedule, scripted spawns, tests).
	# modifiers: {"health_multiplier", "elite", "xp_reward"} from SpawnBudget;
	# missing keys mean "unscaled". at_position null = random off-screen marker.
	# Returns null (and spawns nothing) at the live cap or without markers.
	if _enemies == null or _enemies.get_child_count() >= max_enemies:
		return null
	# See ENCOUNTER ADMISSION: a reserved spawn consumes its owner's slot; any
	# other non-boss spawn treats every reserved slot as occupied.
	var reservation := StringName(modifiers.get("reservation", &""))
	var uses_reservation := reservation != &"" and int(_slot_reservations.get(reservation, 0)) > 0
	if not uses_reservation and not (definition != null and definition.is_boss_definition()) \
			and _enemies.get_child_count() + reserved_slot_total() >= max_enemies:
		return null
	var position: Vector3
	if at_position is Vector3:
		position = at_position
	else:
		# A bounded area may find no valid point (null = skip).
		var found: Variant = _find_spawn_position(bool(modifiers.get("ordinary_arrival", false)))
		if not (found is Vector3):
			return null
		position = found
	var enemy := _instantiate(definition)
	if enemy == null:
		return null
	enemy.configure_spawn(
		float(modifiers.get("health_multiplier", 1.0)),
		bool(modifiers.get("elite", false)),
		int(modifiers.get("xp_reward", -1)),
		marker_rng.randi())
	# Optional per-spawn setup before _ready() (for example, the boss receives
	# its BossDefinition and stage here). Never present in ordinary picks.
	var setup: Variant = modifiers.get("setup", null)
	if setup is Callable and (setup as Callable).is_valid():
		(setup as Callable).call(enemy)
	if uses_reservation:
		# Consumed BEFORE the enemy enters the tree, so the live count and the
		# reservation never count the same slot twice.
		_consume_reservation(reservation)
	# The spawn owner's reward provenance (never decided on death).
	var provenance: Variant = modifiers.get("provenance", DamageSource.PROVENANCE_REGULAR)
	enemy.set_meta(DamageSource.PROVENANCE_META, StringName(provenance) if (provenance is StringName \
		or provenance is String) else DamageSource.PROVENANCE_SUMMONED)
	_add_enemy(enemy, position)
	return enemy


# ------------------------------------------------- encounter admission --

func set_arrival_hold(owner_id: StringName, hold: bool) -> void:
	# See ENCOUNTER ADMISSION. A change of the COMBINED state discards the bank,
	# the tick phase and the planned pick (no stored burst on release).
	if owner_id == &"":
		return
	var was_held := not _arrival_holds.is_empty()
	if hold:
		_arrival_holds[owner_id] = true
	else:
		_arrival_holds.erase(owner_id)
	if was_held != (not _arrival_holds.is_empty()):
		arrival_hold_transitions += 1
		if model != null:
			model.points = 0.0
			model.tick_accumulator = 0.0
			model.next_pick = {}


func is_arrival_held(owner_id: StringName = &"") -> bool:
	return _arrival_holds.has(owner_id) if owner_id != &"" else not _arrival_holds.is_empty()


func is_arrival_held_by_other(owner_id: StringName) -> bool:
	# True while any owner OTHER than owner_id holds arrivals (an owner asking
	# whether a foreign scripted batch runs, its own hold excluded).
	for key: StringName in _arrival_holds:
		if key != owner_id:
			return true
	return false


func free_slots() -> int:
	# Slots of the HARD live cap that are neither alive nor reserved.
	if _enemies == null:
		return 0
	return maxi(0, max_enemies - _enemies.get_child_count() - reserved_slot_total())


func reserve_slots(owner_id: StringName, count: int) -> bool:
	# All or nothing, never evicting: true only when `count` slots are free
	# right now. An owner holds at most ONE reservation (a new request
	# replaces an unconsumed one).
	if owner_id == &"" or count <= 0 or _enemies == null:
		reservations_refused += 1
		return false
	var previous := int(_slot_reservations.get(owner_id, 0))
	_slot_reservations.erase(owner_id)
	if free_slots() < count:
		if previous > 0:
			_slot_reservations[owner_id] = previous
		reservations_refused += 1
		return false
	_slot_reservations[owner_id] = count
	reservations_granted += 1
	return true


func reserved_slots(owner_id: StringName) -> int:
	return int(_slot_reservations.get(owner_id, 0))


func reserved_slot_total() -> int:
	var total := 0
	for value: Variant in _slot_reservations.values():
		total += int(value)
	return total


func limit_reservation(owner_id: StringName, count: int) -> void:
	# Shrink (never grow) the owner's unconsumed reservation, e.g. when a
	# planned slot was dropped. Growing always goes through reserve_slots().
	var current := int(_slot_reservations.get(owner_id, 0))
	if count <= 0:
		_slot_reservations.erase(owner_id)
	elif count < current:
		_slot_reservations[owner_id] = count


func release_slots(owner_id: StringName) -> int:
	# Returns how many unconsumed slots were released (idempotent).
	var released := int(_slot_reservations.get(owner_id, 0))
	_slot_reservations.erase(owner_id)
	return released


func release_owner(owner_id: StringName) -> void:
	# Every exit path of an encounter batch: hold AND reservation (idempotent).
	release_slots(owner_id)
	set_arrival_hold(owner_id, false)


func _consume_reservation(owner_id: StringName) -> void:
	var left := int(_slot_reservations.get(owner_id, 0)) - 1
	if left > 0:
		_slot_reservations[owner_id] = left
	else:
		_slot_reservations.erase(owner_id)
	reserved_spawns += 1


func get_difficulty_level() -> int:
	# HUD "Difficulty" number (time based, endless, separate from char level).
	if model == null:
		return 1
	return model.difficulty_level(_elapsed)


func live_enemy_count() -> int:
	return _enemies.get_child_count() if _enemies != null else 0


func to_snapshot() -> Dictionary:
	# Model state plus the marker memory (for deterministic tests).
	var data := model.to_snapshot() if model != null else {}
	data["last_spawn_index"] = last_spawn_index
	data["marker_rng_state"] = marker_rng.state
	return data


# ----------------------------------------------------------------- areas --

func set_map(map: MapDefinition) -> void:
	# See AREAS: retarget WITHOUT configure()/reset. The SAME
	# SpawnBudget keeps its RNG, bank, tick phase and statistics; only the
	# planned-but-unspent pick (map dependent) is discarded and re-planned
	# from the new map on the next step.
	if model == null:
		return
	if model.map != map:
		map_retargets += 1
	model.map = map
	model.next_pick = {}


func set_area_bounds(bounds: Rect2, player_distance: float = 8.0, blocked: Array = []) -> void:
	# blocked: world X/Z footprints of solid scenery inside the walls
	# (AreaController.get_blocked_zones); bounded candidates inside one (grown
	# by SPAWN_OBSTACLE_MARGIN) are rejected. Empty keeps the old answers.
	area_bounds = bounds
	min_player_distance = maxf(0.0, player_distance) if is_finite(player_distance) else 8.0
	area_blocked.clear()
	for item: Variant in blocked:
		if item is Rect2:
			area_blocked.append(item)


func relocate_carrier() -> bool:
	# Area travel: move the SAME marked rescue carrier (health, marker, XP,
	# identity unchanged) to a valid spawn point of the current area. If no
	# ideal point exists this frame it goes to the inside point farthest from
	# the player (never outside the walls, never deleted, never re-created).
	if not has_marked_carrier() or not is_instance_valid(_player):
		return false
	var found: Variant = _find_spawn_position()
	var point: Vector3
	if found is Vector3:
		point = found
	else:
		point = AreaBounds.farthest_inside_point(area_bounds, _player.global_position, SPAWN_WALL_MARGIN, area_blocked) \
			if AreaBounds.is_bounded(area_bounds) else _player.global_position + Vector3(0.0, 0.0, -20.0)
	point.y = _player.global_position.y
	rescue_carrier.global_position = point
	rescue_carrier.velocity = Vector3.ZERO
	rescue_carrier.knockback_velocity = Vector3.ZERO
	# A detour of the old area means nothing here (terrain steering).
	if rescue_carrier.has_method("reset_terrain_steering"):
		rescue_carrier.reset_terrain_steering()
	carriers_relocated += 1
	return true


func _find_spawn_position(ordinary: bool = false) -> Variant:
	# One placement decision (Vector3, or null = skip this spawn).
	# Moving ordinary arrivals can prefer the leading screen edge. Bounded
	# placement still checks every candidate against the original constraints.
	if _spawn_points == null or _spawn_points.get_child_count() == 0 or not is_instance_valid(_player):
		return null
	if not AreaBounds.is_bounded(area_bounds):
		return _next_marker_position(ordinary)
	for _attempt in range(MAX_MARKER_TRIES):
		var candidate := _next_marker_position(ordinary and _attempt == 0)
		if is_valid_bounded_spawn(candidate):
			return candidate
	# Fallback: random points on a ring just beyond the minimum distance
	# (min .. min + INTERIOR_RING_WIDTH metres), so arrivals stay close to the
	# action and a rescue carrier stays reachable even under the 5 s
	# infection floor (8 m/s x 5 s = 40 m > the 24 m outer ring).
	var feet := _player.global_position
	for _attempt in range(MAX_INTERIOR_TRIES):
		var angle := marker_rng.randf() * TAU
		var distance := min_player_distance + marker_rng.randf() * INTERIOR_RING_WIDTH
		var candidate := Vector3(feet.x + cos(angle) * distance, feet.y, feet.z + sin(angle) * distance)
		if is_valid_bounded_spawn(candidate):
			return candidate
	bounded_spawn_skips += 1
	return null


func is_valid_bounded_spawn(point: Vector3) -> bool:
	# Inside the walls (with margin), clear of solid scenery, far enough from
	# the player, off-screen.
	if not AreaBounds.contains(area_bounds, point, SPAWN_WALL_MARGIN):
		return false
	if not AreaBounds.is_clear(area_blocked, point, SPAWN_OBSTACLE_MARGIN):
		return false
	if is_instance_valid(_player):
		var offset := Vector2(point.x - _player.global_position.x, point.z - _player.global_position.z)
		if offset.length() < min_player_distance:
			return false
	return _is_point_off_screen(point + Vector3.UP * 0.9)


func _is_point_off_screen(point: Vector3) -> bool:
	if _camera == null or not _camera.is_inside_tree():
		return true
	if _camera.is_position_behind(point):
		return true
	var rect := _camera.get_viewport().get_visible_rect().grow(OFF_SCREEN_GROW_PIXELS)
	return not rect.has_point(_camera.unproject_position(point))


# --------------------------------------------------------------- markers --

func _next_marker_position(ordinary: bool = false) -> Vector3:
	var index := _choose_spawn_index()
	# Only compare a second lane on actual ordinary arrivals. Never change
	# positional events or rescues. No new frame scans or marker allocations.
	if ordinary and _player is CharacterBody3D and _spawn_points.get_child_count() > 2:
		var travel := (_player as CharacterBody3D).velocity
		travel.y = 0.0
		if travel.length_squared() > PRESSURE.moving_speed * PRESSURE.moving_speed and marker_rng.randf() < PRESSURE.ahead_chance:
			var other := _choose_spawn_index()
			var first := _spawn_points.get_child(index) as Node3D
			var second := _spawn_points.get_child(other) as Node3D
			if first != null and second != null and (second.global_position - first.global_position).dot(travel) > 0.0:
				index = other
	last_spawn_index = index
	marker_history.append(index)
	if marker_history.size() > MARKER_HISTORY_LIMIT:
		marker_history.remove_at(0)
	# The helper projects a jittered screen-edge point through the camera.
	return _spawn_points.get_spawn_position(index, _camera, _player.global_position.y, marker_rng)


func _choose_spawn_index() -> int:
	# Choose a marker uniformly except the one used immediately before.
	var count := _spawn_points.get_child_count()
	if count <= 1:
		return 0
	if last_spawn_index < 0:
		return marker_rng.randi_range(0, count - 1)
	# Draw from one fewer entry, then skip the excluded index. This avoids
	# retry loops and gives every other marker the same probability.
	var index := marker_rng.randi_range(0, count - 2)
	return index + 1 if index >= last_spawn_index else index


# -------------------------------------------------------------- instancing --

func _instantiate(definition: EnemyDefinition) -> Node3D:
	# Behavior variants bring their own scene (script extends enemy.gd); the
	# definition must be assigned BEFORE add_child so _ready() can build it.
	var scene: PackedScene = ENEMY_SCENE
	if definition != null and definition.scene != null:
		scene = definition.scene
	var instance := scene.instantiate()
	# Data-driven variants may be assigned the wrong PackedScene or have a
	# script that failed to load. Reject and free that unattached instance
	# instead of calling missing methods and leaking a body on every tick.
	if not instance is Node3D or not instance.has_method("configure_spawn") or not instance.has_signal("defeated"):
		instance.free()
		return null
	var enemy := instance as Node3D
	enemy.definition = definition
	return enemy


func _add_enemy(enemy: Node3D, spawn_position: Vector3) -> void:
	# Shared by ordinary arrivals and the rescue carrier. The arena connects
	# the enemy's context signals in its enemy_spawned handler (before the
	# enemy enters the tree), so every enemy reports hits, kills and hazard
	# requests the same way.
	enemy.player = _player
	if not enemy.has_meta(DamageSource.PROVENANCE_META):
		# The rescue carrier path: an ordinary regular enemy.
		enemy.set_meta(DamageSource.PROVENANCE_META, DamageSource.PROVENANCE_REGULAR)
	# Specialists share the run's attack budget (no global owner exists).
	if enemy.has_method("bind_attack_budget"):
		enemy.bind_attack_budget(attack_budget)
	# Every enemy shares the run's terrain-steering probe budget.
	if enemy.has_method("bind_terrain_budget"):
		enemy.bind_terrain_budget(terrain_budget)
	# Timed Survival: the obelisk pursuit context (inert until the circle shows).
	if pursuit_field != null and enemy.has_method("bind_pursuit_field"):
		enemy.bind_pursuit_field(pursuit_field)
	enemy_spawned.emit(enemy)
	var definition: EnemyDefinition = enemy.definition
	var id: StringName = definition.id if definition != null else &"walker"
	live_by_id[id] = int(live_by_id.get(id, 0)) + 1
	# tree_exiting fires once when the enemy leaves (death, cleanup,
	# replacement or scene change), keeping the per-type count exact.
	enemy.tree_exiting.connect(_on_enemy_left.bind(id), CONNECT_ONE_SHOT)
	# Register the body at its actual spawn transform. Adding it at the
	# origin and teleporting afterwards lets early physics recovery/contact
	# callbacks see a body inside the player for one synchronization step.
	enemy.position = _enemies.to_local(spawn_position)
	_enemies.add_child(enemy)
	spawned_count += 1


func _on_enemy_left(id: StringName) -> void:
	live_by_id[id] = maxi(0, int(live_by_id.get(id, 0)) - 1)


# ---------------------------------------------------------- rescue carrier --

func provide_rescue(rescue_pickup_available: bool) -> bool:
	# Called by the arena while RunState.needs_rescue() is true. Returns true
	# when this episode HAS its rescue: a rescue cure still lying on the
	# ground (reused, no new carrier), a marked carrier that is still alive,
	# or a carrier spawned right now. False means "retry next frame" (no
	# spawn marker, or no ordinary enemy could be replaced at the cap).
	if rescue_pickup_available or has_marked_carrier():
		return true
	return _spawn_rescue_carrier()


func has_marked_carrier() -> bool:
	return is_instance_valid(rescue_carrier) and rescue_carrier.is_cure_carrier and not rescue_carrier.is_dead


func get_marked_carrier() -> Node3D:
	return rescue_carrier if has_marked_carrier() else null


func forget_carrier(enemy: Node3D) -> void:
	# The marked carrier was killed; the arena drops its guaranteed cure.
	if enemy == rescue_carrier:
		rescue_carrier = null


func release_rescue_carrier() -> void:
	# The player is no longer infected: the carrier loses its marker and its
	# guaranteed cure but keeps its health (see Enemy.release_cure_carrier).
	# Safe to call repeatedly.
	if is_instance_valid(rescue_carrier):
		rescue_carrier.release_cure_carrier()
	rescue_carrier = null


func _spawn_rescue_carrier() -> bool:
	if _spawn_points == null or _spawn_points.get_child_count() == 0:
		return false
	# Find the point FIRST, so a bounded area without a valid
	# point this frame neither replaces an enemy nor creates a node (the
	# arena simply retries next frame).
	var found: Variant = _find_spawn_position()
	if not (found is Vector3) or not _make_room_for_rescue():
		return false
	var carrier_definition := RESCUE_CARRIER_DEFINITION
	if model != null and model.map != null and model.map.rescue_enemy != null:
		carrier_definition = model.map.rescue_enemy
	if carrier_definition.is_boss_definition():
		return false
	var enemy := _instantiate(carrier_definition)
	if enemy == null:
		return false
	enemy.configure_cure_carrier(_rescue_health_multiplier)
	# Difficulty scaling is capped for the rescue (DirectorRules
	# rescue_health_scale_cap); never elite; base Tank XP (xp -1).
	var scale := model.rescue_health_multiplier(_elapsed) if model != null else 1.0
	enemy.configure_spawn(scale, false, -1, marker_rng.randi())
	_add_enemy(enemy, found)
	rescue_carrier = enemy
	rescue_carriers_spawned += 1
	return true


func _make_room_for_rescue() -> bool:
	# Keep max_enemies a hard cap: replace the farthest ordinary enemy rather
	# than exceeding it. remove_child() frees the slot immediately (queue_free
	# alone would still count until the end of the frame). The removed enemy
	# emits nothing, exactly like distance cleanup: no kill, XP, drop or puddle.
	var removed := _make_room()
	enemies_replaced_for_rescue += maxi(0, removed)
	return removed >= 0


func make_room_for_special() -> bool:
	# The boss uses the same replacement rule as the rescue
	# carrier when it must emerge into a full arena. Returns true when a slot
	# is free now.
	if _enemies == null or _player == null:
		return false
	var removed := _make_room()
	enemies_replaced_for_boss += maxi(0, removed)
	return removed >= 0


func _make_room() -> int:
	# Shared replacement loop. Returns how many ordinary enemies were removed,
	# or -1 when the cap could not be met (nothing replaceable is left). A
	# marked carrier and a boss (group "bosses", alive or collapsing) are
	# NEVER removed, so a rescue can never evict the boss and the boss can
	# never evict the rescue. Everything else follows the ordinary
	# replacement rule.
	var removed := 0
	var guard := _enemies.get_child_count()
	while _enemies.get_child_count() >= max_enemies and guard > 0:
		guard -= 1
		var farthest: Node3D = null
		var best := -1.0
		for enemy in _enemies.get_children():
			if is_protected_actor(enemy):
				continue
			var distance: float = (enemy.global_position - _player.global_position).length_squared()
			if distance > best:
				best = distance
				farthest = enemy
		if farthest == null:
			return -1
		_enemies.remove_child(farthest)
		farthest.queue_free()
		removed += 1
	return removed if _enemies.get_child_count() < max_enemies else -1
