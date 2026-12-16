class_name TimedEventController
extends Node

# ---------------------------------------------------------------------------
# TimedEventController: the ONE owner of the authored Timed Survival timeline
# (RunModePolicy.timed_events). Composed by the Arena under "Controllers" in
# Timed Survival only (Endless composes nothing here and stays unchanged).
#
# OWNS
#   model      TimedEventModel: event phases, obelisk hold, guardian ledger
#   nodes      one ring marker and one obelisk marker (built once, reused)
#   pressure   SpawnDirector.set_timeline_pressure(hold, income_scale)
#   HUD data   banner/objective lines, obelisk charge bar and edge arrow,
#              and the SECURED finale panel (chest + finish prompts)
# USES (not owned): RunFlow, RunState, the Player, Camera, SpawnDirector (the
#   ONE instancing path, the live cap, make_room_for_special), BossDirector
#   (finale state), RewardChestController (request_chest only), the HUD.
#
# TIME AND FREEZE
# advance() is called by Arena.advance_frame on PLAYING frames only (after the
# BossDirector, before the SpawnDirector), so pause, every modal, travel and
# the result freeze warnings, emissions, the hold and the waves. Internal
# timers credit at most MAX_STEP per frame (a hitch or a closed modal never
# completes a warning, a batch train or the 12 s hold in one frame). At most
# ONE timeline event starts per frame (TimedEventModel.next_start).
#
# RUNNER RING (event 1)
#   WARNING   ring_warning_seconds: cue + banner + a ground ring centred on the
#             player (it follows the player), ordinary arrivals HELD
#   ACTIVE    the centre freezes where the player stands; ring_count slots on
#             ring_radius are emitted in batches (<= ring_batch_size per
#             frame, one batch per ring_batch_interval). A slot is SKIPPED
#             (never moved onto the player) when it is outside the area, inside
#             a world obstacle, within RING_ENEMY_CLEARANCE of a live enemy,
#             closer than RING_MIN_PLAYER_DISTANCE to the player, or the live
#             cap is full. Runners are unscaled (1 HP), not elite, base XP,
#             ordinary actors otherwise (they count toward the 240 cap and may
#             be cleaned up like any ordinary enemy). Arrivals stay held for
#             ring_hold_after_seconds after the last batch, then resume (the
#             director's bank was discarded, so no burst follows).
# CURSED OBELISK (event 2, optional)
#   WARNING   bounded placement search (OBELISK_SAMPLES per frame) for a
#             grounded, obstacle-free circle obelisk_distance metres away
#             The circle (obelisk_radius, 4.5 m, the ONE authoritative value)
#             must be grounded and free of world obstacles over its WHOLE
#             disc: one cylinder query of exactly that radius (_grounded_circle).
#   ACTIVE    standing inside (horizontal distance <= obelisk_radius,
#             ObeliskZoneField.contains_flat) charges
#             TimedEventModel.advance_hold; leaving
#             resets it. Completion summons the guardian cohort: one guardian
#             per frame, each after make_room_for_special() (a reserved slot
#             even at 240 live), protected (is_event_protected), elite, fair
#             point >= GUARDIAN_MIN_PLAYER_DISTANCE away. Only the Arena's
#             ACCEPTED kill pipeline (on_kill_accepted) defeats a slot; a
#             guardian leaving without it is a loss that is refilled at most
#             obelisk_replacements times, else the cohort is abandoned. A
#             cleared cohort reserves ONE chest (1 bonus level + 1 Cure) via
#             RewardChestController.request_chest (key "timed_obelisk").
#   The finale closes an uncompleted obelisk; a summoned cohort keeps going.
#   OBELISK ZONE (scripts/timed/obelisk_zone_field.gd): `zone`, created here
#             and bound to every enemy by the SpawnDirector. _sync_zone()
#             activates it with EXACTLY the marker's visibility (ACTIVE
#             phase, placed centre, no cohort, not closed); while it is
#             active, the flow is PLAYING and the player stands inside,
#             enemies outside the circle chase at 70 %. Hold completion,
#             finale, victory/result and teardown deactivate it at once; it
#             is never reopened or extended.
# VULTURE WAVE (event 3)
#   WARNING   vulture_warning_seconds: cue + banner
#   ACTIVE    vulture_wave_seconds: subwaves every vulture_subwave_interval,
#             one bird per frame through the ordinary marker placement, never
#             above vulture_max_alive live Vultures (ordinary ones included);
#             ordinary income x vulture_income_scale. The Vulture's own
#             telegraphs and the run's SpecialistAttackBudget (unchanged)
#             bound concurrent dives.
# FINALE AND VICTORY
#   finale reached (time >= finale or a boss warning) -> pending events are
#   MISSED, the ring/wave stop producing, pressure is released (the boss
#   director's own pressure takes over). close_for_victory() (secured finale)
#   and cancel_for_result() close everything: no spawn, no reward, no HUD.
#   SECURED PANEL: advance_secured(delta, chest_state) draws the finish
#   prompts and reports a completed finish hold (FINISH_HOLD_SECONDS of the
#   `dash` action, which has no other meaning there: combat is disabled).
#
# LIST TIMELINE (TimedEventSchedule.is_list(), Survive 15
# Min). The same three event behaviours, now addressed by the CURRENT event of
# each kind (ring_id / obelisk_id / vulture_id; the legacy ids by default, so
# Survive 5 Min is unchanged) plus an ANNOUNCE kind (the 14:30 finale
# notice naming BossDirector.get_finale_display_name(): the Pursuer, or the
# regular finale boss; toast + side line until the finale, no combat).
# List-only rules:
#   start      TimedEventModel.next_start(elapsed, context): boss_busy (any
#              boss event), resume_at (boss end + after_boss_delay_seconds),
#              next_boss (BossDirector.next_boss_time: the guard window) and
#              kind_busy (an earlier event of that kind still running).
#   finale     only the REQUIRED finale (BossDirector.is_finale_event_active:
#              the planned finale) or the finale time ends the timeline; a midboss
#              never switches it off.
#   ring       starts only after a FULL SpawnDirector reservation of its
#              Runners (owner RING_OWNER, all or nothing, never evicting),
#              waiting at most ring_reserve_wait_seconds, else MISSED with a
#              visible notice; every Runner consumes one reserved slot, a
#              skipped (unfair) slot shrinks the reservation, the rest is
#              released after emission/finale/result. Same 11 m geometry.
#   obelisk    each obelisk gets a fresh hold/cohort ledger and its OWN
#              reward key (entry.reward_key); an unresolved circle sinks at
#              its close_seconds or when a boss event starts. A live cohort
#              holds every NEW boss start (holds_boss_start ->
#              BossDirector.set_start_hold, owner BOSS_HOLD_OWNER).
#   notices    list-mode misses are shown once (_show_missed).
# DEATH MARCH (DEATH_MARCH entries; the Necropolis timelines only). A
# timeline that lists one builds ONE DeathMarchController
# (scripts/timed/death_march_controller.gd, `death_march`, its own seeded
# stream); every other timeline builds none. Start: like the ring, only
# after a FULL formation plan and reservation (prepare), waiting at most
# ring_reserve_wait_seconds, else MISSED with a visible notice. WARNING ->
# ACTIVE when the ranks arrive, DONE when the last marcher is gone. Ordinary
# arrivals are held throughout. A boss event, the finale, the victory or the
# result cancel it at once (every marcher retires without a death); it never
# holds a boss start.
# ---------------------------------------------------------------------------

signal changed

const MAX_STEP := 0.25
const RING_SOUND := RingTelegraph.RING_SOUND
const OBELISK_SOUND := &"insight_reveal"
const SUMMON_SOUND := &"tank_roar"
const VULTURE_SOUND := &"vulture_screech"
const RING_COLOR := RingTelegraph.RING_COLOR
const OBELISK_COLOR := Color(0.66, 0.4, 1.0)
const RING_MIN_PLAYER_DISTANCE := 6.0
const RING_ENEMY_CLEARANCE := 0.9
const RING_PROBE_RADIUS := 0.4
const WALL_MARGIN := 1.5
const OBELISK_SAMPLES := 8
const OBELISK_MIN_PLAYER_DISTANCE := 7.0
const GUARDIAN_RING_RADIUS := 9.0
const GUARDIAN_MIN_PLAYER_DISTANCE := 6.0
const GUARDIAN_SAMPLES := 8
const GUARDIAN_PROBE_RADIUS := 0.8
# Obelisk circle clearance: a cylinder of the circle's radius, lifted off the
# floor like the sphere probes, tall enough for every scenery collider
# (cactus colliders are about 2 m tall).
const CIRCLE_PROBE_LIFT := 0.3
const CIRCLE_PROBE_HEIGHT := 2.2
const WORLD_MASK := 1
const MAX_FLOOR_STEP := 0.6
const GOLDEN_ANGLE := 2.399963
const FINISH_HOLD_SECONDS := 1.0
const FINISH_ACTION := &"dash"
# Chest states handed to advance_secured() by the Arena.
const CHEST_NONE := 0
const CHEST_PENDING := 1
const CHEST_READY := 2
const CHEST_OPENED := 3
const CHEST_KEY := "timed_obelisk"
const CHEST_SOURCE := &"timed_obelisk"
# LIST TIMELINE owners.
const RING_OWNER := &"timed_ring"
const BOSS_HOLD_OWNER := &"timed_cohort"
const ANNOUNCE_SOUND := &"boss_warning"
const DeathMarchScript := preload("res://scripts/timed/death_march_controller.gd")

var flow: RunFlow
var run_state: RunState
var player: Node3D
var camera: Camera3D
var director: SpawnDirector
var bosses: Node
var enemies: Node3D
var hud: Control
var reward_chests: RewardChestController
var model: TimedEventModel
var bounds := Rect2()
var rng := RandomNumberGenerator.new()

# Runner ring.
var ring_center := Vector3.ZERO
var ring_warning_left: float = 0.0
var ring_emitting := false
var ring_next_slot: int = 0
var ring_batch_timer: float = 0.0
var ring_hold_left: float = 0.0
var ring_objective_left: float = 0.0
var ring_start_angle: float = 0.0
# Obelisk.
var obelisk_center: Variant = null
var obelisk_inside := false
var obelisk_attempts: int = 0
var guardian_wait: float = 0.0
var guardian_angle: float = 0.0
var last_guardian_point := Vector3.ZERO
var obelisk_chest_id: int = 0
# The run-owned pursuit context of the circle (see OBELISK ZONE).
var zone: ObeliskZoneField
# Vulture wave.
var vulture_warning_left: float = 0.0
var vulture_wave_left: float = 0.0
var vulture_subwave: int = 0
var vulture_subwave_timer: float = 0.0
var vulture_pending: int = 0
# LIST TIMELINE: the CURRENT event of each kind (legacy ids by default).
var ring_id: StringName = TimedEventModel.EVENT_RING
var obelisk_id: StringName = TimedEventModel.EVENT_OBELISK
var vulture_id: StringName = TimedEventModel.EVENT_VULTURES
var announce_id: StringName = &""
# DEATH MARCH: the controller (null unless the timeline lists a march) and
# the CURRENT march event.
var death_march: DeathMarchScript = null
var march_id: StringName = &""
var ring_reserved := false
var ring_reserve_wait: float = 0.0
var _reserve_wait_id: StringName = &""
var _boss_busy_last := false
var _boss_free_at: float = -1.0
var obelisk_chest_ids: Array[int] = []
var skip_notices: int = 0
var ring_reservations: int = 0
var deferred_starts: int = 0
# Finale / secured.
var finale_reached := false
var finish_hold: float = 0.0
var _closed := false
var _elapsed: float = 0.0

# Diagnostics (validation and the debug inspector; never read by gameplay).
var ring_spawned: int = 0
var ring_skipped: int = 0
var ring_batches: int = 0
var ring_max_batch: int = 0
var ring_ids: Dictionary = {}
var guardians_spawned: int = 0
var guardian_spawn_failures: int = 0
var vultures_spawned: int = 0
var vultures_skipped: int = 0
var vulture_max_alive_seen: int = 0
var obelisk_samples: int = 0
var finish_requests: int = 0
var spawned_per_frame_max: int = 0

var _ring_marker: Node3D
var _ring_material: StandardMaterial3D
var _obelisk_marker: Node3D
var _obelisk_ring_material: StandardMaterial3D
var _obelisk_disc: MeshInstance3D
var _probe: PhysicsShapeQueryParameters3D
var _circle_probe: PhysicsShapeQueryParameters3D
var _ray: PhysicsRayQueryParameters3D
var _frame_spawns: int = 0


func setup(run_flow: RunFlow, state: RunState, actor: Node3D, view: Camera3D, spawn_director: SpawnDirector,
		boss_director: Node, enemy_root: Node3D, run_hud: Control, chests: RewardChestController,
		schedule: TimedEventSchedule, finale_seconds: float, seed_value: int = 0) -> void:
	flow = run_flow
	run_state = state
	player = actor
	camera = view
	director = spawn_director
	bosses = boss_director
	enemies = enemy_root
	hud = run_hud
	reward_chests = chests
	model = TimedEventModel.new(schedule, finale_seconds)
	if seed_value != 0:
		rng.seed = seed_value * 6151 + 29
	else:
		rng.randomize()
	_probe = PhysicsShapeQueryParameters3D.new()
	var sphere := SphereShape3D.new()
	sphere.radius = RING_PROBE_RADIUS
	_probe.shape = sphere
	_probe.collision_mask = WORLD_MASK
	_circle_probe = PhysicsShapeQueryParameters3D.new()
	var cylinder := CylinderShape3D.new()
	cylinder.radius = model.schedule.obelisk_radius
	cylinder.height = CIRCLE_PROBE_HEIGHT
	_circle_probe.shape = cylinder
	_circle_probe.collision_mask = WORLD_MASK
	_ray = PhysicsRayQueryParameters3D.new()
	_ray.collision_mask = WORLD_MASK
	# OBELISK ZONE: one inert context for the whole run, bound to every enemy
	# the director spawns from now on (no enemy exists before setup).
	zone = ObeliskZoneField.new(flow, player, model.schedule.obelisk_radius)
	if director != null:
		director.set_pursuit_field(zone)
	_build_markers()
	# DEATH MARCH: only a timeline that lists one (its own stream).
	for event in model.events:
		if int(event.kind) == TimedEventEntry.Kind.DEATH_MARCH:
			death_march = DeathMarchScript.new()
			death_march.name = "DeathMarch"
			add_child(death_march)
			death_march.setup(director, player, model.schedule, func() -> float: return _elapsed, seed_value)
			break


func set_area_context(area_bounds: Rect2, area_blocked: Array = []) -> void:
	bounds = area_bounds
	if death_march != null:
		death_march.set_area_context(area_bounds, area_blocked)


func _exit_tree() -> void:
	# Teardown (Restart/Title): late tree_exiting callbacks of guardians that
	# leave with the scene must never count as losses or refill anything.
	# The obelisk zone never slows anything again (enemies keep factor 1.0).
	_closed = true
	if zone != null:
		zone.dispose()


# ------------------------------------------------------------------ advance --

func advance(delta: float, elapsed: float) -> void:
	# One PLAYING frame (see TIME AND FREEZE).
	if _closed or flow == null or not flow.is_playing() or not is_finite(delta) or delta < 0.0:
		return
	_elapsed = elapsed
	_frame_spawns = 0
	var step := minf(delta, MAX_STEP)
	if not finale_reached and (elapsed + TimedEventModel.TIME_EPSILON >= model.finale_time \
			or _finale_event_active()):
		_on_finale_reached()
	if not finale_reached:
		if model.list_mode:
			_advance_list_start(step, elapsed)
		else:
			var id := model.next_start(elapsed)
			if id != &"":
				_start(id, elapsed)
	_advance_ring(step)
	_advance_obelisk(step, elapsed)
	_advance_vultures(step, elapsed)
	_advance_march(step)
	_apply_pressure()
	_update_markers()
	_show_missed()
	spawned_per_frame_max = maxi(spawned_per_frame_max, _frame_spawns)
	refresh_hud()


func _finale_event_active() -> bool:
	# The REQUIRED finale (any event for an unplanned schedule, exactly as
	# before; only the planned finale for a Survive 15 Min schedule).
	if bosses == null:
		return false
	if bosses.has_method(&"is_finale_event_active"):
		return bool(bosses.call(&"is_finale_event_active"))
	return bool(bosses.is_event_active())


func _advance_list_start(step: float, elapsed: float) -> void:
	# See LIST TIMELINE (start). At most ONE start per frame.
	var busy := bosses != null and bool(bosses.is_event_active())
	if _boss_busy_last and not busy:
		_boss_free_at = elapsed
	_boss_busy_last = busy
	var resume_at := _boss_free_at + model.schedule.after_boss_delay_seconds if _boss_free_at >= 0.0 else 0.0
	var next_boss := INF
	if bosses != null and bosses.has_method(&"next_boss_time"):
		next_boss = float(bosses.call(&"next_boss_time", elapsed))
	var context := {"boss_busy": busy, "resume_at": resume_at, "next_boss": next_boss, "kind_busy": _kinds_busy()}
	var id := model.next_start(elapsed, context)
	if id == &"":
		_reserve_wait_id = &""
		ring_reserve_wait = 0.0
		return
	if model.kind_of(id) == TimedEventEntry.Kind.RING:
		if _reserve_wait_id != id:
			_reserve_wait_id = id
			ring_reserve_wait = 0.0
		if not director.reserve_slots(RING_OWNER, _ring_count_for(id)):
			# Bounded wait for a FULL reservation, then a visible skip.
			ring_reserve_wait += step
			if ring_reserve_wait >= model.schedule.ring_reserve_wait_seconds:
				model.mark_missed(id, TimedEventModel.MISS_NO_ROOM)
				_reserve_wait_id = &""
				ring_reserve_wait = 0.0
			return
		ring_reserved = true
		ring_reservations += 1
		_reserve_wait_id = &""
		ring_reserve_wait = 0.0
	elif model.kind_of(id) == TimedEventEntry.Kind.DEATH_MARCH:
		if _reserve_wait_id != id:
			_reserve_wait_id = id
			ring_reserve_wait = 0.0
		if death_march == null or not death_march.prepare(id, step):
			# The same bounded wait as the ring (formation and slots), then a
			# visible skip; nothing is left reserved.
			ring_reserve_wait += step
			if ring_reserve_wait >= model.schedule.ring_reserve_wait_seconds:
				if death_march != null:
					death_march.cancel(&"no_room")
				model.mark_missed(id, TimedEventModel.MISS_NO_ROOM)
				_reserve_wait_id = &""
				ring_reserve_wait = 0.0
			return
		_reserve_wait_id = &""
		ring_reserve_wait = 0.0
	var event_deferred := false
	for event in model.events:
		if StringName(event.id) == id:
			event_deferred = bool(event.deferred)
	if event_deferred:
		deferred_starts += 1
	_start(id, elapsed)


func _kinds_busy() -> Dictionary:
	# Kinds with an event in WARNING/ACTIVE (one event per kind at a time).
	var busy := {}
	for event in model.events:
		var phase := int(event.phase)
		if phase == TimedEventModel.Phase.WARNING or phase == TimedEventModel.Phase.ACTIVE:
			busy[int(event.kind)] = true
	return busy


func holds_boss_start() -> bool:
	# See LIST TIMELINE (obelisk): a live guardian cohort holds NEW boss starts.
	return not _closed and model != null and model.list_mode and model.schedule.boss_hold_for_cohort \
		and model.is_cohort_live()


func _entry(id: StringName) -> TimedEventEntry:
	return model.schedule.entry_for(id) if model.list_mode else null


func _ring_count_for(id: StringName) -> int:
	var entry := _entry(id)
	return entry.ring_count if entry != null and entry.ring_count > 0 else model.schedule.ring_count


func _vulture_subwaves() -> int:
	var entry := _entry(vulture_id)
	return entry.vulture_subwaves if entry != null and entry.vulture_subwaves > 0 else model.schedule.vulture_subwaves


func _vulture_per_subwave() -> int:
	var entry := _entry(vulture_id)
	return entry.vulture_per_subwave if entry != null and entry.vulture_per_subwave > 0 \
		else model.schedule.vulture_per_subwave


func _vulture_max_alive() -> int:
	var entry := _entry(vulture_id)
	return entry.vulture_max_alive if entry != null and entry.vulture_max_alive > 0 else model.schedule.vulture_max_alive


func _obelisk_reward_key() -> String:
	var entry := _entry(obelisk_id)
	return entry.reward_key if entry != null and not entry.reward_key.is_empty() else CHEST_KEY


func _start(id: StringName, elapsed: float) -> void:
	if not model.mark_started(id, elapsed):
		return
	match model.kind_of(id):
		TimedEventEntry.Kind.RING:
			ring_id = id
			ring_warning_left = model.schedule.ring_warning_seconds
			ring_center = player.global_position
			GameAudio.play_sfx(RING_SOUND)
		TimedEventEntry.Kind.OBELISK:
			obelisk_id = id
			if model.list_mode:
				model.reset_obelisk()
			obelisk_center = null
			obelisk_attempts = 0
		TimedEventEntry.Kind.VULTURES:
			vulture_id = id
			vulture_warning_left = model.schedule.vulture_warning_seconds
			GameAudio.play_sfx(VULTURE_SOUND)
		TimedEventEntry.Kind.ANNOUNCE:
			# The finale announcement (no combat): ACTIVE until the finale.
			announce_id = id
			model.set_phase(id, TimedEventModel.Phase.ACTIVE)
			GameAudio.play_sfx(ANNOUNCE_SOUND)
			hud.show_toast(LocText.msg("{boss} is coming for you at {time}.", _announce_params()))
		TimedEventEntry.Kind.DEATH_MARCH:
			march_id = id
			if death_march == null or not death_march.begin(id):
				model.set_phase(id, TimedEventModel.Phase.DONE)
	changed.emit()


func _announce_params() -> Dictionary:
	# The planned finale's boss (the Pursuer, or the regular finale boss).
	var name_text := "BOSS"
	if bosses != null and bosses.has_method(&"get_finale_display_name"):
		name_text = String(bosses.call(&"get_finale_display_name"))
	elif bosses != null and bosses.has_method(&"get_hunter_display_name"):
		name_text = String(bosses.call(&"get_hunter_display_name"))
	return {"boss": LocText.msg(name_text), "time": RunSession.format_time(roundi(model.finale_time))}


func _show_missed() -> void:
	# LIST TIMELINE notices: one toast per skipped event (never for the finale
	# closing the timeline, never for the announcement).
	for id in model.drain_missed():
		var kind := model.kind_of(id)
		if kind == TimedEventEntry.Kind.ANNOUNCE:
			continue
		skip_notices += 1
		if kind == TimedEventEntry.Kind.RING and model.reason_of(id) == TimedEventModel.MISS_NO_ROOM:
			hud.show_toast(LocText.msg("The Runner ring could not form safely. It was skipped."))
		elif kind == TimedEventEntry.Kind.DEATH_MARCH and model.reason_of(id) == TimedEventModel.MISS_NO_ROOM:
			hud.show_toast(LocText.msg("The Death March could not form safely. It was skipped."))
		else:
			hud.show_toast(LocText.msg("A timed event was skipped to keep the boss fight fair."))


func _release_ring_reservation() -> void:
	if ring_reserved and director != null:
		director.release_slots(RING_OWNER)
	ring_reserved = false


func _on_finale_reached() -> void:
	# See FINALE AND VICTORY: a bounded, truthful hand-over to the boss.
	finale_reached = true
	model.close_pending()
	for id in model.event_ids():
		var phase := model.phase_of(id)
		if phase != TimedEventModel.Phase.WARNING and phase != TimedEventModel.Phase.ACTIVE:
			continue
		match model.kind_of(id):
			TimedEventEntry.Kind.RING:
				if phase == TimedEventModel.Phase.WARNING:
					model.set_phase(id, TimedEventModel.Phase.DONE)
			TimedEventEntry.Kind.VULTURES:
				model.set_phase(id, TimedEventModel.Phase.DONE)
				vulture_pending = 0
			TimedEventEntry.Kind.OBELISK:
				if model.cohort_state == TimedEventModel.Cohort.NONE:
					model.set_phase(id, TimedEventModel.Phase.DONE)
					if obelisk_center is Vector3:
						hud.show_toast(LocText.msg("The Cursed Obelisk sinks into the sand."))
					obelisk_center = null
			TimedEventEntry.Kind.ANNOUNCE:
				model.set_phase(id, TimedEventModel.Phase.DONE)
			TimedEventEntry.Kind.DEATH_MARCH:
				model.set_phase(id, TimedEventModel.Phase.DONE)
	if death_march != null:
		death_march.cancel(&"finale")
	ring_hold_left = 0.0
	ring_emitting = false
	_release_ring_reservation()
	changed.emit()


func _apply_pressure() -> void:
	var hold := model.phase_of(ring_id) == TimedEventModel.Phase.WARNING or ring_emitting \
		or ring_hold_left > 0.0 or (death_march != null and death_march.holds_arrivals())
	var scale := 1.0
	if model.phase_of(vulture_id) == TimedEventModel.Phase.ACTIVE:
		scale = model.schedule.vulture_income_scale
	if finale_reached:
		hold = false
		scale = 1.0
	director.set_timeline_pressure(hold, scale)


# -------------------------------------------------------------- runner ring --

func _advance_ring(step: float) -> void:
	var phase := model.phase_of(ring_id)
	if phase == TimedEventModel.Phase.WARNING:
		ring_center = player.global_position
		ring_warning_left = maxf(0.0, ring_warning_left - step)
		if ring_warning_left <= 0.0:
			model.set_phase(ring_id, TimedEventModel.Phase.ACTIVE)
			ring_center = player.global_position
			ring_start_angle = rng.randf() * TAU
			ring_emitting = true
			ring_next_slot = 0
			ring_batch_timer = 0.0
		return
	if phase != TimedEventModel.Phase.ACTIVE:
		return
	if ring_emitting:
		ring_batch_timer -= step
		if ring_batch_timer <= 0.0:
			_emit_ring_batch()
			ring_batch_timer = model.schedule.ring_batch_interval
		if ring_next_slot >= _ring_count_for(ring_id):
			ring_emitting = false
			ring_hold_left = model.schedule.ring_hold_after_seconds
			ring_objective_left = model.schedule.ring_objective_seconds
			# LIST TIMELINE: every unconsumed reserved slot is released now.
			_release_ring_reservation()
		return
	ring_hold_left = maxf(0.0, ring_hold_left - step)
	ring_objective_left = maxf(0.0, ring_objective_left - step)
	if ring_hold_left <= 0.0 and ring_objective_left <= 0.0:
		model.set_phase(ring_id, TimedEventModel.Phase.DONE)
		changed.emit()


func _emit_ring_batch() -> void:
	var schedule := model.schedule
	var definition := schedule.ring_enemy
	var emitted := 0
	var count := _ring_count_for(ring_id)
	var end := mini(ring_next_slot + schedule.ring_batch_size, count)
	while ring_next_slot < end:
		var slot := ring_next_slot
		ring_next_slot += 1
		var angle := ring_start_angle + TAU * float(slot) / float(count)
		var point := Vector3(ring_center.x + cos(angle) * schedule.ring_radius, player.global_position.y,
			ring_center.z + sin(angle) * schedule.ring_radius)
		if definition == null or not is_fair_ring_point(point):
			ring_skipped += 1
			_shrink_ring_reservation()
			continue
		var modifiers := {"health_multiplier": 1.0, "elite": false, "xp_reward": -1}
		if ring_reserved and director.reserved_slots(RING_OWNER) > 0:
			modifiers["reservation"] = RING_OWNER
		var enemy := director.spawn_definition(definition, modifiers, point)
		if enemy == null:
			ring_skipped += 1
			_shrink_ring_reservation()
			continue
		ring_ids[enemy.get_instance_id()] = true
		ring_spawned += 1
		emitted += 1
		_frame_spawns += 1
	ring_batches += 1
	ring_max_batch = maxi(ring_max_batch, emitted)


func _shrink_ring_reservation() -> void:
	# A dropped ring slot gives its reserved place back at once (never grows).
	if ring_reserved and director != null:
		director.limit_reservation(RING_OWNER, director.reserved_slots(RING_OWNER) - 1)


func is_fair_ring_point(point: Vector3) -> bool:
	# See RUNNER RING: inside the area, far from the player, not inside a world
	# obstacle and not overlapping a live enemy.
	if AreaBounds.is_bounded(bounds) and not AreaBounds.contains(bounds, point, WALL_MARGIN):
		return false
	if _flat(point, player.global_position) < RING_MIN_PLAYER_DISTANCE:
		return false
	var clearance := RING_ENEMY_CLEARANCE * RING_ENEMY_CLEARANCE
	for enemy in enemies.get_children():
		var other := enemy as Node3D
		if other == null or bool(other.get("is_dead")):
			continue
		var dx := other.global_position.x - point.x
		var dz := other.global_position.z - point.z
		if dx * dx + dz * dz < clearance:
			return false
	return _body_clear(point, RING_PROBE_RADIUS)


# ------------------------------------------------------------------ obelisk --

func _advance_obelisk(step: float, elapsed: float) -> void:
	var phase := model.phase_of(obelisk_id)
	if model.list_mode and (phase == TimedEventModel.Phase.WARNING or phase == TimedEventModel.Phase.ACTIVE) \
			and model.cohort_state == TimedEventModel.Cohort.NONE:
		# LIST TIMELINE: an UNRESOLVED circle sinks at its close time or when a
		# boss event starts (no cohort may begin beside a boss).
		var close := model.close_time_of(obelisk_id)
		var boss_busy := bosses != null and bool(bosses.is_event_active())
		if boss_busy or (close >= 0.0 and elapsed + TimedEventModel.TIME_EPSILON >= close):
			model.set_phase(obelisk_id, TimedEventModel.Phase.DONE)
			if obelisk_center is Vector3:
				hud.show_toast(LocText.msg("The Cursed Obelisk sinks into the sand."))
			obelisk_center = null
			obelisk_inside = false
			changed.emit()
			return
	if phase == TimedEventModel.Phase.WARNING:
		var found: Variant = _search_obelisk_point()
		if found is Vector3:
			obelisk_center = found
			model.set_phase(obelisk_id, TimedEventModel.Phase.ACTIVE)
			GameAudio.play_sfx(OBELISK_SOUND)
			hud.show_toast(LocText.msg("A Cursed Obelisk rises. Hold its circle for {seconds} s to summon its guardians.",
				{"seconds": roundi(model.schedule.obelisk_hold_seconds)}))
			changed.emit()
		return
	if phase != TimedEventModel.Phase.ACTIVE:
		return
	match model.cohort_state:
		TimedEventModel.Cohort.NONE:
			_advance_hold(step)
		TimedEventModel.Cohort.SUMMONING:
			_summon_guardian(step, elapsed)
		TimedEventModel.Cohort.CLEARED, TimedEventModel.Cohort.FAILED:
			model.set_phase(obelisk_id, TimedEventModel.Phase.DONE)
			obelisk_center = null
			changed.emit()


func _advance_hold(step: float) -> void:
	if not (obelisk_center is Vector3):
		return
	var was_charging := model.hold_charge > 0.0
	# The same horizontal, boundary-inclusive test as the zone's slow.
	obelisk_inside = ObeliskZoneField.contains_flat(player.global_position, obelisk_center, model.schedule.obelisk_radius)
	if model.advance_hold(obelisk_inside, step):
		if model.begin_cohort(model.schedule.elite_count()):
			guardian_wait = 0.0
			guardian_angle = rng.randf() * TAU
			GameAudio.play_sfx(SUMMON_SOUND)
			hud.show_toast(LocText.msg("Guardians summoned! Defeat all {count} for a reward chest.",
				{"count": model.cohort_size}))
		else:
			model.set_phase(obelisk_id, TimedEventModel.Phase.DONE)
		changed.emit()
	elif was_charging and not obelisk_inside:
		hud.show_toast(LocText.msg("You left the circle. The obelisk's charge was reset."))


func _search_obelisk_point() -> Variant:
	# Bounded: OBELISK_SAMPLES candidates per frame on rings around the player.
	var feet := player.global_position
	var radius := model.schedule.obelisk_radius
	for _sample in range(OBELISK_SAMPLES):
		var index := obelisk_attempts
		obelisk_attempts += 1
		obelisk_samples += 1
		var angle := float(index) * GOLDEN_ANGLE + rng.randf() * 0.3
		var distance := model.schedule.obelisk_distance * (1.0 + 0.25 * float(index % 3))
		var center := Vector3(feet.x + cos(angle) * distance, feet.y, feet.z + sin(angle) * distance)
		if AreaBounds.is_bounded(bounds):
			if not AreaBounds.contains(bounds, center, radius + WALL_MARGIN):
				continue
		if _flat(center, feet) < OBELISK_MIN_PLAYER_DISTANCE:
			continue
		var grounded: Variant = _grounded_circle(center, radius)
		if grounded is Vector3:
			return grounded
	return null


func _summon_guardian(step: float, elapsed: float) -> void:
	# One guardian per frame into the lowest open slot (see CURSED OBELISK).
	var slots := model.open_slots()
	if slots.is_empty():
		return
	var definitions := model.schedule.obelisk_elites
	var slot: int = slots[0]
	var definition: EnemyDefinition = definitions[slot % definitions.size()] if not definitions.is_empty() else null
	var anchor: Vector3 = obelisk_center if obelisk_center is Vector3 else player.global_position
	if _flat(anchor, player.global_position) > 20.0:
		anchor = player.global_position
	var point: Variant = _guardian_point(anchor)
	var enemy: Node3D = null
	if definition != null and point is Vector3 and director.make_room_for_special():
		var budget := director.model
		var health := budget.health_multiplier(elapsed) * budget.rules.elite_health_multiplier \
			* model.schedule.obelisk_health_multiplier
		enemy = director.spawn_definition(definition, {"health_multiplier": health, "elite": true,
			"xp_reward": budget.xp_for(definition.xp_reward, elapsed, true),
			"setup": func(node: Node3D) -> void: node.set("is_event_protected", true)}, point)
	if enemy == null:
		guardian_spawn_failures += 1
		guardian_wait += step
		if guardian_wait >= model.schedule.obelisk_spawn_give_up_seconds:
			model.fail_cohort()
			hud.show_toast(LocText.msg("The guardians vanished into the storm."))
			changed.emit()
		return
	guardian_wait = 0.0
	var id := enemy.get_instance_id()
	model.register_member(slot, id)
	enemy.tree_exiting.connect(_on_guardian_exiting.bind(id), CONNECT_ONE_SHOT)
	guardians_spawned += 1
	_frame_spawns += 1
	changed.emit()


func _guardian_point(anchor: Vector3) -> Variant:
	var feet := player.global_position
	for _sample in range(GUARDIAN_SAMPLES):
		guardian_angle += GOLDEN_ANGLE
		var point := Vector3(anchor.x + cos(guardian_angle) * GUARDIAN_RING_RADIUS, feet.y,
			anchor.z + sin(guardian_angle) * GUARDIAN_RING_RADIUS)
		if _flat(point, feet) < GUARDIAN_MIN_PLAYER_DISTANCE:
			continue
		if AreaBounds.is_bounded(bounds) and not AreaBounds.contains(bounds, point, WALL_MARGIN + 0.5):
			continue
		if _body_clear(point, GUARDIAN_PROBE_RADIUS):
			return point
	return null


func on_kill_accepted(enemy: Node3D) -> void:
	# Called by the Arena's kill pipeline for every ACCEPTED, deduplicated kill.
	if _closed or enemy == null or not is_instance_valid(enemy):
		return
	var id := enemy.get_instance_id()
	ring_ids.erase(id)
	if not model.is_member(id):
		return
	if not model.record_kill(id):
		return
	last_guardian_point = enemy.global_position
	var key := _obelisk_reward_key()
	if model.cohort_state == TimedEventModel.Cohort.CLEARED and model.claim_reward(key if model.list_mode else ""):
		# LIST TIMELINE: each obelisk pays under its OWN key (1 level + 1 Cure;
		# no Insight, never a Cure slot).
		obelisk_chest_id = reward_chests.request_chest({"key": key, "source": CHEST_SOURCE,
			"origin": last_guardian_point,
			"reward": {"levels": 1, "cures": 1, "cure_source": CureEconomyModel.SOURCE_CHALLENGE}})
		if obelisk_chest_id > 0:
			obelisk_chest_ids.append(obelisk_chest_id)
			hud.show_toast(LocText.msg("The guardians fell! A reward chest appeared."))
	elif model.cohort_state == TimedEventModel.Cohort.FIGHTING or model.cohort_state == TimedEventModel.Cohort.SUMMONING:
		hud.show_toast(LocText.msg("Guardian defeated. {count} left.",
			{"count": model.cohort_size - model.defeated_count()}))
	changed.emit()


func _on_guardian_exiting(id: int) -> void:
	# A guardian left the tree. A genuine kill already removed its membership
	# (on_kill_accepted runs in the same synchronous death call); anything else
	# is a LOSS (deletion, cleanup, refused kill).
	if _closed or not is_inside_tree() or not model.is_member(id):
		return
	if not model.record_loss(id):
		hud.show_toast(LocText.msg("The guardians vanished into the storm."))
	changed.emit()


# ------------------------------------------------------------- vulture wave --

func _advance_vultures(step: float, elapsed: float) -> void:
	var phase := model.phase_of(vulture_id)
	if phase == TimedEventModel.Phase.WARNING:
		vulture_warning_left = maxf(0.0, vulture_warning_left - step)
		if vulture_warning_left <= 0.0:
			model.set_phase(vulture_id, TimedEventModel.Phase.ACTIVE)
			vulture_wave_left = model.schedule.vulture_wave_seconds
			vulture_subwave = 0
			vulture_subwave_timer = 0.0
			vulture_pending = 0
		return
	if phase != TimedEventModel.Phase.ACTIVE:
		return
	vulture_subwave_timer -= step
	if vulture_subwave_timer <= 0.0 and vulture_subwave < _vulture_subwaves():
		vulture_subwave += 1
		# A subwave never banks the birds a previous one could not place.
		vulture_pending = _vulture_per_subwave()
		vulture_subwave_timer = model.schedule.vulture_subwave_interval
	if vulture_pending > 0:
		_spawn_vulture(elapsed)
	vulture_wave_left = maxf(0.0, vulture_wave_left - step)
	if vulture_wave_left <= 0.0:
		vulture_pending = 0
		model.set_phase(vulture_id, TimedEventModel.Phase.DONE)
		changed.emit()


func _spawn_vulture(elapsed: float) -> void:
	vulture_pending -= 1
	var definition := model.schedule.vulture_enemy
	var alive := live_vultures()
	vulture_max_alive_seen = maxi(vulture_max_alive_seen, alive)
	if definition == null or alive >= _vulture_max_alive():
		vultures_skipped += 1
		return
	var budget := director.model
	var enemy := director.spawn_definition(definition, {"health_multiplier": budget.health_multiplier(elapsed),
		"elite": false, "xp_reward": budget.xp_for(definition.xp_reward, elapsed, false)})
	if enemy == null:
		vultures_skipped += 1
		return
	vultures_spawned += 1
	_frame_spawns += 1
	vulture_max_alive_seen = maxi(vulture_max_alive_seen, live_vultures())


func _advance_march(step: float) -> void:
	# See DEATH MARCH. A boss event (midboss or finale) cancels a running march.
	if death_march == null or march_id == &"":
		return
	var phase := model.phase_of(march_id)
	if phase != TimedEventModel.Phase.WARNING and phase != TimedEventModel.Phase.ACTIVE:
		return
	if bosses != null and bool(bosses.is_event_active()):
		death_march.cancel(&"boss")
		model.set_phase(march_id, TimedEventModel.Phase.DONE)
		changed.emit()
		return
	death_march.advance(step)
	if death_march.is_marching() and phase == TimedEventModel.Phase.WARNING:
		model.set_phase(march_id, TimedEventModel.Phase.ACTIVE)
		changed.emit()
	elif not death_march.is_running():
		model.set_phase(march_id, TimedEventModel.Phase.DONE)
		changed.emit()


func live_vultures() -> int:
	var definition := model.schedule.vulture_enemy
	if definition == null or director == null:
		return 0
	return int(director.live_by_id.get(definition.id, 0))


# --------------------------------------------------------- victory / result --

func close_for_victory() -> void:
	# The secured finale: nothing of the timeline may spawn, pay or charge.
	_shutdown()


func cancel_for_result() -> void:
	_shutdown()
	hud.update_timed_event(null, [], -1.0)
	hud.update_timed_locator(false, Vector2.ZERO, 0.0)
	hud.update_secured({})


func _shutdown() -> void:
	if _closed:
		return
	_closed = true
	finale_reached = true
	model.close_pending()
	model.cancel_cohort()
	for id in model.event_ids():
		var phase := model.phase_of(id)
		if phase == TimedEventModel.Phase.WARNING or phase == TimedEventModel.Phase.ACTIVE:
			model.set_phase(id, TimedEventModel.Phase.DONE)
	_release_ring_reservation()
	if death_march != null:
		death_march.cancel(&"closed")
	ring_emitting = false
	ring_hold_left = 0.0
	vulture_pending = 0
	obelisk_center = null
	if director != null:
		director.set_timeline_pressure(false, 1.0)
	_update_markers()
	if hud != null:
		hud.update_timed_event(null, [], -1.0)
		hud.update_timed_locator(false, Vector2.ZERO, 0.0)
	changed.emit()


func is_closed() -> bool:
	return _closed


func advance_secured(delta: float, chest_state: int) -> bool:
	# One SECURED frame: the finish hold and the secured panel. Returns true
	# once the hold completed (the Arena then finishes the run). Only reads
	# the `dash` action while the flow is SECURED (never under a modal).
	if flow == null or not flow.is_secured_phase():
		finish_hold = 0.0
		return false
	var step := minf(delta, MAX_STEP) if is_finite(delta) and delta > 0.0 else 0.0
	if GameInput.gameplay_pressed(FINISH_ACTION):
		finish_hold = minf(FINISH_HOLD_SECONDS, finish_hold + step)
	else:
		finish_hold = 0.0
	hud.update_secured({"visible": true, "chest": chest_state,
		"hold": clampf(finish_hold / FINISH_HOLD_SECONDS, 0.0, 1.0)})
	if finish_hold >= FINISH_HOLD_SECONDS:
		finish_requests += 1
		finish_hold = 0.0
		return true
	return false


# ---------------------------------------------------------------------- HUD --

func refresh_hud() -> void:
	if _closed or hud == null:
		return
	var banner: Variant = null
	var lines: Array = []
	var ratio := -1.0
	if model.phase_of(ring_id) == TimedEventModel.Phase.WARNING:
		banner = LocText.msg("RUNNER RING  {seconds}s\nBreak through the circle!", {"seconds": "%.1f" % ring_warning_left})
	elif model.phase_of(ring_id) == TimedEventModel.Phase.ACTIVE:
		lines.append(LocText.msg("Runner ring: break through and keep moving!"))
	if model.phase_of(vulture_id) == TimedEventModel.Phase.WARNING:
		banner = LocText.msg("CARRION FLOCK  {seconds}s\nWatch the marked circles!", {"seconds": "%.1f" % vulture_warning_left})
	elif model.phase_of(vulture_id) == TimedEventModel.Phase.ACTIVE:
		lines.append(LocText.msg("Carrion flock: wave {wave} / {waves}", {"wave": vulture_subwave,
			"waves": _vulture_subwaves()}))
	if announce_id != &"" and model.phase_of(announce_id) == TimedEventModel.Phase.ACTIVE:
		lines.append(LocText.msg("{boss} arrives at {time}", _announce_params()))
	if death_march != null and march_id != &"":
		var march_phase := model.phase_of(march_id)
		if march_phase == TimedEventModel.Phase.WARNING and death_march.is_running():
			banner = _march_banner(death_march.side(), death_march.seconds_left())
		elif march_phase == TimedEventModel.Phase.ACTIVE:
			lines.append(LocText.msg("Death March: stay in the marked lane until it passes!"))
	var locator := false
	var locator_point := Vector2.ZERO
	var distance := 0.0
	if model.phase_of(obelisk_id) == TimedEventModel.Phase.ACTIVE:
		match model.cohort_state:
			TimedEventModel.Cohort.NONE:
				if obelisk_center is Vector3:
					distance = _flat(player.global_position, obelisk_center)
					var total := roundi(model.schedule.obelisk_hold_seconds)
					if obelisk_inside:
						lines.append(LocText.msg("Cursed Obelisk: hold the circle {seconds} / {total} s",
							{"seconds": "%.1f" % model.hold_charge, "total": total}))
					else:
						lines.append(LocText.msg("Cursed Obelisk {distance}m: stand in its circle for {total} s (optional)",
							{"distance": roundi(distance), "total": total}))
					ratio = model.hold_ratio()
					if camera != null and camera.is_inside_tree():
						locator = true
						locator_point = camera.unproject_position((obelisk_center as Vector3) + Vector3.UP)
			TimedEventModel.Cohort.SUMMONING, TimedEventModel.Cohort.FIGHTING:
				lines.append(LocText.msg("Obelisk guardians left: {count}",
					{"count": model.cohort_size - model.defeated_count()}))
	hud.update_timed_event(banner, lines, ratio)
	hud.update_timed_locator(locator, locator_point, distance)


static func _march_banner(which: int, seconds: int) -> Dictionary:
	# The Death March warning names the side it comes from (screen terms).
	var params := {"seconds": seconds}
	match which:
		DeathMarchScript.SIDE_ABOVE:
			return LocText.msg("DEATH MARCH FROM ABOVE  {seconds}s\nStep into the marked lane!", params)
		DeathMarchScript.SIDE_BELOW:
			return LocText.msg("DEATH MARCH FROM BELOW  {seconds}s\nStep into the marked lane!", params)
		DeathMarchScript.SIDE_LEFT:
			return LocText.msg("DEATH MARCH FROM THE LEFT  {seconds}s\nStep into the marked lane!", params)
	return LocText.msg("DEATH MARCH FROM THE RIGHT  {seconds}s\nStep into the marked lane!", params)


# ------------------------------------------------------------------ helpers --

func _body_clear(point: Vector3, radius: float) -> bool:
	# One sphere query on world layer 1 (cacti, walls). Without a physics
	# world the bounds checks alone decide.
	var space := _space()
	if space == null:
		return true
	(_probe.shape as SphereShape3D).radius = radius
	_probe.transform = Transform3D(Basis.IDENTITY, point + Vector3(0.0, radius + 0.3, 0.0))
	return space.intersect_shape(_probe, 1).is_empty()


func _grounded_circle(center: Vector3, radius: float) -> Variant:
	# The obelisk circle: world floor under its centre and no obstacle over
	# the WHOLE disc of `radius` (one ray and one cylinder query per
	# candidate). The former sphere of the same radius only cleared about half
	# the radius at cactus height; the cylinder matches the drawn circle.
	var space := _space()
	if space == null:
		return center
	_ray.from = center + Vector3(0.0, 2.5, 0.0)
	_ray.to = center - Vector3(0.0, 2.5, 0.0)
	var hit := space.intersect_ray(_ray)
	if hit.is_empty():
		return null
	var normal: Vector3 = hit.get("normal", Vector3.ZERO)
	var ground: Vector3 = hit.get("position", center)
	if normal.y < 0.7 or absf(ground.y - center.y) > MAX_FLOOR_STEP:
		return null
	if not is_circle_clear(ground, radius):
		return null
	return ground


func is_circle_clear(ground: Vector3, radius: float) -> bool:
	# One cylinder query (world layer 1) covering the circle of `radius`
	# around `ground`, from CIRCLE_PROBE_LIFT above the floor upwards. Public
	# for validation. Without a physics world nothing blocks.
	var space := _space()
	if space == null:
		return true
	var shape := _circle_probe.shape as CylinderShape3D
	shape.radius = radius
	shape.height = CIRCLE_PROBE_HEIGHT
	_circle_probe.transform = Transform3D(Basis.IDENTITY,
		ground + Vector3(0.0, CIRCLE_PROBE_LIFT + CIRCLE_PROBE_HEIGHT * 0.5, 0.0))
	return space.intersect_shape(_circle_probe, 1).is_empty()


func _space() -> PhysicsDirectSpaceState3D:
	if player == null or not player.is_inside_tree() or player.get_world_3d() == null:
		return null
	return player.get_world_3d().direct_space_state


static func _flat(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()


# -------------------------------------------------------------- presentation --

func _build_markers() -> void:
	_ring_marker = Node3D.new()
	_ring_marker.name = "RunnerRingMarker"
	_ring_marker.top_level = true
	_ring_marker.visible = false
	add_child(_ring_marker)
	_ring_material = _material(Color(RING_COLOR.r, RING_COLOR.g, RING_COLOR.b, 0.85))
	var ring_radius := 11.0
	if model != null:
		ring_radius = model.schedule.ring_radius
	_ring_marker.add_child(_torus(ring_radius, 0.22, _ring_material))
	_obelisk_marker = Node3D.new()
	_obelisk_marker.name = "CursedObeliskMarker"
	_obelisk_marker.top_level = true
	_obelisk_marker.visible = false
	add_child(_obelisk_marker)
	# The visible ring and disc use the authoritative (sanitized) radius.
	var radius := model.schedule.obelisk_radius if model != null else 4.5
	_obelisk_ring_material = _material(Color(OBELISK_COLOR.r, OBELISK_COLOR.g, OBELISK_COLOR.b, 0.9))
	_obelisk_marker.add_child(_torus(radius, 0.18, _obelisk_ring_material))
	_obelisk_disc = MeshInstance3D.new()
	var disc := CylinderMesh.new()
	disc.top_radius = radius
	disc.bottom_radius = radius
	disc.height = 0.02
	disc.radial_segments = 32
	_obelisk_disc.mesh = disc
	_obelisk_disc.material_override = _material(Color(0.35, 0.16, 0.55, 0.45))
	_obelisk_disc.position.y = 0.04
	_obelisk_disc.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_obelisk_marker.add_child(_obelisk_disc)
	var column := MeshInstance3D.new()
	var prism := CylinderMesh.new()
	prism.top_radius = 0.12
	prism.bottom_radius = 0.55
	prism.height = 3.4
	prism.radial_segments = 4
	column.mesh = prism
	column.material_override = _material(Color(0.16, 0.08, 0.22, 0.95))
	column.position.y = 1.7
	column.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_obelisk_marker.add_child(column)


func _update_markers() -> void:
	if _ring_marker == null:
		return
	var ring_phase := model.phase_of(ring_id)
	_ring_marker.visible = not _closed and (ring_phase == TimedEventModel.Phase.WARNING or ring_emitting)
	if _ring_marker.visible:
		_ring_marker.global_position = Vector3(ring_center.x, player.global_position.y, ring_center.z)
		var blink := fmod(ring_warning_left * 4.0, 1.0) < 0.5
		_ring_material.albedo_color.a = 0.95 if blink else 0.4
	var show_obelisk := not _closed and obelisk_center is Vector3 \
		and model.phase_of(obelisk_id) == TimedEventModel.Phase.ACTIVE \
		and model.cohort_state == TimedEventModel.Cohort.NONE
	_obelisk_marker.visible = show_obelisk
	if show_obelisk:
		_obelisk_marker.global_position = obelisk_center
		var grow := lerpf(0.08, 1.0, model.hold_ratio())
		_obelisk_disc.scale = Vector3(grow, 1.0, grow)
		_obelisk_ring_material.albedo_color.a = 0.95 if obelisk_inside else 0.6
	_sync_zone(show_obelisk)


func _sync_zone(shown: bool) -> void:
	# OBELISK ZONE: the pursuit context is active EXACTLY while the circle is
	# shown (the same decision as the marker's visibility, never longer).
	if zone == null:
		return
	if shown and obelisk_center is Vector3:
		zone.set_active(true, obelisk_center)
	else:
		zone.set_active(false)


func is_zone_active() -> bool:
	# Validation helper: the circle is shown and the zone may slow right now.
	return zone != null and zone.is_active()


static func _torus(radius: float, width: float, material: Material) -> MeshInstance3D:
	# Shared with the Endless Runner ring (scripts/presentation/ring_telegraph.gd);
	# identical geometry to the former inline version.
	return RingTelegraph.torus(radius, width, material)


static func _material(color: Color) -> StandardMaterial3D:
	return RingTelegraph.material(color)


func snapshot() -> Dictionary:
	var data := model.snapshot()
	data["closed"] = _closed
	data["finale_reached"] = finale_reached
	data["march_id"] = march_id
	data["death_march"] = death_march.snapshot() if death_march != null else {}
	data["ring_spawned"] = ring_spawned
	data["ring_skipped"] = ring_skipped
	data["ring_batches"] = ring_batches
	data["ring_max_batch"] = ring_max_batch
	data["guardians_spawned"] = guardians_spawned
	data["guardian_spawn_failures"] = guardian_spawn_failures
	data["vultures_spawned"] = vultures_spawned
	data["vultures_skipped"] = vultures_skipped
	data["vulture_max_alive_seen"] = vulture_max_alive_seen
	data["obelisk_chest_id"] = obelisk_chest_id
	data["spawned_per_frame_max"] = spawned_per_frame_max
	data["finish_requests"] = finish_requests
	data["obelisk_zone"] = zone.snapshot() if zone != null else {}
	data["ring_id"] = ring_id
	data["obelisk_id"] = obelisk_id
	data["vulture_id"] = vulture_id
	data["announce_id"] = announce_id
	data["ring_reservations"] = ring_reservations
	data["ring_reserved"] = ring_reserved
	data["obelisk_chest_ids"] = obelisk_chest_ids.duplicate()
	data["skip_notices"] = skip_notices
	data["deferred_starts"] = deferred_starts
	return data
