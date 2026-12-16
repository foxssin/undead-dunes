class_name RunnerRingEncounter
extends RunEncounter

# ---------------------------------------------------------------------------
# RunnerRingEncounter: the RECURRING Runner ring of Endless on the first
# map's surface (node Encounters/RunnerRing in scenes/run/arena.tscn,
# area_id = surface, map_id = desert_dunes, data/encounters/runner_ring.tres).
# Timed Survival binds no authored encounter, so its own fixed 1:30 ring
# (TimedEventController) is untouched; the Cistern and every other area or
# map are excluded by area_id / map_id. The Arena never names this node: it
# only advances it, combines its generic blocker answers and forwards the
# result.
#
# OWNERSHIP (per run; Restart/Title free the node with the arena)
#   schedule   RunnerRingSchedule: eligible clock, ONE seeded roll per
#              opportunity, the single pending attempt, frozen count, end and
#              cooldown (pure model; see its header)
#   layout     RunnerRingLayout: frozen centre, gap, radius and slots
#              (bounded SiteProbe queries; see its header)
#   streams    two RandomNumberGenerators of its own, derived from the run's
#              area seed with distinct salts: the schedule rolls, and the
#              layout (gap start angle). No other stream (loot/Cure, gland,
#              upgrade, Oasis, caravan existence, the director's enemy
#              sequence) is read or advanced by the schedule or the layout.
#   ledger     `live`: instance id -> WeakRef of the Runners THIS ring
#              actually created. Nothing else is ever counted.
#
# PHASES (advance() runs on PLAYING frames only; see CLOCK below)
#   IDLE       the schedule waits / rolls / keeps one pending attempt. A
#              pending attempt retries every pending_retry_seconds: capacity
#              first (SpawnDirector.reserve_slots(owner, requested count): all
#              or nothing, only from FREE slots, nothing is evicted; no
#              placement query is spent without it), then planning. Every
#              failed try is reported to the schedule, which lapses the
#              attempt after max_pending_retries (no reroll, next roll one
#              interval later).
#   PLANNING   invisible, a few frames at most, slots already reserved: the
#              centre is frozen at the player's feet, the layout spends
#              <= plan_queries_per_frame. On success the player must still be
#              within max_plan_drift of the centre; then the schedule accepts:
#              the count is frozen and the event token issued. Any failure or
#              lost permission releases the reservation at once.
#   WARNING    warning_seconds (1.5 s, at most MAX_STEP credited per frame):
#              the Runner cue, the HUD banner, one ground mark per frozen slot
#              and a dashed escape lane through the gap. The ring never moves
#              with the player. Ordinary arrivals continue, but can never use
#              the reserved slots.
#   SPAWNING   the director's ordinary arrivals are HELD (set_arrival_hold)
#              for this short batch only. At most spawns_per_frame Runners
#              per frame, in slot order, each through
#              SpawnDirector.spawn_definition with {"reservation": owner}
#              (hard cap still checked; never evicting). Every slot is
#              re-validated right before its spawn (player clearance,
#              bounds, scenery); an invalid slot is re-planned ONCE on its
#              own arc segment and re-telegraphed for retelegraph_seconds
#              before it may spawn; a second failure drops it. If the hard
#              cap is taken (boss/rescue paths ignore reservations) the batch
#              waits up to admission_wait_seconds, then drops what is left.
#              When every slot is spawned or dropped the hold AND the
#              remaining reservation are released (release_owner).
#   ACTIVE     only the ledger remains; Runners use the ordinary AI, terrain
#              steering, drops and cleanup. The event ENDS when the ledger is
#              empty: every own Runner died (the Arena's ONE kill pipeline
#              paid its ordinary XP Shard, Cure/gland rolls, kill stats) or
#              left the tree without dying (distance cleanup, boss crowd
#              thinning, travel clean-up, deletion). Removed Runners are NOT
#              re-queued. Spawn completion alone never ends the event.
#   END        schedule.finish(token) exactly once; the cooldown starts at
#              the schedule clock of THAT moment. A cancelled warning or batch
#              (see CANCELLATION) becomes ACTIVE with whatever really spawned,
#              so it ends (and its cooldown starts) when those are gone, or
#              at once when nothing spawned.
#
# PERMISSION (checked before the roll, at every planning frame, and on every
# WARNING/SPAWNING frame)
#   on the bound area of the bound map, a valid configuration, the run not
#   over, ordinary spawning enabled (a clean test/debug arena gets no ring),
#   no boss warning or fight (scheduled or optional), no due scheduled boss,
#   no due Survival win, and no scripted activity of ANOTHER encounter
#   (EncounterContext.activity_block_reason, e.g. an accepted caravan route).
#   A due roll opportunity simply waits (one opportunity, no draw); a pending
#   attempt is cancelled (boss priority, no retry storm). allows_boss_advance()
#   is ALWAYS true: the ring never holds the boss schedule.
#
# CANCELLATION (boss priority, lost permission, off-area, result)
#   Every unspawned slot is dropped at once, the hold and the reservation are
#   released, the marks and banner hidden. Live Runners stay in the ledger
#   (no reward is ever granted for a cancellation). Going off-area (travel)
#   cancels the same way; the travel clean-up then removes the real Runners
#   through the ordinary path, which empties the ledger. on_run_result()
#   closes the encounter for good; _exit_tree() releases director state.
#
# MUTUAL EXCLUSION
#   activity_block_reason() is non-empty from WARNING until the event ends:
#   the Abandoned Caravan neither opens nor accepts its card meanwhile (it
#   shows this reason). Conversely an ACCEPTED caravan route blocks the ring
#   (see PERMISSION); a merely revealed wreck blocks nothing.
#
# CLOCK
#   The schedule clock advances only on PLAYING frames on the bound area; off
#   the area it is frozen (pending attempts are cancelled there). The ring
#   size uses the run's ACTIVE clock (EncounterContext.elapsed()) at the
#   start of the accepted plan: 24 Runners, 32 from 6:00, 40 from 10:00.
# ---------------------------------------------------------------------------

enum Phase { IDLE, PLANNING, WARNING, SPAWNING, ACTIVE }
enum SlotState { WAITING, RETELEGRAPH, SPAWNED, DROPPED }

const OWNER_ID := &"runner_ring"
const MAX_STEP := 0.25
const MAX_REPLANS := 1
const SharedGeometry := preload("res://scripts/presentation/shared_geometry.gd")
const MARK_POOL := RunnerRingRules.MAX_RING_COUNT
const LANE_DASHES := 4
const LANE_COLOR := Color(0.55, 1.0, 0.85, 0.9)
const ROLL_SALT := "runner_ring:roll"
const LAYOUT_SALT := "runner_ring:layout"

@export var definition: RunnerRingRules
# Map restriction on top of area_id (empty = any map).
@export var map_id: StringName = &"desert_dunes"

var rules: RunnerRingRules
var schedule: RunnerRingSchedule
var layout := RunnerRingLayout.new()
var layout_rng := RandomNumberGenerator.new()
var probe := SiteProbe.new()
var phase: Phase = Phase.IDLE
var configuration_error := ""
var event_token: int = 0
var center := Vector3.ZERO
var planned_count: int = 0
var planned_run_time: float = 0.0
var warning_left: float = 0.0
var objective_left: float = 0.0
var retry_wait: float = 0.0
var cap_wait: float = 0.0
# Frozen slots of the accepted event: {point, state, wait, replans}.
var slots: Array[Dictionary] = []
# Own live Runners: instance id -> WeakRef.
var live: Dictionary = {}

# Diagnostics (validation and the debug inspector; never read by gameplay).
var events_started: int = 0
var events_ended: int = 0
var events_cancelled: int = 0
var spawned_total: int = 0
var kills_seen: int = 0
var removals_seen: int = 0
var slots_dropped: int = 0
var slots_replanned: int = 0
var cap_waits: int = 0
var plan_failures: int = 0
var capacity_failures: int = 0
var drift_failures: int = 0
var permission_cancels: int = 0
var spawn_frames: int = 0
var max_spawns_per_frame: int = 0
var max_queries_per_frame: int = 0
var last_cancel_reason: StringName = &""
var last_block_reason: StringName = &""

var _closed := false
var _hud_shown := false
var _marks: Array[MeshInstance3D] = []
var _lane: Array[MeshInstance3D] = []
var _mark_material: StandardMaterial3D
var _lane_material: StandardMaterial3D


# ---------------------------------------------------------------- binding --

func _on_bound() -> void:
	rules = (definition if definition != null else RunnerRingRules.new()).sanitized()
	configuration_error = rules.problem()
	var roll_seed := 0
	if context.seed_value != 0:
		roll_seed = context.seed_value ^ ROLL_SALT.hash()
		if roll_seed == 0:
			roll_seed = 1
		layout_rng.seed = context.seed_value ^ LAYOUT_SALT.hash()
	else:
		layout_rng.randomize()
	schedule = RunnerRingSchedule.new(rules, roll_seed)
	_build_marks()


func _exit_tree() -> void:
	# Teardown (Restart/Title): late tree_exiting callbacks change nothing and
	# the director never keeps this owner's hold or reservation.
	_closed = true
	_release_director()


# ------------------------------------------------------------- lifecycle --

func advance(delta: float) -> void:
	# Arena calls every PLAYING frame (before the spawn director).
	if _closed or schedule == null or not is_finite(delta) or delta < 0.0 or not context.flow.is_playing():
		return
	_prune_live()
	if not is_eligible_area():
		# Off the bound area/map: frozen clock, nothing unspawned survives.
		_cancel_unspawned(&"off_area")
		_try_finish()
		return
	schedule.advance(delta)
	probe.bind(context.player)
	var queries_before := probe.queries
	var step := minf(delta, MAX_STEP)
	match phase:
		Phase.IDLE:
			_advance_idle(step)
		Phase.PLANNING:
			_advance_planning()
		Phase.WARNING:
			_advance_warning(step)
		Phase.SPAWNING:
			_advance_spawning(step)
	_try_finish()
	if phase == Phase.SPAWNING or phase == Phase.ACTIVE:
		objective_left = maxf(0.0, objective_left - step)
	_update_hud()
	_update_marks()
	max_queries_per_frame = maxi(max_queries_per_frame, probe.queries - queries_before)


func on_area_entered(_area: StringName) -> void:
	if not is_eligible_area():
		_cancel_unspawned(&"off_area")
	_update_marks()


func allows_boss_advance() -> bool:
	# The ring never holds the scheduled boss (boss priority).
	return true


func activity_block_reason() -> String:
	# See MUTUAL EXCLUSION.
	if _closed or not is_event_running():
		return ""
	return LocText.mark("A Runner ring is closing in. Survive it first.")


func on_run_result() -> void:
	# RESULT: nothing unspawned survives, no late callback counts anything.
	_cancel_unspawned(&"result")
	_closed = true
	_release_director()
	_hide_marks()
	_hide_hud()


func is_eligible_area() -> bool:
	if not is_in_bound_area():
		return false
	if map_id == &"" or context.areas == null:
		return true
	var map := context.areas.get_map()
	return map != null and map.id == map_id


func debug_start_now() -> String:
	# ISOLATED DEBUG FIXTURE ONLY (EncounterContext.debug_enabled; ordinary runs
	# refuse): skip the roll and plan a ring now. Every PERMISSION rule, the
	# all-or-nothing reservation and the real planning/warning still apply.
	if context == null or not context.debug_enabled or schedule == null:
		return "debug fixture only"
	if _closed or not is_eligible_area():
		return "only on the Desert surface of a live run"
	if phase != Phase.IDLE:
		return "a Runner ring is already running"
	var reason := permission_reason()
	if reason == &"spawning_disabled":
		return "enable Normal enemy spawning first (the ring is part of the ordinary schedule)"
	if not reason.is_empty():
		return "blocked (%s)" % reason
	retry_wait = 0.0
	_begin_planning()
	return "" if phase != Phase.IDLE else "no room for a ring now (live cap)"


func is_event_running() -> bool:
	return phase == Phase.WARNING or phase == Phase.SPAWNING or phase == Phase.ACTIVE


func permission_reason() -> StringName:
	# See PERMISSION. &"" = a ring may roll / plan / continue now.
	if not configuration_error.is_empty():
		return &"configuration"
	if context.run_state == null or context.run_state.expired:
		return &"run_over"
	if context.director == null or not context.director.spawning_enabled:
		return &"spawning_disabled"
	var boss_director: Node = context.bosses
	if boss_director != null:
		if bool(boss_director.is_event_active()) or bool(boss_director.is_boss_alive()):
			return &"boss_event"
		var boss_schedule: BossSchedule = boss_director.schedule
		if boss_schedule != null and boss_schedule.is_due(context.elapsed()):
			return &"boss_due"
		if bool(boss_director.survival_requirement_met(context.elapsed())):
			return &"victory_due"
	if not context.activity_block_reason(self).is_empty():
		return &"other_activity"
	return &""


# ------------------------------------------------------------------ idle --

func _advance_idle(step: float) -> void:
	var reason := permission_reason()
	if not reason.is_empty():
		last_block_reason = reason
	if schedule.is_pending():
		if not reason.is_empty():
			# Boss priority / another activity: the ONE attempt is cancelled.
			schedule.cancel_pending()
			permission_cancels += 1
			return
		retry_wait -= step
		if retry_wait > 0.0:
			return
		_begin_planning()
		return
	if schedule.roll(reason.is_empty()) == RunnerRingSchedule.ROLL_SUCCESS:
		retry_wait = 0.0
		_begin_planning()


func _begin_planning() -> void:
	planned_run_time = context.elapsed()
	planned_count = schedule.count_for(planned_run_time)
	# Capacity is RESERVED before the (invisible, few-frame) planning starts,
	# so ordinary arrivals cannot take the slots between the check and the
	# warning. All or nothing; nothing is evicted; no query is spent without it.
	if not context.director.reserve_slots(OWNER_ID, planned_count):
		capacity_failures += 1
		_retry_failed()
		return
	center = context.player.global_position
	var bounds := context.areas.get_bounds() if context.areas != null else Rect2()
	layout.begin(center, planned_count, rules, bounds, context.get_reserved_points(), layout_rng.randf() * TAU)
	phase = Phase.PLANNING
	_advance_planning()


func _advance_planning() -> void:
	var reason := permission_reason()
	if not reason.is_empty():
		last_block_reason = reason
		phase = Phase.IDLE
		_release_director()
		if schedule.cancel_pending():
			permission_cancels += 1
		return
	if not layout.step(probe, rules.plan_queries_per_frame):
		return
	phase = Phase.IDLE
	if not layout.succeeded():
		plan_failures += 1
		_release_director()
		_retry_failed()
		return
	if RingTelegraph.flat_distance(context.player.global_position, center) > rules.max_plan_drift:
		drift_failures += 1
		_release_director()
		_retry_failed()
		return
	if context.director.reserved_slots(OWNER_ID) != planned_count:
		# Defensive: the reservation must still cover the whole frozen count.
		capacity_failures += 1
		_release_director()
		_retry_failed()
		return
	var token := schedule.accept(planned_run_time)
	if token <= 0:
		context.director.release_owner(OWNER_ID)
		return
	event_token = token
	slots.clear()
	for point in layout.slots:
		slots.append({"point": point, "state": SlotState.WAITING, "wait": 0.0, "replans": 0})
	warning_left = rules.warning_seconds
	objective_left = 0.0
	cap_wait = 0.0
	phase = Phase.WARNING
	events_started += 1
	GameAudio.play_sfx(RingTelegraph.RING_SOUND)


func _retry_failed() -> void:
	# One failed try of the pending attempt (bounded by the schedule).
	retry_wait = rules.pending_retry_seconds
	schedule.note_retry()


# --------------------------------------------------------------- warning --

func _advance_warning(step: float) -> void:
	var reason := permission_reason()
	if not reason.is_empty():
		_cancel_unspawned(reason)
		return
	warning_left = maxf(0.0, warning_left - step)
	if warning_left > 0.0:
		return
	phase = Phase.SPAWNING
	objective_left = rules.objective_seconds
	context.director.set_arrival_hold(OWNER_ID, true)
	_advance_spawning(0.0)


# -------------------------------------------------------------- spawning --

func _advance_spawning(step: float) -> void:
	var reason := permission_reason()
	if not reason.is_empty():
		_cancel_unspawned(reason)
		return
	for slot in slots:
		if int(slot.state) == SlotState.RETELEGRAPH:
			slot.wait = maxf(0.0, float(slot.wait) - step)
	var feet := context.player.global_position
	var spawned := 0
	var checked := 0
	var blocked := false
	for index in range(slots.size()):
		# Bounded per frame: spawns AND spawn-time checks (each check is one
		# query; a re-plan adds at most REPLAN_CANDIDATES * 2).
		if spawned >= rules.spawns_per_frame or checked >= rules.spawns_per_frame * 2:
			break
		var slot: Dictionary = slots[index]
		var state := int(slot.state)
		if state == SlotState.SPAWNED or state == SlotState.DROPPED:
			continue
		if state == SlotState.RETELEGRAPH and float(slot.wait) > 0.0:
			continue
		checked += 1
		if not layout.revalidate(probe, slot.point, feet):
			_replan_slot(index, slot, feet)
			continue
		var enemy := _spawn(slot.point)
		if enemy == null:
			# The hard cap is taken (a boss/rescue path): wait, evict nothing.
			blocked = true
			cap_waits += 1
			break
		slot.state = SlotState.SPAWNED
		_track(enemy)
		spawned += 1
	if blocked:
		cap_wait += step
		if cap_wait >= rules.admission_wait_seconds:
			_drop_unspawned()
	elif spawned > 0:
		cap_wait = 0.0
	spawn_frames += 1
	max_spawns_per_frame = maxi(max_spawns_per_frame, spawned)
	if _unspawned_count() == 0:
		_end_batch()


func _replan_slot(index: int, slot: Dictionary, feet: Vector3) -> void:
	# The player stepped onto the mark, or scenery appeared there: announce a
	# safe replacement first (never an unannounced spawn in contact).
	if int(slot.replans) >= MAX_REPLANS:
		_drop_slot(slot)
		return
	slot.replans = int(slot.replans) + 1
	slots_replanned += 1
	var replacement: Variant = layout.replan(probe, index, feet, context.get_reserved_points())
	if replacement is Vector3:
		slot.point = replacement
		slot.state = SlotState.RETELEGRAPH
		slot.wait = rules.retelegraph_seconds
	else:
		_drop_slot(slot)


func _spawn(point: Vector3) -> Node3D:
	var modifiers := {"reservation": OWNER_ID, "elite": false}
	var budget: SpawnBudget = context.director.model
	if budget != null:
		var elapsed := context.elapsed()
		modifiers["health_multiplier"] = budget.health_multiplier(elapsed)
		modifiers["xp_reward"] = budget.xp_for(rules.enemy.xp_reward, elapsed, false)
	return context.director.spawn_definition(rules.enemy, modifiers, point)


func _track(enemy: Node3D) -> void:
	# The Arena's kill pipeline was connected first (enemy_spawned), so a
	# genuine death is paid there before this ledger forgets the Runner.
	var id := enemy.get_instance_id()
	live[id] = weakref(enemy)
	spawned_total += 1
	enemy.connect("defeated", _on_actor_defeated)
	enemy.tree_exiting.connect(_on_actor_exiting.bind(id), CONNECT_ONE_SHOT)


func _drop_slot(slot: Dictionary) -> void:
	slot.state = SlotState.DROPPED
	slots_dropped += 1
	context.director.limit_reservation(OWNER_ID, _unspawned_count())


func _drop_unspawned() -> void:
	for slot in slots:
		var state := int(slot.state)
		if state == SlotState.WAITING or state == SlotState.RETELEGRAPH:
			slot.state = SlotState.DROPPED
			slots_dropped += 1


func _unspawned_count() -> int:
	var count := 0
	for slot in slots:
		var state := int(slot.state)
		if state == SlotState.WAITING or state == SlotState.RETELEGRAPH:
			count += 1
	return count


func _end_batch() -> void:
	_release_director()
	phase = Phase.ACTIVE


# ------------------------------------------------------- end / cancellation --

func _cancel_unspawned(reason: StringName) -> void:
	# See CANCELLATION. Idempotent; never grants or removes anything real.
	if schedule != null and schedule.is_pending():
		if schedule.cancel_pending():
			permission_cancels += 1
	match phase:
		Phase.PLANNING:
			phase = Phase.IDLE
		Phase.WARNING, Phase.SPAWNING:
			_drop_unspawned()
			events_cancelled += 1
			last_cancel_reason = reason
			phase = Phase.ACTIVE
	_release_director()
	_hide_marks()


func _try_finish() -> void:
	# The ONE end of an accepted event (see END).
	if phase != Phase.ACTIVE or not live.is_empty():
		return
	if schedule.finish(event_token):
		events_ended += 1
	phase = Phase.IDLE
	slots.clear()
	objective_left = 0.0


func _release_director() -> void:
	if context != null and is_instance_valid(context.director):
		context.director.release_owner(OWNER_ID)


func _on_actor_defeated(enemy: Node3D) -> void:
	# A genuine death (rewards were paid by the Arena's pipeline). Idempotent.
	if _closed or enemy == null:
		return
	if live.erase(enemy.get_instance_id()):
		kills_seen += 1


func _on_actor_exiting(id: int) -> void:
	# Left the tree: a removal unless the death was already recorded.
	if _closed:
		return
	if live.erase(id):
		removals_seen += 1


func _prune_live() -> void:
	# Own references only (bounded by the ring size): invalid refs leave the
	# ledger without any reward.
	for id: int in live.keys():
		var enemy := (live[id] as WeakRef).get_ref() as Node3D
		if enemy == null or not is_instance_valid(enemy) or not enemy.is_inside_tree() or enemy.is_queued_for_deletion():
			live.erase(id)
			removals_seen += 1


func live_actors() -> Array[Node3D]:
	# The own Runners still alive (validation helper).
	var result: Array[Node3D] = []
	for id: int in live.keys():
		var enemy := (live[id] as WeakRef).get_ref() as Node3D
		if enemy != null and is_instance_valid(enemy) and not bool(enemy.get("is_dead")):
			result.append(enemy)
	return result


# -------------------------------------------------------------------- HUD --

func _update_hud() -> void:
	# The shared Endless objective region (RunHUD.update_timed_event; the
	# caravan's route line can never be shown at the same time, see MUTUAL
	# EXCLUSION). Banner during the warning, one short line after release.
	if phase == Phase.WARNING:
		context.hud.update_timed_event(LocText.msg("RUNNER RING  {seconds}s\nRun for the gap!",
			{"seconds": "%.1f" % warning_left}), [], -1.0)
		_hud_shown = true
	elif (phase == Phase.SPAWNING or phase == Phase.ACTIVE) and objective_left > 0.0:
		context.hud.update_timed_event(null, [LocText.msg("Runner ring: break through and keep moving!")], -1.0)
		_hud_shown = true
	else:
		_hide_hud()


func _hide_hud() -> void:
	if _hud_shown and context != null and context.hud != null:
		context.hud.update_timed_event(null, [], -1.0)
	_hud_shown = false


# ----------------------------------------------------------- presentation --

func _build_marks() -> void:
	# A bounded pool (MARK_POOL slot marks + LANE_DASHES lane dashes) built
	# once per run; shared meshes, two materials. Nothing grows later.
	var mark_mesh := SharedGeometry.torus(0.36, 0.58, 6, 20)
	_mark_material = RingTelegraph.material(Color(RingTelegraph.RING_COLOR.r, RingTelegraph.RING_COLOR.g,
		RingTelegraph.RING_COLOR.b, 0.9))
	for index in range(MARK_POOL):
		_marks.append(_marker("RingMark%d" % index, mark_mesh, _mark_material))
	var dash_mesh := SharedGeometry.box(Vector3(0.9, 0.03, 0.22))
	_lane_material = RingTelegraph.material(LANE_COLOR)
	for index in range(LANE_DASHES):
		_lane.append(_marker("EscapeLane%d" % index, dash_mesh, _lane_material))


func _marker(node_name: String, mesh: Mesh, material: Material) -> MeshInstance3D:
	var marker := MeshInstance3D.new()
	marker.name = node_name
	marker.mesh = mesh
	marker.material_override = material
	marker.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	marker.top_level = true
	marker.visible = false
	add_child(marker)
	return marker


func _update_marks() -> void:
	if _marks.is_empty():
		return
	var shown := 0
	var warning := phase == Phase.WARNING
	if (warning or phase == Phase.SPAWNING) and is_eligible_area() and not _closed:
		var progress := 1.0 - clampf(warning_left / maxf(rules.warning_seconds, 0.01), 0.0, 1.0) if warning else 1.0
		for slot in slots:
			var state := int(slot.state)
			if state != SlotState.WAITING and state != SlotState.RETELEGRAPH:
				continue
			if shown >= _marks.size():
				break
			var marker := _marks[shown]
			marker.global_position = (slot.point as Vector3) + Vector3(0.0, 0.06, 0.0)
			var grow := 0.7 + 0.5 * progress
			if state == SlotState.RETELEGRAPH:
				grow = 0.7 + 0.5 * (1.0 - clampf(float(slot.wait) / maxf(rules.retelegraph_seconds, 0.01), 0.0, 1.0))
			marker.scale = Vector3(grow, 0.3, grow)
			marker.visible = true
			shown += 1
		var blink := fmod(warning_left * 4.0, 1.0) < 0.5
		_mark_material.albedo_color.a = 0.95 if (blink or not warning) else 0.45
	for index in range(shown, _marks.size()):
		_marks[index].visible = false
	_update_lane(warning and is_eligible_area() and not _closed)


func _update_lane(visible_now: bool) -> void:
	# Dashes along the escape lane, from inside the ring out through the gap.
	for index in range(_lane.size()):
		var dash := _lane[index]
		dash.visible = visible_now
		if not visible_now:
			continue
		var distance := layout.radius - 3.0 + float(index) * 2.0
		var point := RingTelegraph.ring_point(center, layout.gap_angle, distance, center.y + 0.05)
		dash.global_position = point
		dash.rotation = Vector3(0.0, -layout.gap_angle, 0.0)


func _hide_marks() -> void:
	for marker in _marks:
		marker.visible = false
	for dash in _lane:
		dash.visible = false


func visible_mark_count() -> int:
	var count := 0
	for marker in _marks:
		if marker.visible:
			count += 1
	return count


func visible_lane_count() -> int:
	var count := 0
	for dash in _lane:
		if dash.visible:
			count += 1
	return count


# ----------------------------------------------------------------- debug --

func snapshot() -> Dictionary:
	return {"area_id": area_id, "map_id": map_id, "phase": Phase.keys()[phase], "token": event_token,
		"schedule": schedule.snapshot() if schedule != null else {}, "layout": layout.snapshot(),
		"center": center, "planned_count": planned_count, "live": live.size(), "unspawned": _unspawned_count(),
		"events_started": events_started, "events_ended": events_ended, "events_cancelled": events_cancelled,
		"spawned": spawned_total, "kills": kills_seen, "removals": removals_seen, "dropped": slots_dropped,
		"replanned": slots_replanned, "cap_waits": cap_waits, "plan_failures": plan_failures,
		"capacity_failures": capacity_failures, "drift_failures": drift_failures,
		"permission_cancels": permission_cancels, "max_spawns_per_frame": max_spawns_per_frame,
		"max_queries_per_frame": max_queries_per_frame, "probe_queries": probe.queries,
		"last_cancel_reason": last_cancel_reason, "last_block_reason": last_block_reason,
		"configuration_error": configuration_error, "closed": _closed}
