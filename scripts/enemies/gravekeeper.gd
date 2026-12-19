extends "res://scripts/enemies/dune_abomination.gd"

# ---------------------------------------------------------------------------
# THE GRAVEKEEPER: the Necropolis REGULAR boss (MapDefinition.regular_boss of
# data/maps/necropolis.tres). Every regular slot of the world spawns it: the
# scheduled Endless bosses, the Survive 5 Min finale, both Survive 15 Min
# midbosses and the REGULAR FINALE substitute (BossDirector WORLD REGULAR
# BOSS). A crouched undead gravedigger behind a chipped gold mask, dragging an
# oversized shovel and carrying captured souls in a lantern bowl.
#
# WHY IT EXTENDS THE DUNE ABOMINATION
# The whole fair-boss lifecycle is reused, never copied (exactly like the
# Gravebound Pursuer): harmless EMERGE at the marked point, the rate-limited
# APPROACH with the on-screen attack gate, the snapshotted WINDUP, the planted
# ATTACK, the RECOVERY punish window, BURROW / HIDDEN relocation with the
# director's re-emerge warning, the DEATH collapse and the Enemy hit / bleed /
# kill / XP / `defeated` pipeline. It is NOT the Abomination: its script path
# and ids fail the Abomination's escalation and pixel identity gates, so no
# Grave Quake, pixel lane, charge or Abomination look ever applies, and it is
# never the hunter (BossDirector.is_hunter_boss stays false: no hunter chest,
# fact or toast). Generic boss rewards (kill, chest, Coins, statistics) are the
# director's and the Arena's, unchanged.
#
# THE THREE ATTACKS (numbers: GravekeeperTuning, data/bosses/gravekeeper_
# tuning.tres; ranges / recovery / cooldown: data/bosses/gravekeeper.tres)
#   SHOVEL FAN     the slow pursuing advance ends in a shovel sweep: aim LOCKED
#                  on windup entry, one SECTOR (5.2 m, 120 deg) marked for
#                  1.1 s, hurting for 0.25 s (one hit at most: the 2 s player
#                  immunity outlasts it), then a clear RECOVERY with the
#                  shovel stuck in the ground. The sector is sight checked
#                  (HazardShape SIGHT CHECK): never through a wall or prop.
#   GRAVE PORTALS  discs under the player's position at the lock and the
#                  recorded RECENT positions (sampled every 0.3 s, kept 2.4 s),
#                  at least 1.8 m apart, on open floor only. Every disc is
#                  marked for >= 1.3 s, staged 0.3 s apart, then turquoise
#                  souls (scenes/areas/necropolis/lost_soul.tscn) burst UP from
#                  it. Nothing tracks after the lock.
#   GHOST GATES    a short wall ACROSS the boss -> player route of soul gates
#                  (scenes/areas/necropolis/soul_gate.tscn). One slot (never an
#                  end) is always left open as the gap and both wall ends stay
#                  free: an obvious way through and around. Gates rise during
#                  the 1.4 s warning, then deny passage by TIMED damage for
#                  3 s (soft block: no collision, nothing permanent, the path
#                  geometry never changes). A gate or gap that would stand in a
#                  wall / solid footprint (set_blocked_zones) is never placed;
#                  a route with fewer than two placeable gates falls back to
#                  another attack.
# Every piece is ONE HazardShape sent through Enemy.shaped_hazard_requested ->
# CombatController -> HazardField: the marked area IS the hurt area, judged by
# the Arena's one contact poll (immunity, protections, cures-first) with an
# explicit, non-infecting player HP profile. WARNING never hurts. This script
# never calls RunState.
#
# ENRAGE (health <= half): approach x1.15, cooldowns after recovery x0.7, the
# portal attack gains a SECOND wave of two more portals and the wall two more
# gates (still one guaranteed gap). Warnings, recovery floors and gaps never
# change; a running attack keeps its plan; the next attack waits 1.2 s. Three
# extra lost souls circle the body and it glows turquoise while walking.
# Against a moving target the fan can lead, the first bonus grave can cut
# off a retreat and gates can span its escape route. All predictions lock
# BEFORE any marker is sent. A blocked crossing uses the original formation.
#
# STAGE ESCALATION (a regular scheduled event at stage >= 2: Endless repeats
# and the Survive 15 Min midboss II / finale): approach x1.06 and one more
# portal. Decided once in the spawn setup (configure_stage_escalation).
#
# CLEANUP: owned_hazard_ids() names all three ids, which the BossDirector
# evicts on death, loss and result; clear_attack_presentation() (director
# shutdown) and the DEATH / BURROW / HIDDEN entries hide every gate and soul.
# No attack piece outlives the planted ATTACK state (the boss holds until its
# own pieces resolved, bounded by RESOLVE_GRACE_SECONDS), and no new attack
# starts while one is unresolved.
#
# The production sheet follows the attack clock. Mesh pivots are only used
# by the original editable fallback model.
# ---------------------------------------------------------------------------

const KeeperMotion := preload("res://scripts/presentation/actors/gravekeeper_motion.gd")
const TUNING_DEFAULT := preload("res://data/bosses/gravekeeper_tuning.tres")
const SOUL_GATE_SCENE := preload("res://scenes/areas/necropolis/soul_gate.tscn")
const LOST_SOUL_SCENE := preload("res://scenes/areas/necropolis/lost_soul.tscn")
const SHOVEL_HAZARD_ID := &"gravekeeper_shovel"
const PORTAL_HAZARD_ID := &"gravekeeper_portal"
const GATE_HAZARD_ID := &"gravekeeper_gate"
const OWN_KINDS: Array[int] = [BossAttackPattern.Kind.SHOVEL, BossAttackPattern.Kind.PORTALS,
	BossAttackPattern.Kind.GATES]
const ENRAGE_SOUND := &"gravekeeper_enrage"
const PORTAL_SOUND := &"gravekeeper_soul_burst"
const GATE_SOUND := &"gravekeeper_gate_rise"
const ENRAGE_GLOW := Color(0.14, 0.92, 0.65)
# Own pieces still unresolved this long after the hold stop blocking.
const RESOLVE_GRACE_SECONDS := 0.6
# Seconds the enrage hint stays under the boss bar.
const ENRAGE_HINT_SECONDS := 2.5
# Model-space (+Z forward) shoulder / wisp pivots of the supplied visual.
const SHOVEL_PIVOT_AT := Vector3(1.12, 2.6, 0.1)
const LANTERN_PIVOT_AT := Vector3(-1.12, 2.6, 0.1)
const WISP_PIVOT_AT := Vector3(-1.29, 3.6, -0.19)
const SHOVEL_PARTS: Array[String] = ["RightArm", "Cuff", "Gauntlet", "SpadeShaft", "SpadeGrip", "BladeCollar",
	"Blade", "BladeFace", "BladeEdge", "BladeRune"]
const LANTERN_PARTS: Array[String] = ["LeftArm", "LeftForearm", "Bowl", "CapturedSoulHalo", "CapturedSoulFlame",
	"CapturedSoulTip", "CapturedSoulL", "CapturedSoulR", "Wick"]
const WISP_PARTS: Array[String] = ["WispHalo", "WispFlame", "WispTip", "WispL", "WispR"]
# Margins (metres) from walls / solid footprints.
const GATE_WALL_MARGIN := 0.25
const GAP_WALL_MARGIN := 0.5
const PORTAL_WALL_MARGIN := 0.0
# The gate spans 36 pixels at world density.
const GATE_PROP_WIDTH := 36.0 * WorldPixel.SIZE
const GATE_SINK_DEPTH := 2.4
const GATE_SINK_SECONDS := 0.5
const SOUL_TAIL_SECONDS := 0.35
const SOUL_LEAD_SECONDS := 0.12
const ORBIT_SOULS := 3
const ORBIT_RADIUS := 1.9

@export var tuning: GravekeeperTuning = TUNING_DEFAULT

# Sanitized working copy of the tuning (see GravekeeperTuning FAIRNESS FLOORS).
var tune: GravekeeperTuning
var enraged := false
var keeper_escalated := false
var keeper_escalation_decided := false
# Seconds of this boss's own active (physics) time since it entered the tree.
var fight_time: float = 0.0
var enraged_at: float = -1.0
# Approach / catch-up speeds before enrage and escalation (x = approach).
var base_speeds := Vector2.ZERO
# The current area's solid footprints (BossDirector set_blocked_zones).
var blocked_zones: Array[Rect2] = []
# Recent player positions, oldest first (bounded; see GRAVE PORTALS).
var player_history: Array[Vector3] = []
var _history_clock: float = 0.0

# The CURRENT attack (planned on windup entry and frozen until it ends).
var planned_kind: int = -1
var planned_shapes: Array[HazardShape] = []
var planned_portals: Array[Vector3] = []
var planned_portal_delays: Array[float] = []
var planned_gates: Array[Vector3] = []
var gate_gap_center := Vector3.INF
var gate_axis := Vector3.ZERO
var gate_route := Vector3.ZERO
# Seconds the body stays planted in ATTACK for the current attack.
var attack_hold: float = 0.0
var _gate_plan: Dictionary = {}

# Hazard recipes built once from the tuning (private, never shared data).
var shovel_hazard: HazardDefinition
var portal_hazard: HazardDefinition
var gate_hazard: HazardDefinition
var gate_hazard_quiet: HazardDefinition

# Diagnostics (validation and tests; never read by gameplay).
var attacks_planned: Dictionary = {}
var pieces_requested: int = 0
var max_pieces_in_attack: int = 0
var enrage_switches: int = 0
var gate_plans_refused: int = 0
var resolution_waits: int = 0
var resolution_grace_expiries: int = 0
var presentation_clears: int = 0

# Presentation (node transforms only).
var shovel_pivot: Node3D
var lantern_pivot: Node3D
var wisp_pivot: Node3D
var _fx_root: Node3D
var _portal_souls: Array[Sprite3D] = []
var _gate_props: Array[Sprite3D] = []
var _orbit_souls: Array[Sprite3D] = []
var _fx_active := false
var _fx_clock: float = 0.0
var _fx_end: float = 0.0
var _fx_windup: float = 0.0
var _fx_ground: float = 0.0


func configure_boss(boss_definition: BossDefinition, stage_value: int) -> void:
	super(boss_definition, stage_value)
	_configure_tuning()


func _configure_tuning() -> void:
	tune = (tuning if tuning != null else GravekeeperTuning.new()).sanitized()
	if boss != null and base_speeds == Vector2.ZERO:
		base_speeds = Vector2(boss.approach_speed, boss.catch_up_speed)
	# PLAYER HIT PROFILES: explicit, non-infecting, stable attack keys.
	shovel_hazard = _make_hazard(SHOVEL_HAZARD_ID, tune.shovel_color, tune.shovel_windup_seconds, 0.5, &"",
		tune.shovel_hp_damage, &"gravekeeper_shovel_fan", 2)
	portal_hazard = _make_hazard(PORTAL_HAZARD_ID, tune.portal_color, tune.portal_warning_seconds, 0.5, PORTAL_SOUND,
		tune.portal_hp_damage, &"gravekeeper_grave_portal", GravekeeperTuning.MAX_PORTALS)
	gate_hazard = _make_hazard(GATE_HAZARD_ID, tune.gate_color, tune.gate_warning_seconds, tune.gate_active_seconds,
		GATE_SOUND, tune.gate_hp_damage, &"gravekeeper_ghost_gate", GravekeeperTuning.MAX_GATES)
	gate_hazard_quiet = _make_hazard(GATE_HAZARD_ID, tune.gate_color, tune.gate_warning_seconds, tune.gate_active_seconds,
		&"", tune.gate_hp_damage, &"gravekeeper_ghost_gate", GravekeeperTuning.MAX_GATES)


func _ready() -> void:
	if tune == null:
		_configure_tuning()
	super()


static func _make_hazard(id_value: StringName, tint: Color, warning: float, active: float, sound: StringName,
		hp: float, key: StringName, cap: int) -> HazardDefinition:
	var hazard := HazardDefinition.new()
	hazard.id = id_value
	# The disc radius is unused by a shaped piece (HazardShape is the area).
	hazard.radius = 0.5
	# 0: the drawn edge IS the hurt edge (player centre inside the shape).
	hazard.contact_margin = 0.0
	hazard.warning_seconds = warning
	hazard.active_seconds = active
	hazard.fade_seconds = 0.3
	hazard.max_concurrent = cap
	hazard.color = tint
	# Boss markers outrank puddles at the field's node cap.
	hazard.cap_priority = 2
	hazard.activation_sound = sound
	hazard.ambient_sound = &""
	hazard.hp_damage = hp
	hazard.infects = false
	hazard.attack_key = key
	return hazard


# --------------------------------------------------------------- queries --

func owned_hazard_ids() -> Array[StringName]:
	# The BossDirector evicts EXACTLY these ids (death, lost actor, result).
	return [SHOVEL_HAZARD_ID, PORTAL_HAZARD_ID, GATE_HAZARD_ID]


func configure_stage_escalation(regular_scheduled_event: bool) -> bool:
	# STAGE ESCALATION (see the header). Spawn setup, before add_child(); decided
	# once. The Abomination's own escalation never applies to this identity.
	if keeper_escalation_decided or is_inside_tree() or boss == null:
		return keeper_escalated
	keeper_escalation_decided = true
	escalation_decided = true
	if tune == null:
		_configure_tuning()
	if not regular_scheduled_event or stage < tune.escalation_first_stage:
		return false
	keeper_escalated = true
	_apply_speed()
	return true


func is_escalated() -> bool:
	return keeper_escalated


func is_enraged() -> bool:
	return enraged


func set_blocked_zones(zones: Array) -> void:
	# BossDirector: the bounded area's solid footprints (empty = none).
	blocked_zones.clear()
	for item: Variant in zones:
		if item is Rect2:
			blocked_zones.append(item)


func pattern_of_kind(kind: int) -> BossAttackPattern:
	if boss == null:
		return null
	for pattern in boss.patterns:
		if int(pattern.kind) == kind:
			return pattern
	return null


func get_phase_text() -> String:
	# Short HUD hint under the boss bar: marked English SOURCE messages.
	var kind := int(active_pattern.kind) if active_pattern != null else -1
	match state:
		BossState.EMERGE:
			return LocText.mark("gravekeeper.climbing_out_of_grave")
		BossState.WINDUP, BossState.ATTACK:
			match kind:
				BossAttackPattern.Kind.SHOVEL:
					return LocText.mark("gravekeeper.shovel_sweep_leave_marked_fan")
				BossAttackPattern.Kind.PORTALS:
					return LocText.mark("gravekeeper.grave_portals_step_off_marked")
				BossAttackPattern.Kind.GATES:
					return LocText.mark("gravekeeper.ghost_gates_pass_through_open")
			return LocText.mark("world.attacking")
		BossState.RECOVERY:
			if kind == BossAttackPattern.Kind.SHOVEL:
				return LocText.mark("gravekeeper.shovel_is_stuck_strike_now")
			return LocText.mark("gravekeeper.lantern_dims_strike_now")
		BossState.BURROW, BossState.HIDDEN:
			return LocText.mark("gravekeeper.digging_new_grave")
		BossState.APPROACH:
			if enraged and fight_time - enraged_at < ENRAGE_HINT_SECONDS:
				return LocText.mark("gravekeeper.souls_rage_more_graves_and")
	return ""


func gravekeeper_snapshot() -> Dictionary:
	# Plain data for tests and the inspector (a new dictionary per call).
	return {"state": int(state), "enraged": enraged, "escalated": keeper_escalated, "planned_kind": planned_kind,
		"pieces": planned_shapes.size(), "portals": planned_portals.size(), "gates": planned_gates.size(),
		"gap": gate_gap_center, "hold": attack_hold, "history": player_history.size(),
		"blocked": blocked_zones.size(), "requested": pieces_requested, "max_pieces": max_pieces_in_attack,
		"refused_gates": gate_plans_refused, "fx_active": _fx_active, "approach_speed": boss.approach_speed if boss != null else 0.0}


# ------------------------------------------------------------- behaviour --

func _behavior_velocity(delta: float, to_player: Vector3) -> Vector3:
	if not is_dead:
		fight_time += delta
		_record_player(delta)
		if not enraged and health <= max_health * tune.enrage_health_fraction:
			_enter_enrage()
	return super(delta, to_player)


func _record_player(delta: float) -> void:
	# GRAVE PORTALS memory: one sample per portal_history_step_seconds.
	if not is_instance_valid(player):
		return
	_history_clock += delta
	if _history_clock < tune.portal_history_step_seconds and not player_history.is_empty():
		return
	_history_clock = 0.0
	player_history.append(player.global_position)
	var keep := maxi(1, ceili(tune.portal_history_seconds / tune.portal_history_step_seconds))
	while player_history.size() > keep:
		player_history.remove_at(0)


func _enter_enrage() -> void:
	# See ENRAGE. A running windup / attack keeps its plan and its warning.
	enraged = true
	enrage_switches += 1
	enraged_at = fight_time
	_apply_speed()
	cooldown_remaining = maxf(cooldown_remaining, tune.enrage_pause_seconds)
	GameAudio.play_sfx(ENRAGE_SOUND)
	_show_orbit_souls(state != BossState.HIDDEN and state != BossState.BURROW)
	refresh_base_emission()


func _apply_speed() -> void:
	# This node's sanitized BossDefinition copy only (shared data untouched).
	if boss == null:
		return
	if base_speeds == Vector2.ZERO:
		base_speeds = Vector2(boss.approach_speed, boss.catch_up_speed)
	var factor := tune.speed_scale(enraged, keeper_escalated)
	boss.approach_speed = clampf(base_speeds.x * factor, 0.5, BossDefinition.HARD_MAX_SPEED)
	boss.catch_up_speed = clampf(maxf(base_speeds.y * factor, boss.approach_speed), 0.5, BossDefinition.HARD_MAX_SPEED)


func can_start_attack(distance: float) -> bool:
	# No attack while one of its own pieces is still marked or hurting.
	if not super(distance):
		return false
	return not own_pieces_unresolved()


func own_pieces_unresolved() -> bool:
	# The director's source-bound HazardField query (inherited hook).
	if not quake_resolution_query.is_valid():
		return false
	for id in owned_hazard_ids():
		if bool(quake_resolution_query.call(id)):
			return true
	return false


func _runner_velocity() -> Vector3:
	if not enraged or not is_instance_valid(player) or not player is CharacterBody3D:
		return Vector3.ZERO
	var travel := (player as CharacterBody3D).velocity
	travel.y = 0.0
	if not travel.is_finite() or travel.length_squared() <= PURSUIT_PROFILE.moving_speed * PURSUIT_PROFILE.moving_speed:
		return Vector3.ZERO
	return travel


func _open_runway(start: Vector3, end: Vector3, margin: float) -> bool:
	if not AreaBounds.contains(arena_bounds, end, margin):
		return false
	# Intersect the whole ground segment, including narrow gravestones.
	start.y = 0.0
	end.y = 0.0
	for zone in blocked_zones:
		var rect := zone.abs().grow(margin)
		var footprint := AABB(Vector3(rect.position.x, -1.0, rect.position.y), Vector3(rect.size.x, 2.0, rect.size.y))
		if footprint.intersects_segment(start, end) != null:
			return false
	return true


func _start_windup(pattern: BossAttackPattern, to_player: Vector3) -> void:
	# GHOST GATES need a placeable wall across THIS route; otherwise another
	# attack in range is used (or none this frame).
	var chosen := pattern
	_gate_plan = {}
	if chosen != null and int(chosen.kind) == BossAttackPattern.Kind.GATES:
		var target := global_position + Vector3(to_player.x, 0.0, to_player.z)
		var plan := _crossing_gates(target, to_player)
		if plan.is_empty():
			plan = plan_gates(global_position, target)
		if (plan.get("centers", []) as Array).size() < 2:
			gate_plans_refused += 1
			chosen = _fallback_pattern(Vector2(to_player.x, to_player.z).length())
			if chosen == null:
				cooldown_remaining = maxf(cooldown_remaining, 0.5)
				return
		else:
			_gate_plan = plan
	if chosen != null and chosen.kind == BossAttackPattern.Kind.SHOVEL:
		# A dash can pull the fan by at most ~22 degrees. Both its art and
		# its sight-checked damage volume use the resulting heading.
		to_player += (_runner_velocity() * tune.shovel_lead_seconds).limit_length(to_player.length() * 0.38)
	super(chosen, to_player)


func _fallback_pattern(distance: float) -> BossAttackPattern:
	for kind in [BossAttackPattern.Kind.SHOVEL, BossAttackPattern.Kind.PORTALS]:
		var candidate := pattern_of_kind(int(kind))
		if candidate != null and distance >= candidate.min_range and distance <= candidate.max_range:
			return candidate
	return null


func _on_windup_entered() -> void:
	# The parent snapshotted aim_origin / aim_direction already. Plan every
	# piece now, request them (their WARNING is the telegraph) and play the cue.
	if active_pattern == null or not OWN_KINDS.has(int(active_pattern.kind)):
		super()
		return
	planned_shapes.clear()
	planned_portals.clear()
	planned_portal_delays.clear()
	planned_gates.clear()
	gate_gap_center = Vector3.INF
	planned_kind = int(active_pattern.kind)
	var limit := 1
	match planned_kind:
		BossAttackPattern.Kind.SHOVEL:
			windup_seconds = tune.shovel_windup_seconds
			attack_hold = tune.shovel_active_seconds
			_plan_shovel()
		BossAttackPattern.Kind.PORTALS:
			windup_seconds = tune.portal_warning_seconds
			_plan_portals()
			attack_hold = tune.portal_active_seconds
			for delay in planned_portal_delays:
				attack_hold = maxf(attack_hold, delay + tune.portal_active_seconds)
			limit = GravekeeperTuning.MAX_PORTALS
		BossAttackPattern.Kind.GATES:
			windup_seconds = tune.gate_warning_seconds
			attack_hold = tune.gate_active_seconds
			_apply_gate_plan()
			limit = GravekeeperTuning.MAX_GATES
	last_windup_seconds = windup_seconds
	var key := String(active_pattern.id)
	attacks_planned[key] = int(attacks_planned.get(key, 0)) + 1
	var count := mini(planned_shapes.size(), limit)
	for index in range(count):
		shaped_hazard_requested.emit(_recipe_for(index), planned_shapes[index])
	pieces_requested += count
	max_pieces_in_attack = maxi(max_pieces_in_attack, count)
	_begin_attack_fx()
	GameAudio.play_sfx(active_pattern.telegraph_sound)


func _recipe_for(index: int) -> HazardDefinition:
	# Only the FIRST gate carries the rise cue (one cue for the whole wall).
	match planned_kind:
		BossAttackPattern.Kind.PORTALS:
			return portal_hazard
		BossAttackPattern.Kind.GATES:
			return gate_hazard if index == 0 else gate_hazard_quiet
	return shovel_hazard


func _plan_shovel() -> void:
	# One locked, wall-clipped, sight-checked sector (see SHOVEL FAN).
	var shape := HazardShape.sector(Vector2(aim_origin.x, aim_origin.z), atan2(aim_direction.z, aim_direction.x),
		tune.shovel_radius, tune.shovel_arc_degrees)
	shape.style = HazardShape.Style.BLADE
	shape.clip = arena_bounds
	shape.sight_check = true
	shape.active_override = tune.shovel_active_seconds
	planned_shapes.append(shape)


func _plan_portals() -> void:
	# Wave one follows the recent trail. Wave two can intercept the runner
	# before filling the remaining slots on a ring around the lock.
	if not is_instance_valid(player):
		return
	var now := player.global_position
	var total := tune.portal_total(enraged, keeper_escalated)
	var first := tune.first_wave_size(enraged, keeper_escalated)
	var candidates: Array[Vector3] = [now]
	for index in range(player_history.size() - 1, -1, -1):
		candidates.append(player_history[index])
	for candidate in candidates:
		if planned_portals.size() >= first:
			break
		_try_portal(candidate)
	var start := behavior_rng.randf() * TAU
	var tries := 0
	while planned_portals.size() < first and tries < 12:
		var angle := start + TAU * float(tries) / 6.0
		var ring := 2.4 + 0.8 * floorf(float(tries) / 6.0)
		_try_portal(now + Vector3(cos(angle), 0.0, sin(angle)) * ring)
		tries += 1
	var second := total - planned_portals.size()
	if enraged and second > 0:
		# Spend one bonus slot on the runner's predicted crossing at its own
		# eruption time. Leave an escape lane and keep the ring as fallback.
		if planned_portals.size() == first:
			var impact := tune.portal_warning_seconds + tune.portal_extra_warning(first, true, keeper_escalated)
			var lead := (_runner_velocity() * impact).limit_length(tune.portal_lead_limit)
			if lead.length() >= tune.portal_radius * 2.0 + 1.5 and _open_runway(now, now + lead, tune.portal_radius):
				_try_portal(now + lead)
		var wave_start := behavior_rng.randf() * TAU
		for index in range(maxi(second * 2, 1)):
			if planned_portals.size() >= total:
				break
			var angle := wave_start + TAU * float(index) / float(maxi(second * 2, 1))
			_try_portal(now + Vector3(cos(angle), 0.0, sin(angle)) * 3.2)
	for index in range(planned_portals.size()):
		var center := planned_portals[index]
		var shape := HazardShape.arc(Vector2(center.x, center.z), 0.0, tune.portal_radius, 0.0, TAU)
		shape.clip = arena_bounds
		shape.sight_check = true
		shape.extra_warning = tune.portal_extra_warning(index, enraged, keeper_escalated)
		shape.active_override = tune.portal_active_seconds
		planned_portal_delays.append(shape.extra_warning)
		planned_shapes.append(shape)


func _try_portal(point: Vector3) -> bool:
	if planned_portals.size() >= GravekeeperTuning.MAX_PORTALS or not point.is_finite():
		return false
	if not AreaBounds.is_placeable(arena_bounds, blocked_zones, point, PORTAL_WALL_MARGIN):
		return false
	for other in planned_portals:
		if Vector2(other.x - point.x, other.z - point.z).length() < tune.portal_min_spacing:
			return false
	planned_portals.append(point)
	return true


func _crossing_gates(target: Vector3, to_player: Vector3) -> Dictionary:
	var travel := _runner_velocity()
	# Keep the normal wall when the player is closing in. Avoid predicting
	# a dash outside the arena or beyond a reachable warning distance.
	if travel == Vector3.ZERO or travel.dot(to_player) < 0.0:
		return {}
	var lead := travel * (tune.gate_warning_seconds + tune.gate_crossing_delay)
	if lead.length() > 16.0 or not _open_runway(target, target + lead, GAP_WALL_MARGIN):
		return {}
	return _gate_line(target + lead, travel.normalized(), true)


func plan_gates(origin: Vector3, target: Vector3) -> Dictionary:
	# GHOST GATES geometry (pure, bounded): gate slots across the origin ->
	# target route at gate_route_fraction, perpendicular to it. The gap is a
	# random INNER slot whose centre is open floor; slots whose gate would touch
	# a wall or a solid footprint are left open too. "centers" lists the gates
	# that will stand, in wall order. Empty dictionary: no usable route.
	var route := Vector3(target.x - origin.x, 0.0, target.z - origin.z)
	var length := route.length()
	if length < 1.0 or tune == null:
		return {}
	var forward := route / length
	var middle := origin + forward * (length * tune.gate_route_fraction)
	return _gate_line(middle, forward, false)


func _gate_line(middle: Vector3, forward: Vector3, crossing: bool) -> Dictionary:
	var axis := Vector3(-forward.z, 0.0, forward.x)
	var slots := tune.gate_total(enraged)
	var half := tune.gate_width * 0.5
	if crossing:
		# Only use the counter on open ground, with room around both ends.
		var extent := axis * (float(slots) * half + GAP_WALL_MARGIN)
		var margin := tune.gate_depth + GAP_WALL_MARGIN
		if not AreaBounds.contains(arena_bounds, middle - extent, margin) \
				or not _open_runway(middle - extent, middle + extent, margin):
			return {}
	var gap_options: Array[int] = []
	for slot in range(1, slots - 1):
		# A straight sprint should meet a gate. Only a short sidestep is
		# needed to clear the neighbouring gap.
		if crossing and absf(float(slot) - float(slots - 1) * 0.5) != 1.0:
			continue
		var gap_point := middle + axis * ((float(slot) - float(slots - 1) * 0.5) * tune.gate_width)
		if AreaBounds.is_placeable(arena_bounds, blocked_zones, gap_point, GAP_WALL_MARGIN):
			gap_options.append(slot)
	if gap_options.is_empty():
		return {}
	var gap := gap_options[behavior_rng.randi_range(0, gap_options.size() - 1)]
	var centers: Array[Vector3] = []
	for slot in range(slots):
		if slot == gap:
			continue
		var center := middle + axis * ((float(slot) - float(slots - 1) * 0.5) * tune.gate_width)
		var placeable := true
		for point in [center, center + axis * half, center - axis * half]:
			placeable = placeable and AreaBounds.is_placeable(arena_bounds, blocked_zones, point, GATE_WALL_MARGIN)
		if placeable:
			centers.append(center)
	var gap_center := middle + axis * ((float(gap) - float(slots - 1) * 0.5) * tune.gate_width)
	return {"centers": centers, "gap": gap, "gap_center": gap_center, "axis": axis, "forward": forward,
		"slots": slots, "middle": middle}


func _apply_gate_plan() -> void:
	# The plan made in _start_windup from the SAME snapshot (aim_origin).
	var plan := _gate_plan
	if plan.is_empty() and is_instance_valid(player):
		plan = plan_gates(aim_origin, player.global_position)
	_gate_plan = {}
	if plan.is_empty():
		return
	var forward: Vector3 = plan.get("forward", Vector3.FORWARD)
	gate_axis = plan.get("axis", Vector3.RIGHT)
	gate_route = forward
	gate_gap_center = plan.get("gap_center", Vector3.INF)
	var heading := atan2(forward.z, forward.x)
	var centers: Array = plan.get("centers", [])
	for item: Variant in centers:
		if planned_gates.size() >= GravekeeperTuning.MAX_GATES:
			break
		var center: Vector3 = item
		var start := center - forward * tune.gate_depth
		# A thin seam between neighbours keeps every piece its own gate.
		var shape := HazardShape.lane(Vector2(start.x, start.z), heading, tune.gate_depth * 2.0,
			tune.gate_width * 0.5 - 0.03)
		shape.clip = arena_bounds
		shape.sight_check = true
		planned_gates.append(center)
		planned_shapes.append(shape)


func _attack_velocity(delta: float) -> Vector3:
	# Planted while the pieces resolve, then RECOVERY (bounded wait).
	if active_pattern == null or not OWN_KINDS.has(int(active_pattern.kind)):
		return super(delta)
	_update_attack_motion()
	if state_time >= attack_hold:
		var waiting := own_pieces_unresolved()
		if waiting and state_time < attack_hold + RESOLVE_GRACE_SECONDS:
			resolution_waits += 1
			return Vector3.ZERO
		if waiting:
			resolution_grace_expiries += 1
		_set_state(BossState.RECOVERY)
	return Vector3.ZERO


func attack_hold_seconds() -> float:
	return attack_hold


func _recovery_seconds() -> float:
	if active_pattern != null and OWN_KINDS.has(int(active_pattern.kind)):
		return maxf(super(), GravekeeperTuning.HARD_MIN_RECOVERY)
	return super()


func _set_state(next: BossState) -> void:
	var previous := state
	super(next)
	if state != next:
		return
	match state:
		BossState.APPROACH:
			if previous == BossState.RECOVERY and enraged:
				# ENRAGE: brisker cadence (warnings are untouched).
				cooldown_remaining = maxf(0.5, cooldown_remaining * tune.enrage_cooldown_scale)
		BossState.RECOVERY:
			_apply_recovery_pose()
		BossState.BURROW, BossState.HIDDEN, BossState.DEATH:
			clear_attack_presentation()
			_show_orbit_souls(false)


func _enter_emerge() -> void:
	super()
	_show_orbit_souls(enraged)


func _base_glow() -> Dictionary:
	if enraged and (state == BossState.APPROACH or state == BossState.EMERGE):
		return {"color": ENRAGE_GLOW, "energy": 0.45}
	return super()


func _after_move(delta: float) -> void:
	super(delta)
	_advance_presentation(delta)


# ----------------------------------------------------------------- visuals --

func _sync_sheet() -> void:
	var motion := _sheet as KeeperMotion
	if motion == null:
		return
	_sync_body_sheet(enraged)
	if state == BossState.APPROACH and enraged and fight_time - enraged_at < tune.enrage_pause_seconds:
		motion.sample_span(motion.enrage, (fight_time - enraged_at) / maxf(tune.enrage_pause_seconds, 0.001))
	elif state == BossState.WINDUP:
		motion.action(planned_kind, true, state_time / maxf(windup_seconds, 0.001))
	elif state == BossState.ATTACK:
		# The gate remains dangerous long after the shovel lands.
		var span := 0.25 if planned_kind == BossAttackPattern.Kind.GATES else attack_hold
		motion.action(planned_kind, false, state_time / maxf(span, 0.001))


func _bind_custom_visual(root: Node3D, _radius: float, height: float) -> void:
	super(root, _radius, height)
	_sheet = visual_binding.model as KeeperMotion
	if _sheet != null:
		return
	# The supplied visual becomes the body root (rise / sink, facing, lean and
	# the collapse move it); its flat shovel / lantern / wisp meshes are grouped
	# under pivots so the attacks are visibly animated.
	_body_height = height
	body_root = root
	var model: Node3D = visual_binding.model if visual_binding != null else null
	if model != null:
		shovel_pivot = _group_parts(model, "ShovelPivot", SHOVEL_PIVOT_AT, SHOVEL_PARTS)
		lantern_pivot = _group_parts(model, "LanternPivot", LANTERN_PIVOT_AT, LANTERN_PARTS)
		wisp_pivot = _group_parts(model, "WispPivot", WISP_PIVOT_AT, WISP_PARTS)
	_reset_pose()


func _group_parts(model: Node3D, pivot_name: String, at: Vector3, parts: Array[String]) -> Node3D:
	# Reparents the named direct children of the model under one new pivot,
	# keeping every mesh exactly where it was (presentation only).
	var pivot := Node3D.new()
	pivot.name = pivot_name
	pivot.position = at
	model.add_child(pivot)
	var inverse := pivot.transform.affine_inverse()
	for part_name in parts:
		var part := model.get_node_or_null(NodePath(part_name)) as Node3D
		if part == null:
			continue
		var local := inverse * part.transform
		model.remove_child(part)
		pivot.add_child(part)
		part.transform = local
	return pivot


func _build_body_visual(body_radius: float, body_height: float, _color: Color) -> void:
	# Fallback ONLY (the supplied visual was rejected): a plain capsule with a
	# shovel box and a lantern box on pivots, modelled facing +Z under a turned
	# holder so the poses match the supplied visual. Never the Abomination body.
	mesh.visible = false
	_body_height = body_height
	body_root = Node3D.new()
	body_root.name = "GravekeeperBody"
	add_child(body_root)
	visual_root = body_root
	var holder := Node3D.new()
	holder.rotation.y = PI
	body_root.add_child(holder)
	var capsule := CapsuleMesh.new()
	capsule.radius = body_radius
	capsule.height = body_height
	_add_part(holder, capsule, Vector3(0.0, body_height * 0.5, 0.0), Vector3.ZERO, hit_material)
	shovel_pivot = Node3D.new()
	shovel_pivot.name = "ShovelPivot"
	shovel_pivot.position = Vector3(body_radius, body_height * 0.7, 0.1)
	holder.add_child(shovel_pivot)
	_add_part(shovel_pivot, SharedGeometry.box(Vector3(0.18, 2.6, 0.18)), Vector3(0.2, -0.9, 0.7), Vector3.ZERO, hit_material)
	_add_part(shovel_pivot, SharedGeometry.box(Vector3(0.9, 1.0, 0.2)), Vector3(0.2, -2.1, 0.9), Vector3.ZERO,
		_flat_material(Color(0.72, 0.6, 0.3)))
	lantern_pivot = Node3D.new()
	lantern_pivot.name = "LanternPivot"
	lantern_pivot.position = Vector3(-body_radius, body_height * 0.7, 0.1)
	holder.add_child(lantern_pivot)
	_add_part(lantern_pivot, SharedGeometry.box(Vector3(0.4, 0.4, 0.4)), Vector3(-0.2, -0.6, 0.9), Vector3.ZERO,
		_flat_material(ENRAGE_GLOW))
	_reset_pose()


func _update_windup_visual(progress: float) -> void:
	if _sheet != null:
		return
	if active_pattern == null or body_root == null or not OWN_KINDS.has(int(active_pattern.kind)):
		super(progress)
		return
	var p := clampf(progress, 0.0, 1.0)
	var eased := p * p * (3.0 - 2.0 * p)
	match int(active_pattern.kind):
		BossAttackPattern.Kind.SHOVEL:
			# Anticipation: crouch, rock back, shovel raised and drawn back to
			# its own side.
			body_root.rotation.x = 0.14 * eased
			body_root.position.y = -0.15 * eased
			_pose(shovel_pivot, Vector3(1.3 * eased, 0.95 * eased, 0.25 * eased))
			_pose(lantern_pivot, Vector3(-0.3 * eased, 0.0, 0.0))
		BossAttackPattern.Kind.PORTALS:
			# The lantern of souls lifted high, the shovel planted.
			body_root.rotation.x = 0.08 * eased
			body_root.position.y = 0.0
			_pose(lantern_pivot, Vector3(-2.1 * eased, 0.0, -0.2 * eased))
			_pose(shovel_pivot, Vector3(-0.35 * eased, 0.0, 0.0))
		BossAttackPattern.Kind.GATES:
			# Shovel swung up overhead, lantern thrown wide.
			body_root.rotation.x = 0.18 * eased
			body_root.position.y = -0.08 * eased
			_pose(shovel_pivot, Vector3(2.5 * eased, 0.2 * eased, 0.0))
			_pose(lantern_pivot, Vector3(-1.2 * eased, 0.0, -0.6 * eased))


func _update_attack_pose() -> void:
	if body_root == null or active_pattern == null or not OWN_KINDS.has(int(active_pattern.kind)):
		super()
		return
	_update_attack_motion()


func _update_attack_motion() -> void:
	if _sheet != null:
		return
	# ATTACK poses, derived from state_time only (they freeze with the run).
	if body_root == null or active_pattern == null:
		return
	match int(active_pattern.kind):
		BossAttackPattern.Kind.SHOVEL:
			# The sweep: across the front from its own side to the other.
			var k := clampf(state_time / maxf(tune.shovel_active_seconds, 0.05), 0.0, 1.0)
			body_root.rotation.x = lerpf(0.14, -0.28, k)
			body_root.position.y = lerpf(-0.15, -0.1, k)
			_pose(shovel_pivot, Vector3(lerpf(1.3, -0.65, k), lerpf(0.95, -1.25, k), lerpf(0.25, 0.0, k)))
		BossAttackPattern.Kind.PORTALS:
			# The lantern shakes while the souls erupt; the body trembles.
			body_root.rotation.x = 0.08
			body_root.position.x = 0.04 * sin(state_time * 30.0)
			_pose(lantern_pivot, Vector3(-2.1 + 0.12 * sin(state_time * 22.0), 0.0, -0.2))
		BossAttackPattern.Kind.GATES:
			# The shovel slams down and stays planted while the gates burn.
			var k := clampf(state_time / 0.2, 0.0, 1.0)
			body_root.rotation.x = lerpf(0.18, -0.3, k)
			_pose(shovel_pivot, Vector3(lerpf(2.5, -0.85, k), lerpf(0.2, 0.0, k), 0.0))
			_pose(lantern_pivot, Vector3(-1.6, 0.0, -0.4))


func _apply_recovery_pose() -> void:
	if _sheet != null:
		return
	# A clear punish window: shovel stuck in the ground / lantern lowered,
	# the body bent forward.
	if body_root == null:
		return
	body_root.rotation.x = -0.22
	body_root.position.x = 0.0
	body_root.position.y = -0.1
	if planned_kind == BossAttackPattern.Kind.SHOVEL:
		_pose(shovel_pivot, Vector3(-0.7, -1.25, 0.0))
		_pose(lantern_pivot, Vector3(0.2, 0.0, 0.0))
	else:
		_pose(shovel_pivot, Vector3(-0.85, 0.0, 0.0))
		_pose(lantern_pivot, Vector3(0.35, 0.0, 0.15))


func _reset_pose() -> void:
	if body_root == null:
		return
	body_root.rotation.x = 0.0
	body_root.position.x = 0.0
	if state != BossState.EMERGE and state != BossState.BURROW and state != BossState.HIDDEN:
		body_root.position.y = 0.0
	# The shovel drags behind, the lantern hangs forward.
	_pose(shovel_pivot, Vector3(-0.2, 0.0, 0.0))
	_pose(lantern_pivot, Vector3(-0.15, 0.0, 0.0))


static func _pose(pivot: Node3D, angles: Vector3) -> void:
	if pivot != null:
		pivot.rotation = angles


func _advance_presentation(delta: float) -> void:
	# Idle motion, orbiting souls and the attack effects (presentation only).
	if _sheet == null and state == BossState.APPROACH and body_root != null:
		_pose(shovel_pivot, Vector3(-0.2 + 0.1 * sin(fight_time * 1.8), 0.05 * sin(fight_time * 0.9), 0.0))
		_pose(lantern_pivot, Vector3(-0.15 + 0.08 * sin(fight_time * 2.2 + 1.0), 0.0, 0.0))
	if wisp_pivot != null:
		wisp_pivot.position.y = WISP_PIVOT_AT.y + 0.08 * sin(fight_time * 2.4)
	_update_orbit_souls()
	if _fx_active:
		_fx_clock += delta
		_update_attack_fx()
		if _fx_clock >= _fx_end:
			_hide_attack_fx()


func clear_attack_presentation() -> void:
	# Hides every gate and soul of the current attack (death, burrow, director
	# shutdown). The pieces themselves are evicted by the BossDirector.
	presentation_clears += 1
	_hide_attack_fx()


func attack_fx_nodes() -> Array[Node3D]:
	# Visible attack effect nodes (tests / inspector).
	var result: Array[Node3D] = []
	for node in _portal_souls + _gate_props:
		if is_instance_valid(node) and node.visible:
			result.append(node)
	return result


func orbit_soul_count() -> int:
	var count := 0
	for soul in _orbit_souls:
		if is_instance_valid(soul) and soul.visible:
			count += 1
	return count


func _begin_attack_fx() -> void:
	_hide_attack_fx()
	if not is_inside_tree():
		return
	_ensure_fx_root()
	_fx_active = true
	_fx_clock = 0.0
	_fx_windup = windup_seconds
	_fx_ground = player.global_position.y if is_instance_valid(player) else global_position.y
	var tail := GATE_SINK_SECONDS if planned_kind == BossAttackPattern.Kind.GATES else SOUL_TAIL_SECONDS
	_fx_end = windup_seconds + attack_hold + tail
	if planned_kind == BossAttackPattern.Kind.GATES:
		for index in range(planned_gates.size()):
			var prop := _gate_prop(index)
			prop.scale = Vector3.ONE * (tune.gate_width / GATE_PROP_WIDTH)
	elif planned_kind == BossAttackPattern.Kind.PORTALS:
		for index in range(planned_portals.size()):
			_portal_soul(index)
	_update_attack_fx()


func _update_attack_fx() -> void:
	match planned_kind:
		BossAttackPattern.Kind.PORTALS:
			for index in range(mini(planned_portals.size(), _portal_souls.size())):
				var soul := _portal_souls[index]
				var erupt := _fx_windup + planned_portal_delays[index]
				var since := _fx_clock - erupt
				var life := tune.portal_active_seconds + SOUL_TAIL_SECONDS
				if since < -SOUL_LEAD_SECONDS or since > life:
					soul.visible = false
					continue
				var k := clampf((since + SOUL_LEAD_SECONDS) / (life + SOUL_LEAD_SECONDS), 0.0, 1.0)
				var rise := 1.0 - (1.0 - k) * (1.0 - k)
				var spot := planned_portals[index]
				soul.visible = true
				soul.position = Vector3(spot.x, _fx_ground + lerpf(-0.6, 3.4, rise), spot.z)
				soul.frame = floori(k * 8.0) % 4
		BossAttackPattern.Kind.GATES:
			var active_end := _fx_windup + tune.gate_active_seconds
			var lift := 1.0
			if _fx_clock < _fx_windup:
				lift = smoothstep(0.0, _fx_windup, _fx_clock)
			elif _fx_clock > active_end:
				lift = 1.0 - clampf((_fx_clock - active_end) / GATE_SINK_SECONDS, 0.0, 1.0)
			var bob := 0.05 * sin(_fx_clock * 9.0) if _fx_clock >= _fx_windup and _fx_clock <= active_end else 0.0
			for index in range(mini(planned_gates.size(), _gate_props.size())):
				var prop := _gate_props[index]
				var spot := planned_gates[index]
				prop.visible = lift > 0.01
				prop.frame = 4 + floori(_fx_clock * 8.0) % 4
				prop.position = Vector3(spot.x, _fx_ground - GATE_SINK_DEPTH * (1.0 - lift) + bob, spot.z)


func _hide_attack_fx() -> void:
	_fx_active = false
	for node in _portal_souls + _gate_props:
		if is_instance_valid(node):
			node.visible = false


func _ensure_fx_root() -> void:
	if _fx_root != null:
		return
	# World-anchored (top_level): the effects stay where they were marked.
	_fx_root = Node3D.new()
	_fx_root.name = "GravekeeperAttackFx"
	_fx_root.top_level = true
	add_child(_fx_root)
	_fx_root.global_transform = Transform3D.IDENTITY


func _portal_soul(index: int) -> Node3D:
	while _portal_souls.size() <= index:
		var soul := LOST_SOUL_SCENE.instantiate() as Sprite3D
		soul.name = "PortalSoul%d" % _portal_souls.size()
		soul.visible = false
		_fx_root.add_child(soul)
		_portal_souls.append(soul)
	return _portal_souls[index]


func _gate_prop(index: int) -> Node3D:
	while _gate_props.size() <= index:
		var prop := SOUL_GATE_SCENE.instantiate() as Sprite3D
		prop.name = "GhostGate%d" % _gate_props.size()
		prop.visible = false
		_fx_root.add_child(prop)
		_gate_props.append(prop)
	return _gate_props[index]


func _show_orbit_souls(value: bool) -> void:
	# ENRAGE look: lost souls circling the body (created once, bounded).
	if value and _orbit_souls.is_empty() and is_inside_tree():
		for index in range(ORBIT_SOULS):
			var soul := LOST_SOUL_SCENE.instantiate() as Sprite3D
			soul.name = "RagingSoul%d" % index
			add_child(soul)
			_orbit_souls.append(soul)
	for soul in _orbit_souls:
		if is_instance_valid(soul):
			soul.visible = value
	_update_orbit_souls()


func _update_orbit_souls() -> void:
	for index in range(_orbit_souls.size()):
		var soul := _orbit_souls[index]
		if not is_instance_valid(soul) or not soul.visible:
			continue
		var angle := fight_time * 1.6 + TAU * float(index) / float(ORBIT_SOULS)
		soul.frame = (floori(fight_time * 8.0) + index) % 4
		soul.position = Vector3(cos(angle) * ORBIT_RADIUS, 2.7 + 0.25 * sin(fight_time * 2.3 + float(index)),
			sin(angle) * ORBIT_RADIUS)
