class_name ResonanceGlandController
extends Node

# ---------------------------------------------------------------------------
# ResonanceGlandController: the Resonance Gland of ONE run. A rare world drop
# (an infected organ with a luminous crystal core) that, once walked over,
# widens the Mutation Shard collection radius from 1.75 m to 7.0 m for 30
# active seconds. It attracts ONLY Mutation Shards (it hands a radius to the
# shard model); never Cures, other glands, chests or enemies, and it never
# grants XP itself. Created and wired by the Arena (composed right after the
# MutationShardController); freed with the arena scene, so Restart and Title
# reset it and nothing is ever written to the profile or settings.
#
# OWNS
#   model    ResonanceGlandModel: own seeded RNG stream (derived from the
#            run's loot seed), own spawn cooldown, own ground cap (2, all
#            areas), ground lifetimes (20 s), the buff timer (30 s, refresh)
#   visuals  ONE root ("GlandVisuals") with a fixed pool of MAX_GROUND slots
#            (camera-facing pixel organ, a small flat additive glow pool, the
#            common PixelShadows blot). Shared immutable art (ResonanceGlandArt);
#            no light, Area3D, physics body or tween per gland, and nothing
#            under arena.Pickups (the CureController treats that container
#            as Cure-only).
# USES (not owned): RunFlow, the Player (feet position, resonance tint), the
#   AreaController (area tags, floor height, bounds).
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
#                       proximity pickup (refresh), tint, visuals. Pause,
#                       every modal, travel/fades, SECURED and the result
#                       never call it, so every timer freezes there.
#                       Guarded as a whole step against reentrant calls.
#                       An invalid delta (NaN, INF, negative) rejects the
#                       whole step before anything runs; 0 is a valid step.
#   collection_radius() the radius the Arena hands to shards.advance() in the
#                       SAME frame (a pickup that triggers a shard level-up
#                       in this frame opens the modal after the shard step,
#                       exactly like any collection).
#   set_area_context()  start and every completed travel: only glands of the
#                       current area are drawn and collectable.
#   cancel_for_result() RESULT: the ledger closes (no drop, pickup or timer),
#                       the tint is removed.
#   grant_reward_buff() REWARD GRANT (Oasis pool: Resonant Water): the SAME
#                       buff (model, radius, HUD line, tint, freeze, expiry),
#                       refreshed to 30 s, from an intentional modal reward.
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
var model: ResonanceGlandModel
var area: StringName = &""
var bounds := Rect2()

var _closed := false
var _advancing := false
var _refresh_queued := false
var _tint_active := false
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


func setup(run_flow: RunFlow, actor: Node3D, area_controller: AreaController, loot_seed: int) -> void:
	flow = run_flow
	player = actor
	areas = area_controller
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
	var ticked: Dictionary = model.advance(delta)
	if bool(ticked.buff_expired) or not (ticked.expired as Array).is_empty():
		notify = true
	if is_instance_valid(player) and player.is_inside_tree():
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
	# RESULT: nothing is dropped, collected or timed after the outcome.
	_closed = true
	model.close()
	_sync_tint()


# ------------------------------------------------------------------- areas --

func set_area_context(current_id: StringName, area_bounds: Rect2) -> void:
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
	# Bounded: MAX_GROUND slots. Only glands of the CURRENT area are drawn;
	# the animation phase comes from each gland's own age, so it freezes with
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
