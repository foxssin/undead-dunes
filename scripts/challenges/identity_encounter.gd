class_name IdentityEncounter
extends RunEncounter

# ---------------------------------------------------------------------------
# IdentityEncounter: an optional, authored identity encounter. One place, one
# choice, two identity ROUTES. The shipped instance is the ABANDONED CARAVAN
# (node Encounters/ForgottenShelter in scenes/run/arena.tscn, area_id =
# surface, data/encounters/forgotten_shelter.tres; node name, resource path,
# content id, milestone and achievements keep the historical
# "forgotten_shelter" ids for migration safety). The Arena never names it: it
# only binds the shared EncounterContext, registers get_modal(), forwards
# commit_milestone() and reads the generic reserved_points() hook.
#
# PER-RUN LIFECYCLE (Phase; one node per arena, so area swaps never reset it;
# values are a snapshot/test contract, new ones are APPENDED)
#   DORMANT   waiting for the seeded appearance time (ACTIVE play only: pause,
#             menus and travel never age it). On the bound area only, never
#             during a boss warning or fight, while a scheduled boss is due,
#             a Survival win is due or a mutation choice is pending, and only
#             at a SAFE placement (see PLACEMENT); otherwise it simply waits.
#             The existence roll is never repeated and nothing is consumed.
#             APPEARANCE TIMING: the seeded time arms a run-local
#             EncounterTimer (appearance_policy: DUE_TIME on the CALLER clock
#             context.elapsed(), no tolerance, so "clock >= appear_at" exactly
#             as before; it never draws a random number). Each PLAYING frame
#             ticks it with eligible = the bound area and blocked =
#             reveal_block_reason(); once accepted (PENDING) every frame
#             retries the bounded placement until a reveal consumes it.
#             Writing appear_at (fixtures, debug_reveal) re-arms it at the new
#             time; a negative or non-finite value disarms it.
#   ABSENT    the seeded roll said this run has no caravan, or the authoring
#             data is invalid (configuration_error; see CONFIGURATION).
#   REVEALED  the wreck stands at a fixed point. Interact within
#             interact_radius opens the paused card (RunFlow ENCOUNTER) that
#             describes the identity's task and the final rewards; Leave or
#             cancel consumes nothing and allows a later return.
#   ACTIVE    (appended) a route was ACCEPTED: the model holds the start
#             reservation with the identity FROZEN at acceptance; nothing was
#             granted. The route runs only on PLAYING frames in the bound area
#             and pauses while a boss event owns the moment.
#   CLAIMED   the route succeeded: the ONE shared completion was reserved, the
#             milestone committed and the reward chest reserved. Nothing more
#             can be offered this run.
# Leaving the area hides the place, disables the wreck's obstacle and freezes
# the route; returning shows it again, unchanged.
#
# IDENTITY
# The card follows the run's ACTUAL identity when it opens
# (MutationState.is_human(): Human until a mutation is really chosen); an
# open card is redrawn with a new token if the identity changes (the stale
# token can never start anything). A PENDING mutation choice defers opening
# and starting (the identity is about to be decided). Once a route started
# it keeps its identity even if the run mutates later: ONE completion and
# ONE reward chest across both routes.
#
# ROUTES (IdentityRouteModel holds the counters; this node owns the world)
#   Human, THE LAST LIGHT (DEFEND): the wreck's lantern is lit and a circle of
#     defend_radius is marked beside the wreck (defend_offset towards the
#     side the player approached from, so the wreck never blocks its centre).
#     ACTIVE seconds count only while the player stands inside (at most
#     IdentityRouteModel.MAX_CREDIT_STEP per frame); stepping out pauses,
#     never resets; no healing or protection comes from the circle. Waves of
#     ordinary enemies start at their credited second (shipped 6 Walkers at 0 s
#     and 8 at 10 s), once each.
#   Mutated, THE RETURNING TRAIL (TRAIL): three blood/tissue marks leading
#     away from the wreck, revealed one at a time. Only the real `interact`
#     press within trail_interact_radius of the CURRENT mark investigates it
#     (no teleport, no distant completion); investigated marks persist. The
#     last mark triggers ONE ambush (shipped 10 Runners) around it.
#   Success = the route's objective AND every enemy of its waves GENUINELY
#   killed AND nothing left pending (IdentityRouteModel SUCCESS).
#
# ENEMY ADMISSION (bounded; the ordinary SpawnDirector keeps running)
#   Each queued enemy gets a telegraphed point on a ring spawn_ring_min..max
#   around the objective centre (the circle, or the last mark), at least
#   spawn_player_clearance from the player, inside the area, on floor and
#   clear of every world obstacle including the wreck (SiteProbe), spaced
#   from other telegraphs. At most SPAWN_POINTS_PER_FRAME points are sought
#   and SPAWN_BATCH enemies admitted per frame, through
#   SpawnDirector.spawn_definition (the hard live cap applies; at the cap the
#   entry simply waits, nothing is evicted). The enemy uses the current
#   director scaling (health, XP) and reports kills through the Arena's ONE
#   kill pipeline. A removal without death (distance cleanup, cap
#   replacement, thinning, travel clean-up, deletion) returns its slot to
#   the queue: never a kill, never a free completion, never a second wave.
#
# BOSS POLICY
#   allows_boss_advance() is always true: the normal boss schedule is never
#   held. While a boss warning, fight or optional boss is live the route is
#   SUSPENDED: no credit, no wave start, no admission, no investigation, no
#   completion. Live route enemies stay; progress resumes afterwards unchanged.
#
# REWARD ORDER (completion vs chest vs blessing)
#   1. IdentityEncounterModel.complete() reserves the ONE completion;
#   2. commit_milestone(milestone_id, route identity) at once (the
#      achievement never waits for the chest);
#   3. ONE reward chest is reserved in the run's chest ledger (key
#      CHEST_KEY_PREFIX + milestone id): chest_levels bonus level(s) queued
#      with the UNQUALIFIED source CHEST_LEVEL_SOURCE (never Insight),
#      chest_cures Cure(s) through the normal Cure policy, and the identity
#      blessing (Kept Lantern / Hunter's Scent) as an OWED BLESSING that the
#      ledger hands out once on the genuine opening, replacing the shared
#      blessing slot only then. Human: at the wreck; Mutated: at the last
#      mark. A refused reservation is retried once per PLAYING frame; the
#      ledger key makes a duplicate impossible.
#   Starting a route grants nothing (no blessing, milestone, XP, Cure, chest).
#
# SCRIPTED ACTIVITY EXCLUSION (generic RunEncounter hook)
#   While a route is ACTIVE, activity_block_reason() is non-empty, so another
#   scripted encounter (the recurring Endless Runner ring) defers its start.
#   Conversely block_reason() includes EncounterContext.activity_block_reason:
#   while another encounter's activity runs, the card neither opens nor
#   accepts (a localized toast/label names the reason); the wreck stays
#   revealed and nothing is consumed, so both never run at once.
#
# PLACEMENT (bounded; SiteProbe; no per-enemy pathfinding, no scene scans)
#   One reveal frame evaluates ring candidates around the player
#   (place_min..max_distance, PLACEMENT_SAMPLES per cycle) until
#   PLACEMENT_QUERY_BUDGET physics queries are spent. A candidate needs:
#   inside the area bounds, keep_clear_radius from every reserved event
#   space, floor under the wreck and the circle, no obstacle in the wreck
#   footprint or the WHOLE circle footprint, two open exits from the circle,
#   and a complete trail plan (floor and clearance at every mark, a clear
#   path for a player-sized body between consecutive marks, steadily moving
#   away from the wreck). Without one the reveal waits for a later frame.
#
# CONFIGURATION
#   Invalid data (no reward effect, no enemy in a route, a missing or boss
#   enemy id) keeps the encounter ABSENT with configuration_error (English,
#   debug only): it never appears, never seals anything and never pays.
#
# Debug: debug_reveal()/debug_visit() work only for an authorized debug
# fixture and use the same placement, offer and start paths; nothing here
# bypasses acceptance, genuine kills or the chest ledger.
# ---------------------------------------------------------------------------

enum Phase { DORMANT, ABSENT, REVEALED, CLAIMED, ACTIVE }

const MODAL_SCRIPT := preload("res://scripts/challenges/identity_encounter_modal.gd")
const SharedGeometry := preload("res://scripts/presentation/shared_geometry.gd")
const HINT_RANGE := 9.0
const NOTICE_RANGE := 16.0
const PLACEMENT_SAMPLES := 16
const PLACEMENT_QUERY_BUDGET := 64
const PLACEMENT_WALL_MARGIN := 2.0
# The default wreck's obstacle box (CaravanWreck: 2.9 x 1.7 m).
const WRECK_HALF_LENGTH := 1.45
const WRECK_HALF_WIDTH := 0.85
const WRECK_CLEAR_RADIUS := 2.0
const CIRCLE_CLEAR_MARGIN := 0.3
const CIRCLE_EXITS_NEEDED := 2
const CIRCLE_EXIT_LENGTH := 3.0
const TRAIL_TRIES := 3
const TRAIL_TURN := 0.5
const TRAIL_ANCHOR_MARGIN := 1.6
const WAYPOINT_CLEARANCE := 0.9
const WAYPOINT_KEEP_CLEAR := 3.0
const WAYPOINT_RETRY_SAMPLES := 6
const PATH_RADIUS := 0.45
const SPAWN_SAMPLES := 6
const SPAWN_POINTS_PER_FRAME := 2
const SPAWN_BATCH := 2
const SPAWN_PROBE_RADIUS := 0.7
const SPAWN_SPACING := 1.2
const SPAWN_WALL_MARGIN := 1.5
const TELEGRAPH_POOL := 16
const CHEST_KEY_PREFIX := "encounter:"
# The chest's level-up choice source: explicitly NOT an Insight source.
const CHEST_LEVEL_SOURCE := &"caravan_chest"
const HUMAN_COLOR := Color(1.0, 0.78, 0.35)
const MUTATED_COLOR := Color(0.55, 0.9, 0.3)
const BLOOD_COLOR := Color(0.42, 0.04, 0.05)
const TISSUE_COLOR := Color(0.62, 0.22, 0.2)
const DRIED_COLOR := Color(0.25, 0.08, 0.06)
const TELEGRAPH_COLOR := Color(1.0, 0.3, 0.2, 0.85)
const CIRCLE_INSIDE_COLOR := Color(1.0, 0.82, 0.4, 0.95)
const CIRCLE_OUTSIDE_COLOR := Color(1.0, 0.55, 0.25, 0.7)
# WORLD PROMPT: the actionable hint is a WorldPrompt (the live, localized
# PromptBar glyph of `interact`: Cross symbol, Xbox A, the real key, any
# remapping), shown only in reach and unblocked. The Label3D above it carries
# the place name and, when blocked, the reason instead of the glyph; it never
# prints a textual button. Both share one anchor PROMPT_HEIGHT above the
# site; the label is bottom-aligned and lifted by a pixel offset so its
# lowest line starts LABEL_GAP above the prompt (same layout as reward chests).
const PROMPT_HEIGHT := 2.3
const MARK_PROMPT_HEIGHT := 1.6
const LABEL_PIXEL_SIZE := 0.008
const LABEL_GAP := 0.08

@export var definition: IdentityEncounterDefinition

var rules: IdentityEncounterDefinition
var phase: Phase = Phase.DORMANT
var model := IdentityEncounterModel.new()
var modal: MODAL_SCRIPT
# The run-local appearance timer (see DORMANT, APPEARANCE TIMING); null while
# no appearance is scheduled (ABSENT, unbound, or appear_at < 0).
var _appearance: EncounterTimer = null
# Active-play time at which the place appears (-1 when ABSENT). Assigning it
# re-arms the appearance timer at that time.
var appear_at: float = -1.0:
	set(value):
		appear_at = value
		_arm_appearance(value)
var appear_roll: float = 1.0
var site_point := Vector3.ZERO
var site: Node3D
# The existence/time/placement stream (unchanged draw order: chance, time,
# then one start angle per placement cycle).
var rng := RandomNumberGenerator.new()
# The route stream (trail plan, spawn points): independent of the existence
# roll and of every other run stream.
var route_rng := RandomNumberGenerator.new()
var route: IdentityRouteModel = null
var site_yaw: float = 0.0
var circle_center := Vector3.ZERO
var trail_plan: Array[Vector3] = []
# The walkable point beside one end of the wreck where the trail begins.
var trail_anchor := Vector3.ZERO
var probe := SiteProbe.new()
var configuration_error := ""
var chest_id: int = 0
var chest_pending := false
var completion_origin := Vector3.ZERO
# Diagnostics for validation and the debug inspector (never gameplay).
var reveal_attempts: int = 0
var placement_failures: int = 0
var placement_cycles: int = 0
var reveals: int = 0
var offers_opened: int = 0
var interactions_refused: int = 0
var choice_rejections: int = 0
var routes_started: int = 0
var investigations: int = 0
var rewards_granted: int = 0
var chest_retries: int = 0
var reward_identity: StringName = &""
var reward_result: StringName = &""
var milestones_sent: int = 0
var spawned_total: int = 0
var debug_forced := false
var _closed := false
var _wreck: Node3D
var _hint_label: Label3D
var _prompt: WorldPrompt
var _details: Node3D
var _circle: Node3D
var _circle_ring: MeshInstance3D
var _circle_inside_material: StandardMaterial3D
var _circle_outside_material: StandardMaterial3D
var _marks: Array[Node3D] = []
var _mark_label: Label3D
var _mark_prompt: WorldPrompt
var _mark_validated: Array[bool] = []
var _blood_material: StandardMaterial3D
var _tissue_material: StandardMaterial3D
var _dried_material: StandardMaterial3D
var _telegraphs: Array[MeshInstance3D] = []
var _objective_shown := false
var _noticed := false
var _enemy_defs: Dictionary = {}
var _placement_index: int = 0
var _placement_start: float = 0.0
var _planned_anchor := Vector3.ZERO
var _obstacle_state: int = -1


# ---------------------------------------------------------------- binding --

func _on_bound() -> void:
	rules = (definition if definition != null else IdentityEncounterDefinition.new()).sanitized()
	# One seeded roll per run, fixed draw order (chance, then time).
	if context.seed_value != 0:
		rng.seed = context.seed_value ^ String(rules.id).hash()
		route_rng.seed = context.seed_value ^ (String(rules.id) + ":route").hash()
	else:
		rng.randomize()
		route_rng.randomize()
	appear_roll = rng.randf()
	var appear_time := rng.randf_range(rules.appear_min_seconds, rules.appear_max_seconds)
	var valid := rules.is_valid()
	if not valid:
		configuration_error = rules.route_problem() if not rules.route_problem().is_empty() \
			else "Both identities need a blessing with a real effect."
	if appear_roll < rules.appear_chance and valid:
		phase = Phase.DORMANT
		appear_at = appear_time
	else:
		phase = Phase.ABSENT
		appear_at = -1.0
	if valid:
		for enemy_id: String in [rules.defend_enemy_id, rules.ambush_enemy_id]:
			_enemy_defs[enemy_id] = load(IdentityEncounterDefinition.ENEMY_PATH % enemy_id)
	var ui_parent: Node = context.hud.get_parent() if context.hud.get_parent() != null else context.hud
	modal = MODAL_SCRIPT.new()
	modal.name = "IdentityModal"
	add_child(modal)
	modal.setup(context.flow, ui_parent, get_offer_view, choose, cancel_offer, interrupt_channels)
	context.run_state.mutations.identity_changed.connect(_on_identity_changed)


func get_modal() -> EncounterModal:
	return modal


func _exit_tree() -> void:
	if context != null and context.run_state != null \
			and context.run_state.mutations.identity_changed.is_connected(_on_identity_changed):
		context.run_state.mutations.identity_changed.disconnect(_on_identity_changed)


# ------------------------------------------------------------- lifecycle --

func advance(delta: float) -> void:
	# Arena calls every PLAYING frame (before the spawn director).
	if _closed or not is_finite(delta) or delta <= 0.0 or not context.flow.is_playing():
		return
	if phase == Phase.DORMANT and _appearance != null:
		_tick_appearance(delta)
		# An accepted appearance retries the bounded placement every frame
		# (_try_reveal re-checks the area and every blocker) until it reveals.
		if _appearance.is_pending():
			_try_reveal()
	if phase == Phase.ACTIVE:
		_advance_route(delta)
	if phase == Phase.CLAIMED and chest_pending:
		_reserve_chest()
	_update_site()


func on_area_entered(_area: StringName) -> void:
	# Leaving hides the place (completion, placement and route are kept).
	if not is_in_bound_area():
		_hide_objective()
		_hide_telegraphs()
	_update_site()


func allows_boss_advance() -> bool:
	# See BOSS POLICY: the route never holds the scheduled boss.
	return true


func activity_block_reason() -> String:
	# RunEncounter hook: an ACCEPTED route (its waves, telegraphs and ledger)
	# is a scripted combat activity; other encounters defer their own start.
	# A merely revealed, unaccepted wreck blocks nothing.
	if _closed or phase != Phase.ACTIVE or route == null:
		return ""
	return LocText.mark("Finish the caravan route first.")


func on_run_result() -> void:
	# RESULT cancels every transient activity: the frozen offer, pending
	# spawns, telegraphs, prompts and the objective. Live enemies belong to
	# the arena and are freed with it; no late signal can credit anything.
	_closed = true
	model.cancel()
	if route != null:
		route.clear_transient()
	_hide_telegraphs()
	_hide_objective()
	if is_instance_valid(_hint_label):
		_hint_label.visible = false
	if is_instance_valid(_prompt):
		_prompt.visible = false
	if is_instance_valid(_mark_prompt):
		_mark_prompt.visible = false
	if is_instance_valid(_mark_label):
		_mark_label.visible = false


func reserved_points() -> Array[Vector3]:
	# RunEncounter hook: the wreck, the circle and the not yet investigated
	# marks keep other placements (chests, Insight stations) away.
	var points: Array[Vector3] = []
	if not is_instance_valid(site) or not is_in_bound_area() or phase == Phase.ABSENT:
		return points
	points.append(site_point)
	if phase == Phase.REVEALED:
		points.append(circle_center)
		points.append_array(trail_plan)
	elif phase == Phase.ACTIVE and route != null:
		if route.kind == IdentityRouteModel.KIND_DEFEND:
			points.append(circle_center)
		else:
			for index in range(maxi(0, route.investigated), route.waypoints.size()):
				points.append(route.waypoints[index])
	return points


func _try_reveal() -> bool:
	if phase != Phase.DORMANT or not is_in_bound_area() or not reveal_block_reason().is_empty():
		return false
	reveal_attempts += 1
	var found := _find_placement()
	if found.is_empty():
		placement_failures += 1
		return false
	site_point = found.site
	circle_center = found.circle
	site_yaw = float(found.yaw)
	trail_plan.assign(found.trail)
	trail_anchor = found.anchor
	phase = Phase.REVEALED
	# The genuine reveal consumes the accepted appearance (exactly once).
	if _appearance != null and _appearance.is_pending():
		_appearance.consume()
	reveals += 1
	_build_site()
	GameAudio.play_sfx(&"shelter_reveal")
	return true


static func appearance_policy(seconds: float) -> EncounterTimingPolicy:
	# The seeded appearance time as a shared timing policy (see DORMANT,
	# APPEARANCE TIMING): deterministic, measured on the caller's run clock,
	# reached exactly at `seconds` (no tolerance), never a random draw.
	var policy := EncounterTimingPolicy.new()
	policy.kind = EncounterTimingPolicy.Kind.DUE_TIME
	policy.clock = EncounterTimingPolicy.Clock.CALLER
	policy.earliest_seconds = seconds
	policy.threshold_tolerance = 0.0
	return policy.sanitized()


func appearance_timer() -> EncounterTimer:
	# Inspection (tests, debug); null while nothing is scheduled.
	return _appearance


func _arm_appearance(seconds: float) -> void:
	# A fresh timer per scheduled time: re-arming drops an earlier acceptance,
	# exactly like moving the old comparison's threshold did. Its own RNG is
	# seeded 0 and never used (DUE_TIME draws nothing), so the existence /
	# placement stream `rng` keeps its draw order.
	if not is_finite(seconds) or seconds < 0.0:
		_appearance = null
		return
	_appearance = EncounterTimer.new(appearance_policy(seconds), 0)


func _tick_appearance(delta: float) -> void:
	# One PLAYING frame of the DORMANT phase. Eligible only on the bound area;
	# blocked while reveal_block_reason() holds (boss, due boss or win,
	# pending mutation choice). Both are pure queries.
	var here := is_in_bound_area()
	var held := here and not reveal_block_reason().is_empty()
	_appearance.tick_clock(context.elapsed(), delta, here, held)


func reveal_block_reason() -> String:
	# Appearance waits (never forced) while an event owns the space.
	if context.run_state.expired:
		return LocText.mark("The run is over.")
	if _boss_holds():
		return LocText.mark("Finish the boss first")
	# A due Survival win outranks everything else that is "due".
	if bool(context.bosses.survival_requirement_met(context.elapsed())):
		return LocText.mark("Victory is at hand.")
	var schedule: BossSchedule = context.bosses.schedule
	if schedule != null and schedule.is_due(context.elapsed()):
		return LocText.mark("A scheduled boss is arriving first.")
	if context.run_state.mutations.has_pending_choice():
		return LocText.mark("Choose your mutation first.")
	return ""


func block_reason() -> String:
	# The live interaction/confirmation permission ("" = allowed). Rechecked
	# when the card opens AND at confirmation (the route START).
	if context.run_state.expired:
		return LocText.mark("The run is over.")
	var reason := context.interaction_block_reason()
	if not reason.is_empty():
		return reason
	# SCRIPTED ACTIVITY EXCLUSION: another encounter's telegraphed fight (for
	# example a recurring Runner ring) defers opening AND accepting the card;
	# the caravan itself stays revealed and nothing is consumed.
	var activity := context.activity_block_reason(self)
	if not activity.is_empty():
		return activity
	var due := reveal_block_reason()
	if not due.is_empty():
		return due
	return ""


func _boss_holds() -> bool:
	return bool(context.bosses.is_event_active()) or bool(context.bosses.is_boss_alive())


# -------------------------------------------------------------- placement --

func _find_placement() -> Dictionary:
	# See PLACEMENT. {} = no safe spot this frame (retry on a later frame).
	if not is_instance_valid(context.player):
		return {}
	probe.bind(context.player)
	var feet := context.player.global_position
	var bounds := context.areas.get_bounds() if context.areas != null else Rect2()
	var reserved := context.get_reserved_points()
	var budget := probe.queries + PLACEMENT_QUERY_BUDGET
	for _step in range(PLACEMENT_SAMPLES):
		if probe.queries >= budget:
			break
		if _placement_index == 0:
			# A new cycle: one start angle from the existence stream.
			_placement_start = rng.randf() * TAU
			placement_cycles += 1
		var index := _placement_index
		_placement_index = (_placement_index + 1) % PLACEMENT_SAMPLES
		var angle := _placement_start + TAU * float(index) / float(PLACEMENT_SAMPLES)
		var radius := lerpf(rules.place_min_distance, rules.place_max_distance, float(index % 3) * 0.5)
		var candidate := Vector3(feet.x + cos(angle) * radius, feet.y, feet.z + sin(angle) * radius)
		var result := _evaluate_site(candidate, feet, bounds, reserved)
		if not result.is_empty():
			_placement_index = 0
			return result
	return {}


func _evaluate_site(candidate: Vector3, feet: Vector3, bounds: Rect2, reserved: Array) -> Dictionary:
	var bounded := AreaBounds.is_bounded(bounds)
	if bounded and not AreaBounds.contains(bounds, candidate, maxf(PLACEMENT_WALL_MARGIN, WRECK_CLEAR_RADIUS)):
		return {}
	if not _is_clear(candidate, reserved, rules.keep_clear_radius):
		return {}
	var toward := Vector3(feet.x - candidate.x, 0.0, feet.z - candidate.z)
	toward = toward.normalized() if toward.length() > 0.01 else Vector3(0.0, 0.0, 1.0)
	var circle := candidate + toward * rules.defend_offset
	if bounded and not AreaBounds.contains(bounds, circle, rules.defend_radius + 0.5):
		return {}
	var ground: Variant = probe.floor_at(candidate)
	if not (ground is Vector3) or not probe.area_clear(ground, WRECK_CLEAR_RADIUS):
		return {}
	var circle_ground: Variant = probe.floor_at(circle)
	if not (circle_ground is Vector3) or not probe.area_clear(circle_ground, rules.defend_radius + CIRCLE_CLEAR_MARGIN):
		return {}
	if not _circle_has_exits(circle_ground, toward):
		return {}
	var plan := _plan_trail(ground, circle_ground, toward, bounds, reserved)
	if plan.is_empty():
		return {}
	return {"site": ground, "circle": circle_ground, "yaw": atan2(toward.x, toward.z), "trail": plan,
		"anchor": _planned_anchor}


func _circle_has_exits(center: Vector3, toward: Vector3) -> bool:
	# The circle is not a pocket: a player-sized body can leave it in at least
	# CIRCLE_EXITS_NEEDED of three directions (towards the player, both sides).
	var side := Vector3(toward.z, 0.0, -toward.x)
	var reach := rules.defend_radius + CIRCLE_EXIT_LENGTH
	var open := 0
	for direction: Vector3 in [toward, side, -side]:
		if probe.path_clear(center, center + direction * reach, PATH_RADIUS):
			open += 1
			if open >= CIRCLE_EXITS_NEEDED:
				return true
	return false


func _plan_trail(ground: Vector3, circle: Vector3, toward: Vector3, bounds: Rect2, reserved: Array) -> Array[Vector3]:
	# See PLACEMENT: a trail that starts beside one end of the wreck and keeps
	# moving away from it. [] when no try finds a complete, reachable trail.
	var bounded := AreaBounds.is_bounded(bounds)
	for _try in range(TRAIL_TRIES):
		var side := 1.0 if route_rng.randf() < 0.5 else -1.0
		var along := Vector3(toward.z, 0.0, -toward.x) * side
		var anchor := ground + along * (WRECK_HALF_LENGTH + TRAIL_ANCHOR_MARGIN)
		if not probe.path_clear(circle, anchor, PATH_RADIUS):
			continue
		var direction := along.rotated(Vector3.UP, route_rng.randf_range(-0.35, 0.35))
		var previous := anchor
		var last_distance := _flat(anchor, ground)
		var points: Array[Vector3] = []
		for index in range(rules.trail_points):
			var step := lerpf(rules.trail_step_min, rules.trail_step_max, route_rng.randf())
			if index == 0:
				step = maxf(2.5, step - TRAIL_ANCHOR_MARGIN)
			else:
				direction = direction.rotated(Vector3.UP, route_rng.randf_range(-TRAIL_TURN, TRAIL_TURN))
			var candidate := previous + direction * step
			candidate.y = ground.y
			var mark: Variant = _validate_mark(candidate, previous, ground, last_distance, bounded, bounds, reserved)
			if not (mark is Vector3):
				points.clear()
				break
			points.append(mark)
			last_distance = _flat(mark, ground)
			previous = mark
		if points.size() == rules.trail_points:
			_planned_anchor = anchor
			return points
	return []


func _validate_mark(candidate: Vector3, previous: Vector3, wreck: Vector3, last_distance: float, bounded: bool,
		bounds: Rect2, reserved: Array) -> Variant:
	# One trail mark: inside the area, away from other event spaces and from
	# the wreck, farther from the wreck than the previous mark, on floor, clear
	# around it and reachable in a straight line from the previous point.
	if bounded and not AreaBounds.contains(bounds, candidate, SPAWN_WALL_MARGIN):
		return null
	if not _is_clear(candidate, reserved, WAYPOINT_KEEP_CLEAR):
		return null
	var distance := _flat(candidate, wreck)
	if distance < WRECK_CLEAR_RADIUS + 1.0 or distance <= last_distance:
		return null
	var mark: Variant = probe.floor_at(candidate)
	if not (mark is Vector3) or not probe.area_clear(mark, WAYPOINT_CLEARANCE):
		return null
	if not probe.path_clear(previous, mark, PATH_RADIUS):
		return null
	return mark


func _is_clear(point: Vector3, reserved: Array, radius: float) -> bool:
	for other: Variant in reserved:
		if other is Vector3:
			var offset: Vector3 = point - (other as Vector3)
			if Vector2(offset.x, offset.z).length() < radius:
				return false
	return true


func _foreign_reserved() -> Array:
	# Reserved event spaces of everything EXCEPT this encounter itself.
	var own := reserved_points()
	var result: Array = []
	for point: Variant in context.get_reserved_points():
		if not (point is Vector3):
			continue
		var mine := false
		for item in own:
			if (point as Vector3).is_equal_approx(item):
				mine = true
				break
		if not mine:
			result.append(point)
	return result


static func _flat(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()


# ------------------------------------------------------------ interaction --

func _unhandled_input(event: InputEvent) -> void:
	# The deliberate `interact` action, exactly like Insight sites: GUI
	# controls receive the event first; echoes and a button still held from
	# closing a modal cannot reopen the card or investigate twice. Reward
	# chests are composed later and receive the press first.
	if event.is_echo() or not event.is_action_pressed(&"interact"):
		return
	if GameInput.is_suppressed(&"interact"):
		return
	if try_interaction():
		get_viewport().set_input_as_handled()


func is_player_in_reach() -> bool:
	if phase != Phase.REVEALED or not is_instance_valid(context.player):
		return false
	return _flat(context.player.global_position, site_point) <= rules.interact_radius


func try_interaction(from_debug: bool = false) -> bool:
	if _closed or context.flow == null or not context.flow.is_playing():
		return false
	if not is_in_bound_area() or (from_debug and not context.debug_enabled):
		return false
	var actor := context.player
	if not from_debug and (actor.debug_pointer_blocked or actor.debug_typing \
			or get_viewport().gui_get_focus_owner() != null):
		return false
	if phase == Phase.ACTIVE:
		return _try_investigate()
	if phase != Phase.REVEALED or not is_player_in_reach():
		return false
	var reason := block_reason()
	if not reason.is_empty():
		interactions_refused += 1
		context.hud.show_toast(LocText.msg(reason))
		return false
	if not model.create_offer(rules, context.run_state, context.current_area(), site_point, actor.global_position):
		return false
	if not bool(context.request_modal.call(modal)):
		model.cancel()
		return false
	offers_opened += 1
	return true


func interrupt_channels() -> void:
	if context.interrupt_channels.is_valid():
		context.interrupt_channels.call()


func cancel_offer() -> void:
	model.cancel()


func get_offer_view() -> Dictionary:
	# The frozen offer as LocText descriptors (rendered by the card in the
	# current language). Empty when there is nothing to show.
	if not model.has_offer():
		return {}
	var identity := StringName(model.pending.get("identity", IdentityEncounterModel.HUMAN))
	var info: Array = [LocText.msg(rules.text_for(identity))]
	if bool(model.pending.get("hint", false)) and not rules.hint_for(identity).is_empty():
		info.append(LocText.msg(rules.hint_for(identity)))
	if not rules.task_for(identity).is_empty():
		info.append(LocText.msg(rules.task_for(identity), {"seconds": roundi(rules.defend_seconds),
			"count": rules.trail_points}))
	info.append(LocText.msg("The run is paused."))
	return {"heading": rules.display_name, "info": info, "options": _options(identity), "token": model.token,
		"identity": identity}


func _options(identity: StringName) -> Array:
	var blessing := rules.blessing_for(identity)
	var permission := block_reason()
	var enabled := model.can_claim(rules, context.run_state, context.current_area(), context.player.global_position)
	var lines: Array = [LocText.msg("Starting grants nothing yet. On success, a reward chest appears:")]
	lines.append_array(RewardChestController.describe({"levels": rules.chest_levels, "cures": rules.chest_cures}))
	if blessing != null:
		lines.append(LocText.msg("Opening it also grants {blessing}: {effect}",
			{"blessing": LocText.msg(blessing.display_name), "effect": blessing.describe_effect_msg()}))
		var preview := OasisRewardModel.preview_msg(blessing, _preview_context())
		if not preview.is_empty():
			lines.append(preview)
		var detail := OasisRewardModel.detail_msg(blessing, context.run_state)
		if not detail.is_empty():
			lines.append(detail)
		var current := context.blessings
		if current != null and current.is_active():
			# The shared slot's own wording (refresh, or replace a time-based
			# or charge-based blessing), applied only when the chest is opened.
			var replacement := current.replacement_msg(blessing)
			if not replacement.is_empty():
				lines.append(LocText.msg("When you open the chest: {change}", {"change": replacement}))
		lines.append(LocText.msg("Once per run."))
	if not enabled:
		lines = [LocText.msg("Unavailable: already taken or out of reach.")]
	elif not permission.is_empty():
		enabled = false
		lines = [LocText.msg("Unavailable right now."), LocText.msg(permission)]
	return [
		{"kind": IdentityEncounterModel.ACCEPT, "title": LocText.msg(rules.accept_for(identity)), "lines": lines,
			"enabled": enabled},
		{"kind": IdentityEncounterModel.LEAVE, "title": LocText.msg(rules.leave_title),
			"lines": [LocText.msg(rules.leave_text)], "enabled": true},
	]


func _preview_context() -> Dictionary:
	# Every "before" is UNBLESSED, so a running blessing never compounds.
	var actor := context.player
	# Permanent base (character x skill tree, Player.get_base_walk_speed).
	var speed: float = actor.get_base_walk_speed() * context.run_state.mutations.multiplier(&"move_multiplier")
	var preview := {"walk_speed": speed, "hit_immunity": context.run_state.get_unblessed_hit_immunity()}
	if actor.has_method(&"get_unblessed_stats"):
		var stats: WeaponStats = actor.get_unblessed_stats()
		if stats != null:
			# The shown direct per-hit damage (an unconditional trait included).
			preview["damage"] = stats.shown_damage()
	return preview


func choose(offer_token: int, kind: StringName) -> void:
	# The card's single submission. Every rule is checked again here, in
	# this same call, right before the START reservation.
	if modal == null or not modal.is_modal_active():
		choice_rejections += 1
		return
	var result := model.claim(offer_token, kind, rules, context.run_state, context.current_area(),
		context.player.global_position, block_reason())
	if not bool(result.get("ok", false)):
		choice_rejections += 1
		if bool(result.get("stale", false)):
			model.refresh_identity(rules, context.run_state)
		_present()
		return
	if bool(result.get("left", false)):
		GameAudio.play_sfx(&"ui_back")
		modal.finish_choice()
		return
	_start_route(StringName(result.get("identity", IdentityEncounterModel.HUMAN)))
	modal.finish_choice()


func _present() -> void:
	if modal != null:
		modal.present()


func _on_identity_changed() -> void:
	# A changed identity redraws an open card with a new token (the old one
	# can never start anything); a started route keeps its frozen identity.
	if model.has_offer() and model.refresh_identity(rules, context.run_state):
		if modal != null and modal.is_modal_active():
			_present()
	_update_site()


# ----------------------------------------------------------------- routes --

func _start_route(identity: StringName) -> void:
	# The model already holds the START reservation. Nothing is granted here.
	phase = Phase.ACTIVE
	routes_started += 1
	if identity == IdentityEncounterModel.HUMAN:
		route = IdentityRouteModel.defend(rules.defend_seconds, rules.defend_wave_counts, rules.defend_wave_at,
			rules.defend_enemy_id)
		if _wreck != null and _wreck.has_method(&"set_lantern_lit"):
			_wreck.call(&"set_lantern_lit", true)
		context.hud.show_toast(LocText.msg("The lantern is lit. Stay inside its circle!"))
	else:
		route = IdentityRouteModel.trail(trail_plan, rules.ambush_count, rules.ambush_enemy_id)
		_build_marks()
		context.hud.show_toast(LocText.msg("You pick up the blood trail. Find the first mark."))
	_build_telegraphs()
	GameAudio.play_sfx(&"ui_confirm")
	_update_site()


func _advance_route(delta: float) -> void:
	if route == null or _closed:
		return
	if not is_in_bound_area():
		# Off-area: frozen (ownership and progress stay; travel clean-up
		# removals are requeued, never credited).
		_requeue_missing()
		_hide_objective()
		_hide_telegraphs()
		return
	probe.bind(context.player)
	_requeue_missing()
	if _boss_holds():
		_hide_telegraphs()
		_show_objective(true)
		return
	if route.kind == IdentityRouteModel.KIND_DEFEND:
		route.credit(delta, is_player_in_circle())
	else:
		_validate_current_mark()
	for wave in route.due_waves():
		if route.start_wave(wave, rules.telegraph_seconds) > 0 and route.kind == IdentityRouteModel.KIND_TRAIL:
			context.hud.show_toast(LocText.msg("Ambush! Defeat every attacker."))
			GameAudio.play_sfx(&"boss_warning")
	_place_pending()
	_admit(delta)
	_update_telegraphs()
	if route.is_success():
		_complete_route()
		return
	_show_objective(false)


func is_player_in_circle() -> bool:
	if route == null or route.kind != IdentityRouteModel.KIND_DEFEND or not is_instance_valid(context.player):
		return false
	return _flat(context.player.global_position, circle_center) <= rules.defend_radius


func _objective_center() -> Vector3:
	if route != null and route.kind == IdentityRouteModel.KIND_TRAIL:
		var last: Variant = route.last_waypoint()
		if last is Vector3:
			return last
	return circle_center


func _requeue_missing() -> void:
	# A tracked actor that left the tree WITHOUT a genuine death (see ENEMY
	# ADMISSION) returns to the queue. Bounded by the live ledger.
	for id: int in route.live.keys():
		var entry: Dictionary = route.live[id]
		var enemy: Node3D = (entry.node as WeakRef).get_ref() as Node3D
		if enemy == null or not is_instance_valid(enemy) or not enemy.is_inside_tree() \
				or enemy.is_queued_for_deletion():
			route.requeue(id, rules.telegraph_seconds)


func _place_pending() -> void:
	# At most SPAWN_POINTS_PER_FRAME new telegraph points per frame, only for
	# the first TELEGRAPH_POOL queued entries (bounded markers).
	var placed := 0
	var used: Array = []
	for index in range(mini(route.pending.size(), TELEGRAPH_POOL)):
		var entry: Dictionary = route.pending[index]
		if entry.point is Vector3:
			used.append(entry.point)
	for index in range(mini(route.pending.size(), TELEGRAPH_POOL)):
		if placed >= SPAWN_POINTS_PER_FRAME:
			break
		var entry: Dictionary = route.pending[index]
		if entry.point is Vector3:
			continue
		var point: Variant = _find_spawn_point(used)
		placed += 1
		if point is Vector3:
			entry.point = point
			entry.telegraph = rules.telegraph_seconds
			used.append(point)
		else:
			route.placement_retries += 1


func _find_spawn_point(used: Array) -> Variant:
	# One bounded search (SPAWN_SAMPLES candidates) on the ring around the
	# objective centre; null = try again on a later frame.
	var center := _objective_center()
	var feet := context.player.global_position
	var bounds := context.areas.get_bounds() if context.areas != null else Rect2()
	var bounded := AreaBounds.is_bounded(bounds)
	for _sample in range(SPAWN_SAMPLES):
		var angle := route_rng.randf() * TAU
		var radius := route_rng.randf_range(rules.spawn_ring_min, rules.spawn_ring_max)
		var candidate := Vector3(center.x + cos(angle) * radius, center.y, center.z + sin(angle) * radius)
		if bounded and not AreaBounds.contains(bounds, candidate, SPAWN_WALL_MARGIN):
			continue
		if _flat(candidate, feet) < rules.spawn_player_clearance:
			continue
		if not _is_clear(candidate, used, SPAWN_SPACING):
			continue
		var ground: Variant = probe.floor_at(candidate)
		if ground is Vector3 and probe.area_clear(ground, SPAWN_PROBE_RADIUS):
			return ground
	return null


func _admit(delta: float) -> void:
	# Telegraph countdown, then at most SPAWN_BATCH spawns per frame through
	# the director (hard live cap; a full arena only delays admission).
	for slot in range(mini(route.pending.size(), TELEGRAPH_POOL)):
		var warned: Dictionary = route.pending[slot]
		if warned.point is Vector3:
			warned.telegraph = maxf(0.0, float(warned.telegraph) - delta)
	var spawned := 0
	var cursor := 0
	while cursor < mini(route.pending.size(), TELEGRAPH_POOL) and spawned < SPAWN_BATCH:
		var entry: Dictionary = route.pending[cursor]
		if not (entry.point is Vector3) or float(entry.telegraph) > 0.0:
			cursor += 1
			continue
		var point: Vector3 = entry.point
		# The player may have stepped onto the warned spot, or something may
		# stand there now: warn again somewhere safe instead.
		if _flat(point, context.player.global_position) < rules.spawn_player_clearance * 0.75 \
				or not probe.area_clear(point, SPAWN_PROBE_RADIUS):
			entry.point = null
			cursor += 1
			continue
		var enemy := _spawn_enemy(point)
		if enemy == null:
			# The live cap is full (or the director refused): wait, evict nothing.
			route.cap_waits += 1
			break
		route.pending.remove_at(cursor)
		route.note_spawned(entry, enemy.get_instance_id(), enemy)
		enemy.connect("defeated", _on_route_enemy_defeated)
		spawned += 1
		spawned_total += 1


func _spawn_enemy(point: Vector3) -> Node3D:
	var enemy_definition: EnemyDefinition = _enemy_defs.get(route.enemy_id, null)
	if enemy_definition == null or context.director == null:
		return null
	var modifiers := {}
	var budget: SpawnBudget = context.director.model
	if budget != null:
		var elapsed := context.elapsed()
		modifiers = {"health_multiplier": budget.health_multiplier(elapsed),
			"xp_reward": budget.xp_for(enemy_definition.xp_reward, elapsed, false)}
	return context.director.spawn_definition(enemy_definition, modifiers, point)


func _on_route_enemy_defeated(enemy: Node3D) -> void:
	# The Arena's kill pipeline is connected first (XP shard, drops, stats).
	# Only a GENUINE, accepted death leaves the ledger as a kill.
	if _closed or route == null or not context.flow.accepts_same_frame_events():
		return
	route.note_defeated(enemy.get_instance_id())


func _try_investigate() -> bool:
	# The real `interact` press at the CURRENT mark (see ROUTES).
	if route == null or route.kind != IdentityRouteModel.KIND_TRAIL:
		return false
	var index := route.current_waypoint()
	if index < 0 or _flat(context.player.global_position, route.waypoints[index]) > rules.trail_interact_radius:
		return false
	var reason := _route_block_reason()
	if not reason.is_empty():
		interactions_refused += 1
		context.hud.show_toast(LocText.msg(reason))
		return false
	if not route.investigate(index):
		return false
	investigations += 1
	GameAudio.play_sfx(&"shelter_reveal")
	if route.current_waypoint() >= 0:
		context.hud.show_toast(LocText.msg("Fresh blood. The trail leads on."))
	else:
		context.hud.show_toast(LocText.msg("The trail ends here. Something stirs in the sand..."))
	_refresh_marks()
	return true


func _route_block_reason() -> String:
	if context.run_state.expired:
		return LocText.mark("The run is over.")
	if _boss_holds():
		return LocText.mark("Finish the boss first")
	return context.interaction_block_reason()


func _validate_current_mark() -> void:
	# The current mark is re-checked once when it becomes current; an
	# obstructed one moves to a nearby safe point (bounded per frame). The
	# route never advances past an unreachable mark by itself.
	var index := route.current_waypoint()
	if index < 0 or index >= _mark_validated.size() or _mark_validated[index]:
		return
	var point: Vector3 = route.waypoints[index]
	var ground: Variant = probe.floor_at(point)
	if ground is Vector3 and probe.area_clear(ground, WAYPOINT_CLEARANCE):
		_mark_validated[index] = true
		return
	var previous := trail_anchor if index == 0 else route.waypoints[index - 1]
	var reserved := _foreign_reserved()
	for _sample in range(WAYPOINT_RETRY_SAMPLES):
		var angle := route_rng.randf() * TAU
		var candidate := point + Vector3(cos(angle), 0.0, sin(angle)) * route_rng.randf_range(1.0, 3.0)
		var mark: Variant = _validate_mark(candidate, previous, site_point, 0.0, AreaBounds.is_bounded(
			context.areas.get_bounds()), context.areas.get_bounds(), reserved)
		if mark is Vector3 and route.replace_waypoint(index, mark):
			_mark_validated[index] = true
			_move_mark(index, mark)
			return
	route.placement_retries += 1


func _complete_route() -> void:
	# See REWARD ORDER.
	if route == null or not route.is_success() or not model.complete():
		return
	phase = Phase.CLAIMED
	reward_identity = model.completed_identity
	completion_origin = site_point
	var last: Variant = route.last_waypoint()
	if route.kind == IdentityRouteModel.KIND_TRAIL and last is Vector3:
		completion_origin = last
	_hide_objective()
	_hide_telegraphs()
	GameAudio.play_sfx(&"shelter_claim")
	if route.kind == IdentityRouteModel.KIND_DEFEND:
		context.hud.show_toast(LocText.msg("The last light held. A reward chest waits by the wagon."))
	else:
		context.hud.show_toast(LocText.msg("The trail is avenged. A reward chest waits at the last mark."))
	if rules.milestone_id != &"":
		milestones_sent += 1
		commit_milestone(rules.milestone_id, reward_identity)
	_reserve_chest()
	_update_site()


func chest_key() -> String:
	return CHEST_KEY_PREFIX + String(rules.milestone_id if rules.milestone_id != &"" else rules.id)


func _reserve_chest() -> void:
	# ONE ledger reservation (see REWARD ORDER); retried while refused.
	var chests := context.reward_chests
	if chests == null:
		chest_pending = false
		reward_result = &"no_chest_owner"
		return
	if chests.model.has_key(chest_key()):
		chest_pending = false
		return
	var id := chests.request_chest({"key": chest_key(), "source": &"identity_route", "origin": completion_origin,
		"area": area_id if area_id != &"" else context.current_area(),
		"reward": {"levels": rules.chest_levels, "cures": rules.chest_cures,
			"cure_source": CureEconomyModel.SOURCE_CHALLENGE,
			# Explicitly UNQUALIFIED for Insight (RunState CHOICE PROVENANCE).
			"level_source": CHEST_LEVEL_SOURCE, "insight_eligible": false,
			"blessing": rules.blessing_for(reward_identity)}})
	if id > 0:
		chest_id = id
		chest_pending = false
		rewards_granted += 1
		reward_result = &"chest_reserved"
	else:
		chest_pending = true
		chest_retries += 1


# -------------------------------------------------------------- objective --

func _show_objective(boss_paused: bool) -> void:
	# The generic HUD objective line + bar (see run_hud.gd update_timed_event;
	# Endless composes no timeline, so the region is free).
	if route == null:
		return
	var line: Dictionary = {}
	var ratio := 0.0
	var feet := context.player.global_position
	if route.kind == IdentityRouteModel.KIND_DEFEND:
		ratio = route.credit_ratio()
		var seconds := {"seconds": floori(route.credited + 0.0001), "total": roundi(route.total_seconds)}
		if boss_paused:
			line = LocText.msg("The lantern circle waits until the boss is gone.")
		elif route.remaining_seconds() <= 0.0:
			line = LocText.msg("The lantern holds. Defeat the last attackers: {count}",
				{"count": route.remaining_enemies()})
		elif is_player_in_circle():
			line = LocText.msg("Hold the lantern circle: {seconds} / {total} s", seconds)
		else:
			seconds["distance"] = roundi(_flat(feet, circle_center))
			line = LocText.msg("Return to the lantern circle ({distance}m): {seconds} / {total} s", seconds)
	else:
		var count := route.waypoints.size()
		ratio = float(route.investigated) / float(maxi(1, count))
		var index := route.current_waypoint()
		if boss_paused:
			line = LocText.msg("The trail waits until the boss is gone.")
		elif index < 0:
			line = LocText.msg("Ambush! Attackers left: {count}", {"count": route.remaining_enemies()})
		else:
			line = LocText.msg("Blood trail: mark {index} / {count} ({distance}m)", {"index": index + 1,
				"count": count, "distance": roundi(_flat(feet, route.waypoints[index]))})
	context.hud.update_timed_event(null, [line], ratio)
	_objective_shown = true


func _hide_objective() -> void:
	if _objective_shown and context != null and context.hud != null:
		context.hud.update_timed_event(null, [], -1.0)
	_objective_shown = false


# ------------------------------------------------------------------ site --

func _update_site() -> void:
	if not is_instance_valid(site):
		return
	var here := is_in_bound_area()
	site.visible = here
	# The wreck's obstacle exists only in its own area (toggled on change).
	if _obstacle_state != int(here) and _wreck != null and _wreck.has_method(&"set_obstacle_enabled"):
		_obstacle_state = int(here)
		_wreck.call(&"set_obstacle_enabled", here)
	if is_instance_valid(_circle):
		_circle.visible = here and phase == Phase.ACTIVE and route != null \
			and route.kind == IdentityRouteModel.KIND_DEFEND
		if _circle.visible:
			var ring_material := _circle_inside_material if is_player_in_circle() else _circle_outside_material
			if _circle_ring.material_override != ring_material:
				_circle_ring.material_override = ring_material
	_refresh_marks()
	if not here or _hint_label == null:
		if _hint_label != null:
			_hint_label.visible = false
		if _prompt != null:
			_prompt.visible = false
		return
	var distance := 1000.0
	if is_instance_valid(context.player):
		distance = _flat(context.player.global_position, site_point)
	_hint_label.visible = distance <= HINT_RANGE and context.flow.is_playing() and not _closed
	# See WORLD PROMPT: glyph when actionable, the reason as text when blocked.
	var text := LocText.translate(rules.display_name)
	var actionable := false
	if phase == Phase.REVEALED and distance <= rules.interact_radius:
		var reason := block_reason()
		if reason.is_empty():
			actionable = true
		else:
			text += "\n" + LocText.translate(reason)
	if _hint_label.text != text:
		_hint_label.text = text
	if _prompt != null:
		_prompt.visible = actionable and _hint_label.visible
	if phase == Phase.REVEALED and not _noticed and distance <= NOTICE_RANGE and context.flow.is_playing():
		_noticed = true
		if not rules.reveal_notice.is_empty():
			context.hud.show_toast(LocText.msg(rules.reveal_notice))


func _build_site() -> void:
	# The wreck (CaravanWreck placeholder or the authored site_scene), the
	# identity detail branches (InsightVisibility, cosmetic), the hint label
	# and the Examine prompt, plus the (hidden) defend circle. No reward code
	# lives under the visuals; the wreck's only collider is its obstacle box.
	site = Node3D.new()
	site.name = "Site"
	site.top_level = true
	add_child(site)
	site.global_position = site_point
	var yaw_root := Node3D.new()
	yaw_root.name = "Oriented"
	yaw_root.rotation.y = site_yaw
	site.add_child(yaw_root)
	_wreck = null
	if rules.site_scene != null:
		var custom := rules.site_scene.instantiate()
		if custom is Node3D:
			_wreck = custom as Node3D
		elif custom != null:
			custom.free()
	if _wreck == null:
		_wreck = CaravanWreck.new()
	_wreck.name = "Wreck"
	yaw_root.add_child(_wreck)
	_build_details(yaw_root)
	_hint_label = Label3D.new()
	_hint_label.name = "Hint"
	_hint_label.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_hint_label.position.y = PROMPT_HEIGHT
	_hint_label.pixel_size = LABEL_PIXEL_SIZE
	_hint_label.vertical_alignment = VERTICAL_ALIGNMENT_BOTTOM
	_hint_label.offset = Vector2(0.0, (WorldPrompt.half_height() + LABEL_GAP) / LABEL_PIXEL_SIZE)
	_hint_label.font_size = 28
	_hint_label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	_hint_label.modulate = Color(1.0, 0.9, 0.7)
	_hint_label.visible = false
	site.add_child(_hint_label)
	# The verb is WorldPrompt's default source message "Examine".
	_prompt = WorldPrompt.new()
	_prompt.name = "InteractionPrompt"
	_prompt.position.y = PROMPT_HEIGHT
	_prompt.visible = false
	site.add_child(_prompt)
	_build_circle()
	_update_site()


func _build_details(parent: Node3D) -> void:
	# Identity details (InsightVisibility with rank 0; purely cosmetic): human
	# remnants by the lantern for a Human, a fresh organic smear towards the
	# trail for a mutated survivor, Insight tallies on the tailboard.
	_details = Node3D.new()
	_details.name = "IdentityDetails"
	parent.add_child(_details)
	var human := InsightVisibility.new()
	human.name = "HumanRemnants"
	human.required_rank = 0
	human.required_identity = "human"
	_details.add_child(human)
	human.bind(context.run_state.insight, context.run_state.mutations)
	_part(human, SharedGeometry.box(Vector3(0.36, 0.02, 0.26)), Vector3(0.3, 0.03, 1.55), _material(Color(0.92, 0.9, 0.82)))
	_part(human, SharedGeometry.box(Vector3(0.24, 0.16, 0.16)), Vector3(-0.2, 0.08, 1.4), _material(Color(0.45, 0.45, 0.5)))
	var mutated := InsightVisibility.new()
	mutated.name = "OrganicTrail"
	mutated.required_rank = 0
	mutated.required_identity = "mutated"
	_details.add_child(mutated)
	mutated.bind(context.run_state.insight, context.run_state.mutations)
	var smear_material := _material(Color(MUTATED_COLOR.r, MUTATED_COLOR.g, MUTATED_COLOR.b, 0.75), true)
	# The smears point to the end of the wreck where the trail begins.
	var local_x := Vector3(cos(site_yaw), 0.0, -sin(site_yaw))
	var trail_side := 1.0 if (trail_anchor - site_point).dot(local_x) >= 0.0 else -1.0
	for step in range(5):
		var smear := _part(mutated, SharedGeometry.box(Vector3(0.45, 0.02, 0.32)),
			Vector3(trail_side * (WRECK_HALF_LENGTH + 0.3 + float(step) * 0.6), 0.03,
				0.9 + sin(float(step) * 1.1) * 0.3), smear_material)
		smear.rotation.y = sin(float(step) * 1.3) * 0.5
	var insight := InsightVisibility.new()
	insight.name = "InsightTallies"
	insight.required_rank = maxi(1, rules.hint_rank)
	_details.add_child(insight)
	insight.bind(context.run_state.insight, context.run_state.mutations)
	for tally in range(4):
		_part(insight, SharedGeometry.box(Vector3(0.02, 0.22, 0.03)), Vector3(-WRECK_HALF_LENGTH - 0.02, 0.55,
			-0.2 + 0.06 * float(tally)), _material(Color(0.3, 0.85, 0.95, 0.8), true))


func _build_circle() -> void:
	# The clearly marked defend circle: a bright ring and a faint disc on the
	# sand (shown only while the Human route runs; brighter while inside).
	_circle = Node3D.new()
	_circle.name = "LanternCircle"
	_circle.top_level = true
	add_child(_circle)
	_circle.global_position = circle_center + Vector3(0.0, 0.04, 0.0)
	_circle_inside_material = _material(CIRCLE_INSIDE_COLOR, true)
	_circle_outside_material = _material(CIRCLE_OUTSIDE_COLOR, true)
	var radius := rules.defend_radius
	_circle_ring = _part(_circle, SharedGeometry.torus(radius - 0.12, radius, 6, 48), Vector3.ZERO,
		_circle_outside_material)
	_circle_ring.name = "Ring"
	_circle_ring.scale = Vector3(1.0, 0.25, 1.0)
	var disc := _part(_circle, SharedGeometry.cylinder(radius, radius, 0.01, 40), Vector3(0.0, -0.02, 0.0),
		_material(Color(HUMAN_COLOR.r, HUMAN_COLOR.g, HUMAN_COLOR.b, 0.1), true))
	disc.name = "Disc"
	_circle.visible = false


func _build_marks() -> void:
	# The trail marks (blood and torn tissue on the sand). Investigated marks
	# stay (dried), the current one carries a pulsing ring, its label and the
	# live Investigate prompt; future marks are hidden until they are next.
	_blood_material = _material(BLOOD_COLOR)
	_tissue_material = _material(TISSUE_COLOR)
	_dried_material = _material(DRIED_COLOR)
	_mark_validated.clear()
	for index in range(route.waypoints.size()):
		var node := Node3D.new()
		node.name = "TrailMark%d" % index
		node.top_level = true
		add_child(node)
		node.global_position = route.waypoints[index]
		var blood := Node3D.new()
		blood.name = "Blood"
		node.add_child(blood)
		for drop in range(4):
			var angle := float(drop) * 1.7 + float(index)
			var splash := _part(blood, SharedGeometry.sphere(0.22, 0.44), Vector3(cos(angle) * 0.35, 0.02,
				sin(angle) * 0.3), _blood_material)
			splash.scale = Vector3(1.3 - 0.2 * float(drop), 0.12, 1.0)
		var lump := _part(blood, SharedGeometry.sphere(0.18, 0.36), Vector3(0.1, 0.08, -0.1), _tissue_material)
		lump.name = "Tissue"
		lump.scale = Vector3(1.2, 0.55, 0.9)
		var ring := _part(node, SharedGeometry.torus(0.55, 0.7, 6, 24), Vector3(0.0, 0.05, 0.0),
			_material(Color(MUTATED_COLOR.r, MUTATED_COLOR.g, MUTATED_COLOR.b, 0.9), true))
		ring.name = "Marker"
		ring.scale = Vector3(1.0, 0.3, 1.0)
		PixelShadows.add_to(node, Vector2(1.0, 0.8))
		node.visible = false
		_marks.append(node)
		_mark_validated.append(false)
	_mark_label = Label3D.new()
	_mark_label.name = "MarkHint"
	_mark_label.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_mark_label.top_level = true
	_mark_label.pixel_size = LABEL_PIXEL_SIZE
	_mark_label.vertical_alignment = VERTICAL_ALIGNMENT_BOTTOM
	_mark_label.offset = Vector2(0.0, (WorldPrompt.half_height() + LABEL_GAP) / LABEL_PIXEL_SIZE)
	_mark_label.font_size = 28
	_mark_label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	_mark_label.modulate = Color(0.85, 1.0, 0.7)
	_mark_label.visible = false
	add_child(_mark_label)
	_mark_prompt = WorldPrompt.new()
	_mark_prompt.name = "MarkPrompt"
	_mark_prompt.verb = LocText.mark("Investigate")
	_mark_prompt.top_level = true
	_mark_prompt.visible = false
	add_child(_mark_prompt)
	_refresh_marks()


func _move_mark(index: int, point: Vector3) -> void:
	if index >= 0 and index < _marks.size():
		_marks[index].global_position = point


func _refresh_marks() -> void:
	if _marks.is_empty() or route == null:
		return
	var here := is_in_bound_area()
	var current := route.current_waypoint() if phase == Phase.ACTIVE else -1
	for index in range(_marks.size()):
		var node := _marks[index]
		var done := index < route.investigated
		node.visible = here and (done or index == current)
		(node.get_node(^"Marker") as Node3D).visible = index == current
		var blood := node.get_node(^"Blood") as Node3D
		for child in blood.get_children():
			var piece := child as MeshInstance3D
			if piece == null:
				continue
			var wanted := _blood_material
			if done:
				wanted = _dried_material
			elif String(piece.name) == "Tissue":
				wanted = _tissue_material
			if piece.material_override != wanted:
				piece.material_override = wanted
	var show_prompt := false
	if here and current >= 0 and not _closed:
		var point := route.waypoints[current]
		var distance := _flat(context.player.global_position, point)
		_mark_label.global_position = point + Vector3(0.0, MARK_PROMPT_HEIGHT, 0.0)
		_mark_prompt.global_position = point + Vector3(0.0, MARK_PROMPT_HEIGHT, 0.0)
		_mark_label.visible = distance <= HINT_RANGE and context.flow.is_playing()
		var text := LocText.tr_format("Blood mark {index} / {count}", {"index": current + 1,
			"count": route.waypoints.size()})
		var actionable := distance <= rules.trail_interact_radius
		if actionable:
			var reason := _route_block_reason()
			if not reason.is_empty():
				actionable = false
				text += "\n" + LocText.translate(reason)
		if _mark_label.text != text:
			_mark_label.text = text
		show_prompt = actionable and _mark_label.visible
	else:
		_mark_label.visible = false
	_mark_prompt.visible = show_prompt


func _build_telegraphs() -> void:
	# A bounded pool of spawn warnings (one shared mesh and material).
	if not _telegraphs.is_empty():
		return
	var mesh := SharedGeometry.torus(0.42, 0.62, 6, 20)
	var material := _material(TELEGRAPH_COLOR, true)
	for index in range(TELEGRAPH_POOL):
		var marker := MeshInstance3D.new()
		marker.name = "Telegraph%d" % index
		marker.mesh = mesh
		marker.material_override = material
		marker.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		marker.top_level = true
		marker.visible = false
		add_child(marker)
		_telegraphs.append(marker)


func _update_telegraphs() -> void:
	var shown := 0
	if route != null:
		for index in range(mini(route.pending.size(), TELEGRAPH_POOL)):
			var entry: Dictionary = route.pending[index]
			if not (entry.point is Vector3) or shown >= _telegraphs.size():
				continue
			var marker := _telegraphs[shown]
			marker.global_position = (entry.point as Vector3) + Vector3(0.0, 0.06, 0.0)
			var progress := 1.0 - clampf(float(entry.telegraph) / maxf(rules.telegraph_seconds, 0.01), 0.0, 1.0)
			marker.scale = Vector3(0.6 + 0.6 * progress, 0.3, 0.6 + 0.6 * progress)
			marker.visible = true
			shown += 1
	for index in range(shown, _telegraphs.size()):
		_telegraphs[index].visible = false


func _hide_telegraphs() -> void:
	for marker in _telegraphs:
		marker.visible = false


func is_site_visible() -> bool:
	return is_instance_valid(site) and site.is_visible_in_tree()


func get_prompt() -> WorldPrompt:
	# The live interact glyph of the site (see WORLD PROMPT); null before reveal.
	return _prompt if is_instance_valid(_prompt) else null


func get_mark_prompt() -> WorldPrompt:
	return _mark_prompt if is_instance_valid(_mark_prompt) else null


func get_wreck() -> Node3D:
	return _wreck


func get_circle() -> Node3D:
	return _circle if is_instance_valid(_circle) else null


func get_marks() -> Array[Node3D]:
	return _marks


func get_telegraph_count() -> int:
	var count := 0
	for marker in _telegraphs:
		if marker.visible:
			count += 1
	return count


func get_approach_point() -> Vector3:
	# A walkable spot in reach of the card, on the circle side of the wreck
	# (never inside its obstacle box).
	var toward := Vector3(sin(site_yaw), 0.0, cos(site_yaw))
	return site_point + toward * (WRECK_HALF_WIDTH + 1.05)


func _material(color: Color, unshaded: bool = false) -> StandardMaterial3D:
	var material := StandardMaterial3D.new()
	material.albedo_color = color
	if color.a < 0.999:
		material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	if unshaded:
		material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	return material


static func _part(parent: Node3D, shape: Mesh, offset: Vector3, material: Material) -> MeshInstance3D:
	var part := MeshInstance3D.new()
	part.mesh = shape
	part.material_override = material
	part.position = offset
	part.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(part)
	return part


# ----------------------------------------------------------------- debug --

func debug_reveal() -> bool:
	# Fixture-only: make the place appear NOW through the real placement and
	# blockers (an ABSENT roll is overridden for this fixture run only; an
	# invalid configuration never is).
	if not context.debug_enabled or (phase != Phase.DORMANT and phase != Phase.ABSENT):
		return false
	if phase == Phase.ABSENT:
		if not rules.is_valid():
			return false
		phase = Phase.DORMANT
	debug_forced = true
	# Re-armed at the current time and accepted at once (fixture only: the
	# timer's explicit debug acceptance; no roll, no random draw). A failed
	# placement stays accepted and is retried on later PLAYING frames.
	appear_at = context.elapsed()
	if _appearance != null:
		_appearance.force_accept()
	# The same bounded placement, given a few budgets at once (fixture only).
	for _attempt in range(4):
		if _try_reveal():
			return true
		if phase != Phase.DORMANT:
			return false
	return false


func debug_visit() -> bool:
	# Fixture-only: walk to the revealed place and open the REAL card.
	if not context.debug_enabled or phase != Phase.REVEALED or not context.flow.is_playing():
		return false
	var actor := context.player
	actor.cancel_transient_actions()
	actor.global_position = get_approach_point()
	return try_interaction(true)


func snapshot() -> Dictionary:
	return {"area_id": area_id, "id": rules.id if rules != null else &"", "phase": Phase.keys()[phase],
		"appear_at": appear_at, "appear_roll": snappedf(appear_roll, 0.0001), "site": site_point,
		"circle": circle_center, "trail_plan": trail_plan.duplicate(),
		"reward_claims": 1 if model.completed else 0, "reward_identity": reward_identity,
		"reward_result": reward_result, "rewards_granted": rewards_granted, "milestones_sent": milestones_sent,
		"chest_id": chest_id, "chest_pending": chest_pending, "chest_retries": chest_retries,
		"routes_started": routes_started, "investigations": investigations, "spawned": spawned_total,
		"route": route.snapshot() if route != null else {},
		"offers_opened": offers_opened, "refusals": interactions_refused, "choice_rejections": choice_rejections,
		"placement_failures": placement_failures, "placement_cycles": placement_cycles,
		"probe_queries": probe.queries, "configuration_error": configuration_error, "debug_forced": debug_forced,
		"closed": _closed, "model": model.snapshot()}
