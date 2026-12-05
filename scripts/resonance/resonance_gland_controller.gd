class_name ResonanceGlandController
extends Node

# ---------------------------------------------------------------------------
# ResonanceGlandController: the Resonance Gland of ONE run. A rare world drop
# (an infected organ with a luminous crystal core) that, once walked over,
# widens the Mutation Shard collection radius from 1.75 m to 7.0 m for 30
# active seconds and, for the same time and radius, pulls the run's usable
# ground Cures (ordinary, rescue and reward) and other ground glands of the
# current area to the player (RESONANCE PULL below). It never attracts or
# opens chests, Insight sites, the oasis, the Shelter, portals, enemies or
# projectiles, and it never grants XP itself. Created and wired by the Arena
# (composed right after the MutationShardController); freed with the arena
# scene, so Restart and Title reset it and nothing is ever written to the
# profile or settings.
#
# OWNS
#   model    ResonanceGlandModel: own seeded RNG stream (derived from the
#            run's loot seed), own spawn cooldown, own ground cap (2, all
#            areas), ground lifetimes (20 s), the buff timer (30 s, refresh),
#            the gland flights of the pull
#   visuals  ONE root ("GlandVisuals") with a fixed pool of MAX_GROUND slots
#            (camera-facing pixel organ, a small flat additive glow pool, the
#            common PixelShadows blot). Shared immutable art (ResonanceGlandArt);
#            no light, Area3D, physics body or tween per gland, and nothing
#            under arena.Pickups (the CureController treats that container
#            as Cure-only).
# USES (not owned): RunFlow, the Player (feet position, resonance tint), the
#   AreaController (area tags, floor height, bounds), the CureController (a
#   narrow pull service: advance_resonance_pull / land_resonance_pulls).
#
# RESONANCE PULL (Resonance item pickups patch; motion rule and constants in
#   ResonanceGlandModel RESONANCE PULL)
#   advance() is the ONE driver, PLAYING only. With the buff time left
#   BEFORE this step's tick (`left`), only min(delta, left) of the step is
#   active, capped at PULL_MAX_STEP; that share
#     1. starts/moves gland flights of the current area (model.pull), then
#     2. asks the CureController to start/move usable Cures of the current
#        area (it owns the pouch budget; a full healthy pouch starts none).
#   If the buff is no longer active after the tick (expired inside this
#   step, or never active), every flight lands where it is. THEN the
#   ordinary proximity pickup (collect_near) runs: a pulled gland is taken
#   only at its actual arrival within PICKUP_REACH, refreshing the same buff
#   once (one sound, one `changed`). A buff that starts or restarts in this
#   step pulls from the NEXT step on, so a gland chain is bounded to one
#   activation per step (no same-frame cascade, no recursion). Cures are
#   claimed ONLY by CureController.collect_touching() in the physics step;
#   nothing here awards, stores or heals.
#   Landing also happens on set_area_context() to another area (old-area
#   items keep their current position and owner), land_flights() (the
#   secured Timed finale) and cancel_for_result(). Age and lifetime are never
#   touched. No random number, physics shape, tween or node per item.
#
# LIFECYCLE / FREEZE (the Arena drives every step; this node has no _process)
#   on_enemy_killed()   the Arena's kill pipeline, AFTER the Cure drop, for
#                       accepted genuine kills only (replays, despawn,
#                       distance cleanup, cap replacement and secured
#                       retirement never reach it). Boss, optional-boss and
#                       rescue-carrier kills never roll; a secured run (the
#                       Timed finale frame) never drops a gland.
#   advance(delta)      Arena.advance_frame, PLAYING only, right BEFORE the
#                       Mutation Shards: buff tick, ground expiry, cooldown,
#                       RESONANCE PULL (active share only), landing on
#                       expiry, proximity pickup (refresh), tint, visuals.
#                       Pause, every modal, travel/fades, SECURED and the
#                       result never call it, so every timer and every
#                       flight freezes there.
#                       Guarded as a whole step against reentrant calls.
#                       An invalid delta (NaN, INF, negative) rejects the
#                       whole step before anything runs; 0 is a valid step.
#   collection_radius() the radius the Arena hands to shards.advance() in the
#                       SAME frame (a pickup that triggers a shard level-up
#                       in this frame opens the modal after the shard step,
#                       exactly like any collection).
#   set_area_context()  start and every completed travel: only glands of the
#                       current area are drawn, pulled and collectable; a
#                       change of area lands every flight first.
#   land_flights()      the secured Timed finale (Arena._secure_victory):
#                       every flight lands; SECURED never pulls or collects
#                       Cures/glands (and the finale shard sweep never
#                       touches them).
#   cancel_for_result() RESULT: the ledger closes (no drop, pickup, pull or
#                       timer), every flight lands, the tint is removed.
#   grant_reward_buff() REWARD GRANT (Oasis pool: Resonant Water): the SAME
#                       buff (model, radius, pull, HUD line, tint, freeze,
#                       expiry), refreshed to 30 s, from an intentional modal
#                       reward; it pulls from the next PLAYING step on.
#                       Accepted only while the run is live in PLAYING or in
#                       the OASIS choice that grants it (the tree is paused
#                       there); refused after the result, during a scene
#                       transition, in any other state, while closed and
#                       re-entrantly. No ground gland, roll, cooldown or cap
#                       is touched; no second visual owner exists.
# ---------------------------------------------------------------------------

signal changed

const HOVER_HEIGHT := 0.18
const BOB_HEIGHT := 0.07
const BOB_SPEED := 2.6
const HALO_PULSE := 0.1
const HALO_SPEED := 4.0
const HALO_LIFT := 0.01
const SHADOW_DEPTH_RATIO := 0.5
const PICKUP_SOUND := &"sand_step_ready"
const PICKUP_PITCH := 0.8

var flow: RunFlow
var player: Node3D
var areas: AreaController
# RESONANCE PULL service for ground Cures (null in isolated controller tests).
var cures: CureController
var model: ResonanceGlandModel
var area: StringName = &""
var bounds := Rect2()

var _closed := false
var _advancing := false
var _refresh_queued := false
var _tint_active := false
# True after a pull step until every flight landed (skips idle landing work).
var _pull_live := false
var _root: Node3D
var _slots: Array[Node3D] = []

# Diagnostics (validation and the debug inspector; never read by gameplay).
var drop_requests: int = 0
var secured_refused: int = 0
var ineligible_kills: int = 0
var sound_requests: int = 0
var reentry_refused: int = 0
var visual_refreshes: int = 0
var drawn_last: int = 0
var tint_changes: int = 0
var reward_grants_refused: int = 0
var pull_steps: int = 0
var landings: int = 0


func setup(run_flow: RunFlow, actor: Node3D, area_controller: AreaController, loot_seed: int,
		cure_owner: CureController = null) -> void:
	flow = run_flow
	player = actor
	areas = area_controller
	cures = cure_owner
	model = ResonanceGlandModel.new(ResonanceGlandModel.derive_seed(loot_seed))
	_build_visuals()


# ------------------------------------------------------------------- drops --

func on_enemy_killed(origin: Vector3, chance: float, carrier: bool, boss_kill: bool) -> StringName:
	# One ACCEPTED genuine kill (see LIFECYCLE). `chance` is the enemy's
	# UNSCALED get_cure_drop_chance(), rolled on this controller's own stream.
	if carrier or boss_kill:
		ineligible_kills += 1
		return ResonanceGlandModel.DROP_REFUSED
	if _closed:
		return ResonanceGlandModel.DROP_REFUSED
	if flow != null and flow.secured:
		secured_refused += 1
		return ResonanceGlandModel.DROP_REFUSED
	drop_requests += 1
	var point := Vector3(origin.x, _ground_y(), origin.z)
	point = AreaBounds.clamp_point(bounds, point, 0.6)
	var result: StringName = model.try_drop(chance, area, point)
	if result == ResonanceGlandModel.DROP_SUCCESS:
		_queue_refresh()
		changed.emit()
	return result


# ---------------------------------------------------------------- per frame --

func advance(delta: float) -> void:
	# See LIFECYCLE. PLAYING frames only.
	if _advancing:
		reentry_refused += 1
		return
	if _closed or flow == null or not flow.is_playing():
		return
	if not ResonanceGlandModel.is_valid_delta(delta):
		# NaN, +/-INF or a negative delta: the WHOLE step is ignored here,
		# not just the model's timers. No pickup, buff/radius grant, sound,
		# tint, visual pass, `changed`, ground ageing or cooldown change;
		# counted once in model.ignored_deltas (model.advance is not called).
		model.note_ignored_delta()
		return
	_advancing = true
	var notify := false
	# RESONANCE PULL: only the share of this step that the buff (as it was
	# BEFORE the tick) still covers may move anything.
	var active_share := minf(delta, model.remaining_seconds())
	var ticked: Dictionary = model.advance(delta)
	if bool(ticked.buff_expired) or not (ticked.expired as Array).is_empty():
		notify = true
	var feet_ok := is_instance_valid(player) and player.is_inside_tree()
	if active_share > 0.0 and feet_ok:
		_pull(active_share, player.global_position)
	if not model.is_active():
		_land_if_live()
	if feet_ok:
		var taken := model.collect_near(area, player.global_position)
		if taken > 0:
			notify = true
			sound_requests += 1
			GameAudio.play_sfx(PICKUP_SOUND, PICKUP_PITCH)
	_sync_tint()
	_refresh_visuals()
	if notify:
		changed.emit()
	_advancing = false


func can_grant_reward_buff() -> bool:
	# See REWARD GRANT: the live gate, also used to filter the oasis offer.
	if _closed or _advancing or flow == null or model == null or model.closed:
		return false
	return flow.state == RunFlow.State.PLAYING or flow.state == RunFlow.State.OASIS


func grant_reward_buff() -> bool:
	# See REWARD GRANT. Returns true when the buff now runs (fresh 30 s).
	if not can_grant_reward_buff():
		reward_grants_refused += 1
		return false
	if not model.grant_buff():
		reward_grants_refused += 1
		return false
	_sync_tint()
	changed.emit()
	return true


func collection_radius() -> float:
	# The shard collection radius for THIS frame (plain data, see model).
	if _closed:
		return ResonanceGlandModel.BASE_RADIUS
	return model.collection_radius()


func is_active() -> bool:
	return not _closed and model.is_active()


func remaining_seconds() -> float:
	# 0 when inactive or after the result (the HUD hides its line then).
	return 0.0 if _closed else model.remaining_seconds()


func cancel_for_result() -> void:
	# RESULT: nothing is dropped, collected, pulled or timed after the
	# outcome; flights land where they are (transient state cleared).
	_closed = true
	model.close()
	land_flights()
	_sync_tint()


func land_flights() -> void:
	# See RESONANCE PULL: every gland and Cure flight stops where it is now
	# (also used by the secured Timed finale). Safe to repeat.
	landings += 1
	model.land_flights()
	if is_instance_valid(cures):
		cures.land_resonance_pulls()
	_pull_live = false


func flight_count() -> int:
	# Glands and Cures currently pulled (inspection only).
	var count := model.flying_count()
	if is_instance_valid(cures):
		count += cures.resonance_pull_count()
	return count


# ------------------------------------------------------------------- areas --

func set_area_context(current_id: StringName, area_bounds: Rect2) -> void:
	# A real area change cancels every flight first: old-area glands and
	# Cures stay owned by that area at their current position (see RESONANCE
	# PULL); they may be pulled again only after a return while resonant.
	if current_id != area:
		land_flights()
	area = current_id
	bounds = area_bounds
	_queue_refresh()


# ------------------------------------------------------------- inspection --

func ground_count() -> int:
	return model.ground_count()


func visible_count() -> int:
	return drawn_last


func get_visual_root() -> Node3D:
	return _root


func get_slots() -> Array[Node3D]:
	return _slots


func snapshot() -> Dictionary:
	var data := model.snapshot()
	data["area"] = area
	data["drawn"] = drawn_last
	data["drop_requests"] = drop_requests
	data["secured_refused"] = secured_refused
	data["ineligible_kills"] = ineligible_kills
	data["sound_requests"] = sound_requests
	data["reentry_refused"] = reentry_refused
	data["tint"] = _tint_active
	data["closed"] = _closed
	data["reward_grants_refused"] = reward_grants_refused
	data["pull_steps"] = pull_steps
	data["landings"] = landings
	data["cure_flights"] = cures.resonance_pull_count() if is_instance_valid(cures) else 0
	return data


# ----------------------------------------------------------------- visuals --

func _build_visuals() -> void:
	_root = Node3D.new()
	_root.name = "GlandVisuals"
	add_child(_root)
	var size := ResonanceGlandArt.world_size()
	for index in range(ResonanceGlandModel.MAX_GROUND):
		var slot := Node3D.new()
		slot.name = "Gland%d" % index
		slot.visible = false
		_root.add_child(slot)
		# Flat glow pool on the ground (drawn just after the shadow blot).
		var halo := MeshInstance3D.new()
		halo.name = "Halo"
		halo.mesh = ResonanceGlandArt.halo_mesh()
		halo.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		halo.position.y = PixelShadows.GROUND_LIFT + HALO_LIFT
		slot.add_child(halo)
		var organ := MeshInstance3D.new()
		organ.name = "Organ"
		organ.mesh = ResonanceGlandArt.quad_mesh()
		organ.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		organ.position.y = HOVER_HEIGHT + size.y * 0.5
		slot.add_child(organ)
		PixelShadows.add_to(slot, Vector2(size.x, size.x * SHADOW_DEPTH_RATIO))
		_slots.append(slot)


func _queue_refresh() -> void:
	# Drops arrive inside physics/bullet callbacks and travel steps: draw them
	# once, deferred (also while the tree is paused behind a modal).
	if _refresh_queued:
		return
	_refresh_queued = true
	_deferred_refresh.call_deferred()


func _deferred_refresh() -> void:
	_refresh_queued = false
	if is_inside_tree():
		_refresh_visuals()


func _refresh_visuals() -> void:
	# Bounded: MAX_GROUND slots. Only glands of the CURRENT area are drawn,
	# each slot (organ, glow pool and pixel shadow together) at the record's
	# CURRENT position, so a pulled gland is drawn where it really is; the
	# animation phase comes from each gland's own age, so it freezes with
	# the run. The last BLINK_SECONDS blink like every ground pickup.
	if _root == null:
		return
	visual_refreshes += 1
	var used := 0
	var size := ResonanceGlandArt.world_size()
	for record: Dictionary in model.records():
		if used >= _slots.size():
			break
		if StringName(record.area) != area:
			continue
		var slot := _slots[used]
		used += 1
		var age := float(record.age)
		var point: Vector3 = record.pos
		slot.position = point
		slot.visible = true
		var left := ResonanceGlandModel.GROUND_LIFETIME - age
		var shown := left > ResonanceGlandModel.BLINK_SECONDS or fmod(age * 6.0, 1.0) < 0.6
		var lift := HOVER_HEIGHT + size.y * 0.5 + BOB_HEIGHT * sin(age * BOB_SPEED + float(record.id))
		var organ := slot.get_node("Organ") as MeshInstance3D
		var halo := slot.get_node("Halo") as MeshInstance3D
		organ.visible = shown
		organ.position.y = lift
		halo.visible = shown
		var pulse := 1.0 + HALO_PULSE * sin(age * HALO_SPEED)
		halo.scale = Vector3(pulse, 1.0, pulse)
	for index in range(used, _slots.size()):
		_slots[index].visible = false
	drawn_last = used


func is_slot_art_visible(index: int) -> bool:
	# Validation helper: the slot is drawn and not in its blink-off phase.
	if index < 0 or index >= _slots.size() or not _slots[index].visible:
		return false
	return (_slots[index].get_node("Organ") as MeshInstance3D).visible


# ---------------------------------------------------------------- helpers --

func _pull(seconds: float, feet: Vector3) -> void:
	# One RESONANCE PULL step with the ACTIVE share `seconds` of this step
	# (glands first, then Cures; both bounded pools, no random numbers).
	var step := minf(seconds, ResonanceGlandModel.PULL_MAX_STEP)
	pull_steps += 1
	_pull_live = true
	model.pull(area, feet, ResonanceGlandModel.BUFF_RADIUS, step, bounds)
	if is_instance_valid(cures):
		cures.advance_resonance_pull(step, feet, ResonanceGlandModel.BUFF_RADIUS)


func _land_if_live() -> void:
	# The buff is not active after this step's tick: land what still flies.
	if _pull_live:
		land_flights()


func _sync_tint() -> void:
	# The player's subtle resonance tint follows the buff (lowest priority
	# under dash, infection and Soul Harvest; see player.gd STATUS VISUALS).
	var active := is_active()
	if active == _tint_active:
		return
	_tint_active = active
	tint_changes += 1
	if is_instance_valid(player) and player.has_method("set_resonance_visual"):
		player.set_resonance_visual(active)


func _ground_y() -> float:
	if areas != null and areas.current != null:
		return areas.current.floor_y
	if is_instance_valid(player) and player.is_inside_tree():
		return player.global_position.y
	return 0.0
