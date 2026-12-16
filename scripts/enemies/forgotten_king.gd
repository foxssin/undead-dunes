extends "res://scripts/enemies/dune_abomination.gd"

# ---------------------------------------------------------------------------
# THE FORGOTTEN KING: the Necropolis OPTIONAL boss (MapDefinition.optional_boss
# of data/maps/necropolis.tres). It answers only the deliberate awakening at
# its seal after the three royal tombs were opened (scripts/challenges/
# forgotten_king_encounter.gd), through the BossDirector's OPTIONAL event: the
# marked arrival, stage 1, 0 kill XP, the Gravekeeper theme and the area music
# restored after the fight. A floating, crowned ruler in faded regalia, holding
# a judge's flame in each hand.
#
# WHY IT EXTENDS THE DUNE ABOMINATION
# The whole fair-boss lifecycle is reused, never copied (like the Gravekeeper
# and the Saint): harmless EMERGE at the marked point, the rate-limited
# APPROACH with the on-screen attack gate, the snapshotted WINDUP, the planted
# ATTACK, the RECOVERY punish window, BURROW / HIDDEN relocation with the
# director's re-emerge warning, the DEATH collapse and the Enemy hit / bleed /
# kill / `defeated` pipeline. Its script path and ids fail the Abomination's
# escalation and pixel identity gates, and it is never the hunter.
#
# THE TWO MOVES (numbers: the exports below, sanitized in _configure_tuning;
# ranges / recovery / cooldown / cues: data/bosses/forgotten_king.tres)
#   ROYAL JUDGEMENT  centred on the King's own position at the lock: ARC bands
#       (judgement_band_width wide, from judgement_inner_radius outwards)
#       erupt one after the other, judgement_stagger_seconds apart, so the
#       judgement visibly EXPANDS. Every band leaves out the same SAFE WEDGE
#       (judgement_wedge_degrees, never below MIN_WEDGE_DEGREES): a bright
#       outlined sector, turned judgement_wedge_offset_degrees beside the
#       King -> player bearing, so one short sidestep reaches it; walking out
#       past the last band escapes too. The wedge side is the one whose floor
#       is open (walls / solid footprints); without one it lies on the bearing
#       itself (standing still is then safe).
#   GOLDEN SEALS     converging LANES of golden seals locked on the player's
#       position: seal_slots evenly spaced directions around that point, ONE of
#       them left open as the ESCAPE CORRIDOR (a bright outlined path on open
#       floor). Every other slot is a lane from the locked point outwards
#       (seal_lane_length x 2 * seal_lane_half_width); a royal seal
#       (scenes/areas/necropolis/royal_seal.tscn) slides in along each lane
#       during the warning and slams down at the strike. Standing on the
#       locked point is hit; stepping between lanes or into the corridor is
#       not. A lock without an open corridor falls back to the judgement.
# Every piece is ONE HazardShape sent through Enemy.shaped_hazard_requested ->
# CombatController -> HazardField: the marked area IS the hurt area, judged by
# the Arena's one contact poll (immunity, protections, cures-first) with an
# explicit, non-infecting HP profile, clipped to the room and sight checked
# from its anchor (never through a wall or solid prop). WARNING never hurts.
#
# WRATH (health <= enrage_health_fraction): approach x enrage_speed_scale,
# cooldowns after recovery x enrage_cooldown_scale, one more judgement band
# and a narrower (still >= MIN_WEDGE_DEGREES) wedge, two more seal slots (still
# one corridor). Warnings and recovery floors never change; a running attack
# keeps its plan; the next attack waits enrage_pause_seconds. The crown spins
# and the body glows gold.
#
# CLEANUP: owned_hazard_ids() names both ids (evicted by the director on
# death, loss and result); clear_attack_presentation() and the DEATH / BURROW
# / HIDDEN entries hide every wave, wedge, corridor and seal. No attack starts
# while one of its own pieces is unresolved, and the body holds ATTACK until
# they resolved (bounded by RESOLVE_GRACE_SECONDS).
#
# PRESENTATION (scenes/actors/visuals/necropolis/forgotten_king.tscn via
# data/appearances/forgotten_king.tres: modelled facing +Z, yaw 180, scale 1).
# The model floats HOVER_HEIGHT above its shadow with a slow bob. At bind time
# each arm (pauldron, hand, bracer and judge flame) and the crown are grouped
# under pivots without moving a mesh: arms rise overhead and sweep down for the
# judgement, thrust forward and slam for the seals, hang low in RECOVERY.
# ---------------------------------------------------------------------------

const ROYAL_SEAL_SCENE := preload("res://scenes/areas/necropolis/royal_seal.tscn")
const JUDGEMENT_HAZARD_ID := &"forgotten_king_judgement"
const SEAL_HAZARD_ID := &"forgotten_king_seal"
const OWN_KINDS: Array[int] = [BossAttackPattern.Kind.JUDGEMENT, BossAttackPattern.Kind.SEALS]
const ENRAGE_SOUND := &"forgotten_king_enrage"
const WAVE_SOUND := &"forgotten_king_judgement_wave"
const SEAL_SOUND := &"forgotten_king_seal_slam"
# Fairness floors (see THE TWO MOVES / WRATH).
const MIN_WARNING_SECONDS := 1.0
const MIN_WEDGE_DEGREES := 55.0
const MAX_WEDGE_DEGREES := 120.0
const MIN_BAND_WIDTH := 1.5
const MIN_STAGGER_SECONDS := 0.2
const MAX_BANDS := 6
const MIN_SLOTS := 4
const MAX_SLOTS := 8
const HARD_MIN_RECOVERY := 0.8
const RESOLVE_GRACE_SECONDS := 0.6
const ENRAGE_HINT_SECONDS := 2.5
# Open-floor probes of the wedge / corridor (metres from the anchor).
const PROBE_NEAR := 3.0
const PROBE_FAR := 5.5
const PROBE_MARGIN := 0.6
const WRATH_GLOW := Color(1.0, 0.78, 0.3)
const SAFE_COLOR := Color(0.72, 1.0, 0.9, 0.5)
const WAVE_COLOR := Color(1.0, 0.82, 0.35, 0.7)
const HOVER_HEIGHT := 0.45
const HOVER_BOB := 0.12
const SEAL_TAIL_SECONDS := 0.4
# Model-space (+Z forward) pivots of the supplied visual.
const WEST_ARM_AT := Vector3(-1.16, 2.77, 0.16)
const EAST_ARM_AT := Vector3(1.16, 2.77, 0.16)
const CROWN_AT := Vector3(0.0, 3.89, 0.28)
const WEST_ARM_PARTS: Array[String] = ["WestPauldron", "WestHand", "WestBracer", "WestJudgeHalo", "WestJudgeFlame",
	"WestJudgeTip", "WestJudgeL", "WestJudgeR"]
const EAST_ARM_PARTS: Array[String] = ["EastPauldron", "EastHand", "EastBracer", "EastJudgeHalo", "EastJudgeFlame",
	"EastJudgeTip", "EastJudgeL", "EastJudgeR"]
const CROWN_PARTS: Array[String] = ["Diadem", "Ray0", "Ray1", "Ray2", "Ray3", "Ray4", "Ray5", "Ray6"]

@export_group("Royal Judgement")
@export var judgement_warning_seconds: float = 1.3
@export var judgement_inner_radius: float = 1.2
@export var judgement_band_width: float = 2.2
@export var judgement_bands: int = 4
@export var judgement_bands_enraged: int = 5
@export var judgement_stagger_seconds: float = 0.3
@export var judgement_active_seconds: float = 0.35
@export var judgement_wedge_degrees: float = 75.0
@export var judgement_wedge_degrees_enraged: float = 60.0
@export var judgement_wedge_offset_degrees: float = 40.0
@export var judgement_hp_damage: float = 28.0
@export_group("Golden Seals")
@export var seal_warning_seconds: float = 1.5
@export var seal_lane_length: float = 9.0
@export var seal_lane_half_width: float = 0.85
@export var seal_slots: int = 6
@export var seal_slots_enraged: int = 8
@export var seal_active_seconds: float = 0.4
@export var seal_hp_damage: float = 32.0
@export_group("Wrath")
@export var enrage_health_fraction: float = 0.5
@export var enrage_speed_scale: float = 1.15
@export var enrage_cooldown_scale: float = 0.75
@export var enrage_pause_seconds: float = 1.2
@export_group("")

var enraged := false
var fight_time: float = 0.0
var enraged_at: float = -1.0
var base_speeds := Vector2.ZERO
# The current area's solid footprints (BossDirector set_blocked_zones).
var blocked_zones: Array[Rect2] = []
var _tuned := false

# The CURRENT attack (planned on windup entry and frozen until it ends).
var planned_kind: int = -1
var planned_shapes: Array[HazardShape] = []
var attack_hold: float = 0.0
var judgement_center := Vector3.INF
var wedge_center_angle: float = 0.0
var wedge_degrees: float = 0.0
var band_count: int = 0
var seal_target := Vector3.INF
var corridor_angle: float = 0.0
var seal_directions: Array[Vector3] = []
var _seal_plan: Dictionary = {}

var judgement_hazard: HazardDefinition
var seal_hazard: HazardDefinition
var seal_hazard_quiet: HazardDefinition

# Diagnostics (tests and the inspector; never read by gameplay).
var attacks_planned: Dictionary = {}
var pieces_requested: int = 0
var max_pieces_in_attack: int = 0
var enrage_switches: int = 0
var seal_plans_refused: int = 0
var wedges_on_bearing: int = 0
var resolution_waits: int = 0
var resolution_grace_expiries: int = 0
var presentation_clears: int = 0

# Presentation (node transforms and private materials only).
var west_arm_pivot: Node3D
var east_arm_pivot: Node3D
var crown_pivot: Node3D
var _hover_node: Node3D
var _hover_base := Vector3.ZERO
var _fx_root: Node3D
var _wave: MeshInstance3D
var _safe_marker: MeshInstance3D
var _seal_props: Array[Node3D] = []
var _fx_active := false
var _fx_clock: float = 0.0
var _fx_end: float = 0.0
var _fx_windup: float = 0.0
var _fx_ground: float = 0.0
var _safe_material: StandardMaterial3D
var _wave_material: StandardMaterial3D


func configure_boss(boss_definition: BossDefinition, stage_value: int) -> void:
	super(boss_definition, stage_value)
	_configure_tuning()


func _ready() -> void:
	if not _tuned:
		_configure_tuning()
	super()


func _configure_tuning() -> void:
	# Fairness floors on THIS node's values (instance exports, never shared data).
	_tuned = true
	judgement_warning_seconds = _fair(judgement_warning_seconds, MIN_WARNING_SECONDS, 3.0, 1.3)
	judgement_inner_radius = _fair(judgement_inner_radius, 0.5, 3.0, 1.2)
	judgement_band_width = _fair(judgement_band_width, MIN_BAND_WIDTH, 3.0, 2.2)
	judgement_bands = clampi(judgement_bands, 2, MAX_BANDS)
	judgement_bands_enraged = clampi(judgement_bands_enraged, judgement_bands, MAX_BANDS)
	judgement_stagger_seconds = _fair(judgement_stagger_seconds, MIN_STAGGER_SECONDS, 0.6, 0.3)
	judgement_active_seconds = _fair(judgement_active_seconds, HazardShape.HARD_MIN_ACTIVE_OVERRIDE, 1.0, 0.35)
	judgement_wedge_degrees = _fair(judgement_wedge_degrees, MIN_WEDGE_DEGREES, MAX_WEDGE_DEGREES, 75.0)
	judgement_wedge_degrees_enraged = _fair(judgement_wedge_degrees_enraged, MIN_WEDGE_DEGREES, judgement_wedge_degrees, 60.0)
	judgement_wedge_offset_degrees = _fair(judgement_wedge_offset_degrees, 0.0, 60.0, 40.0)
	judgement_hp_damage = _fair(judgement_hp_damage, 1.0, 60.0, 28.0)
	seal_warning_seconds = _fair(seal_warning_seconds, MIN_WARNING_SECONDS, 3.0, 1.5)
	seal_lane_length = _fair(seal_lane_length, 4.0, 12.0, 9.0)
	seal_lane_half_width = _fair(seal_lane_half_width, 0.5, 1.2, 0.85)
	seal_slots = clampi(seal_slots, MIN_SLOTS, MAX_SLOTS)
	seal_slots_enraged = clampi(seal_slots_enraged, seal_slots, MAX_SLOTS)
	seal_active_seconds = _fair(seal_active_seconds, HazardShape.HARD_MIN_ACTIVE_OVERRIDE, 1.0, 0.4)
	seal_hp_damage = _fair(seal_hp_damage, 1.0, 60.0, 32.0)
	enrage_health_fraction = _fair(enrage_health_fraction, 0.2, 0.8, 0.5)
	enrage_speed_scale = _fair(enrage_speed_scale, 1.0, 1.4, 1.15)
	enrage_cooldown_scale = _fair(enrage_cooldown_scale, 0.5, 1.0, 0.75)
	enrage_pause_seconds = _fair(enrage_pause_seconds, 0.0, 3.0, 1.2)
	if boss != null and base_speeds == Vector2.ZERO:
		base_speeds = Vector2(boss.approach_speed, boss.catch_up_speed)
	# PLAYER HIT PROFILES: explicit, non-infecting, stable attack keys. Each
	# judgement band carries the wave cue (the pulse group throttles them into
	# one beat per band); only the first seal lane carries the slam.
	judgement_hazard = _make_hazard(JUDGEMENT_HAZARD_ID, Color(1.0, 0.8, 0.3), judgement_warning_seconds,
		judgement_active_seconds, WAVE_SOUND, judgement_hp_damage, &"forgotten_king_royal_judgement", MAX_BANDS)
	seal_hazard = _make_hazard(SEAL_HAZARD_ID, Color(1.0, 0.58, 0.16), seal_warning_seconds, seal_active_seconds,
		SEAL_SOUND, seal_hp_damage, &"forgotten_king_golden_seal", MAX_SLOTS)
	seal_hazard_quiet = _make_hazard(SEAL_HAZARD_ID, Color(1.0, 0.58, 0.16), seal_warning_seconds, seal_active_seconds,
		&"", seal_hp_damage, &"forgotten_king_golden_seal", MAX_SLOTS)


static func _fair(value: float, low: float, high: float, fallback: float) -> float:
	return clampf(value, low, high) if is_finite(value) else clampf(fallback, low, high)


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
	return [JUDGEMENT_HAZARD_ID, SEAL_HAZARD_ID]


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
			return LocText.mark("THE KING RISES FROM HIS TOMB")
		BossState.WINDUP, BossState.ATTACK:
			match kind:
				BossAttackPattern.Kind.JUDGEMENT:
					return LocText.mark("ROYAL JUDGEMENT - stand in the bright wedge")
				BossAttackPattern.Kind.SEALS:
					return LocText.mark("GOLDEN SEALS - leave through the open path")
			return LocText.mark("ATTACKING")
		BossState.RECOVERY:
			return LocText.mark("THE KING FALTERS - strike now")
		BossState.BURROW, BossState.HIDDEN:
			return LocText.mark("THE KING FADES INTO SHADOW")
		BossState.APPROACH:
			if enraged and fight_time - enraged_at < ENRAGE_HINT_SECONDS:
				return LocText.mark("THE KING'S WRATH - wider judgement, more seals")
	return ""


func king_snapshot() -> Dictionary:
	# Plain data for tests and the inspector (a new dictionary per call).
	return {"state": int(state), "enraged": enraged, "planned_kind": planned_kind, "pieces": planned_shapes.size(),
		"bands": band_count, "wedge_degrees": wedge_degrees, "wedge_angle": wedge_center_angle,
		"judgement_center": judgement_center, "seal_target": seal_target, "corridor_angle": corridor_angle,
		"lanes": seal_directions.size(), "hold": attack_hold, "blocked": blocked_zones.size(),
		"requested": pieces_requested, "max_pieces": max_pieces_in_attack, "refused_seals": seal_plans_refused,
		"fx_active": _fx_active, "approach_speed": boss.approach_speed if boss != null else 0.0}


# ------------------------------------------------------------- behaviour --

func _behavior_velocity(delta: float, to_player: Vector3) -> Vector3:
	if not is_dead:
		fight_time += delta
		if not enraged and health <= max_health * enrage_health_fraction:
			_enter_wrath()
	return super(delta, to_player)


func _enter_wrath() -> void:
	# See WRATH. A running windup / attack keeps its plan and its warning.
	enraged = true
	enrage_switches += 1
	enraged_at = fight_time
	_apply_speed()
	cooldown_remaining = maxf(cooldown_remaining, enrage_pause_seconds)
	GameAudio.play_sfx(ENRAGE_SOUND)
	refresh_base_emission()


func _apply_speed() -> void:
	# This node's sanitized BossDefinition copy only (shared data untouched).
	if boss == null:
		return
	if base_speeds == Vector2.ZERO:
		base_speeds = Vector2(boss.approach_speed, boss.catch_up_speed)
	var factor := enrage_speed_scale if enraged else 1.0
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


func _start_windup(pattern: BossAttackPattern, to_player: Vector3) -> void:
	# GOLDEN SEALS need an escape corridor on open floor around THIS lock;
	# otherwise the judgement is used (or nothing this frame).
	var chosen := pattern
	_seal_plan = {}
	if chosen != null and int(chosen.kind) == BossAttackPattern.Kind.SEALS:
		var target := global_position + Vector3(to_player.x, 0.0, to_player.z)
		var plan := plan_seals(target)
		if plan.is_empty():
			seal_plans_refused += 1
			chosen = pattern_of_kind(BossAttackPattern.Kind.JUDGEMENT)
			var distance := Vector2(to_player.x, to_player.z).length()
			if chosen == null or distance < chosen.min_range or distance > chosen.max_range:
				cooldown_remaining = maxf(cooldown_remaining, 0.5)
				return
		else:
			_seal_plan = plan
	super(chosen, to_player)


func _on_windup_entered() -> void:
	# The parent snapshotted aim_origin / aim_direction already. Plan every
	# piece now, request them (their WARNING is the telegraph) and play the cue.
	if active_pattern == null or not OWN_KINDS.has(int(active_pattern.kind)):
		super()
		return
	planned_shapes.clear()
	seal_directions.clear()
	planned_kind = int(active_pattern.kind)
	match planned_kind:
		BossAttackPattern.Kind.JUDGEMENT:
			windup_seconds = judgement_warning_seconds
			_plan_judgement()
			attack_hold = judgement_stagger_seconds * float(maxi(band_count - 1, 0)) + judgement_active_seconds
		BossAttackPattern.Kind.SEALS:
			windup_seconds = seal_warning_seconds
			_apply_seal_plan()
			attack_hold = seal_active_seconds
	last_windup_seconds = windup_seconds
	var key := String(active_pattern.id)
	attacks_planned[key] = int(attacks_planned.get(key, 0)) + 1
	var count := mini(planned_shapes.size(), MAX_SLOTS)
	for index in range(count):
		shaped_hazard_requested.emit(_recipe_for(index), planned_shapes[index])
	pieces_requested += count
	max_pieces_in_attack = maxi(max_pieces_in_attack, count)
	_begin_attack_fx()
	GameAudio.play_sfx(active_pattern.telegraph_sound)


func _recipe_for(index: int) -> HazardDefinition:
	if planned_kind == BossAttackPattern.Kind.SEALS:
		return seal_hazard if index == 0 else seal_hazard_quiet
	return judgement_hazard


func _plan_judgement() -> void:
	# See ROYAL JUDGEMENT: staged bands around the lock, all leaving out ONE
	# safe wedge on open floor beside the King -> player bearing.
	judgement_center = aim_origin
	band_count = judgement_bands_enraged if enraged else judgement_bands
	wedge_degrees = judgement_wedge_degrees_enraged if enraged else judgement_wedge_degrees
	var bearing := atan2(aim_direction.z, aim_direction.x)
	var offset := deg_to_rad(judgement_wedge_offset_degrees)
	var first_side := 1.0 if behavior_rng.randf() < 0.5 else -1.0
	var chosen := bearing
	var found := false
	for side in [first_side, -first_side]:
		var angle := bearing + offset * float(side)
		if _open_direction(aim_origin, angle):
			chosen = angle
			found = true
			break
	if not found:
		wedges_on_bearing += 1
	wedge_center_angle = wrapf(chosen, -PI, PI)
	var half_wedge := deg_to_rad(wedge_degrees) * 0.5
	var band_start := wedge_center_angle + half_wedge
	var band_sweep := TAU - half_wedge * 2.0
	for index in range(band_count):
		var inner := judgement_inner_radius + judgement_band_width * float(index)
		var shape := HazardShape.arc(Vector2(aim_origin.x, aim_origin.z), inner, inner + judgement_band_width,
			band_start, band_sweep)
		shape.clip = arena_bounds
		shape.sight_check = true
		shape.extra_warning = judgement_stagger_seconds * float(index)
		shape.active_override = judgement_active_seconds
		planned_shapes.append(shape)


func judgement_outer_radius() -> float:
	return judgement_inner_radius + judgement_band_width * float(maxi(band_count, 1))


func is_point_in_safe_wedge(point: Vector3) -> bool:
	# The current judgement's wedge (tests / inspector): inside its angle, or
	# beyond the outermost band.
	if not judgement_center.is_finite():
		return false
	var offset := Vector2(point.x - judgement_center.x, point.z - judgement_center.z)
	if offset.length() > judgement_outer_radius():
		return true
	if offset.length() < 0.001:
		return false
	var difference := absf(wrapf(atan2(offset.y, offset.x) - wedge_center_angle, -PI, PI))
	return difference <= deg_to_rad(wedge_degrees) * 0.5


func plan_seals(target: Vector3) -> Dictionary:
	# GOLDEN SEALS geometry (pure, bounded): `slots` evenly spaced directions
	# around the locked target; ONE becomes the corridor (open floor at both
	# probes), the others become lanes. {} = no open corridor (fallback).
	if not target.is_finite():
		return {}
	var slots := seal_slots_enraged if enraged else seal_slots
	var start := behavior_rng.randf() * TAU
	var corridor := -1
	for index in range(slots):
		var angle := start + TAU * float(index) / float(slots)
		if _open_direction(target, angle):
			corridor = index
			break
	if corridor < 0:
		return {}
	var lanes: Array[Vector3] = []
	for index in range(slots):
		if index == corridor:
			continue
		var angle := start + TAU * float(index) / float(slots)
		lanes.append(Vector3(cos(angle), 0.0, sin(angle)))
	return {"target": target, "corridor": wrapf(start + TAU * float(corridor) / float(slots), -PI, PI),
		"lanes": lanes, "slots": slots}


func _open_direction(origin: Vector3, angle: float) -> bool:
	var direction := Vector3(cos(angle), 0.0, sin(angle))
	for reach in [PROBE_NEAR, PROBE_FAR]:
		if not AreaBounds.is_placeable(arena_bounds, blocked_zones, origin + direction * float(reach), PROBE_MARGIN):
			return false
	return true


func _apply_seal_plan() -> void:
	# The plan made in _start_windup from the SAME lock.
	var plan := _seal_plan
	if plan.is_empty() and is_instance_valid(player):
		plan = plan_seals(player.global_position)
	_seal_plan = {}
	if plan.is_empty():
		seal_target = Vector3.INF
		return
	seal_target = plan.get("target", Vector3.INF)
	corridor_angle = float(plan.get("corridor", 0.0))
	for item: Variant in plan.get("lanes", []):
		if seal_directions.size() >= MAX_SLOTS:
			break
		var direction: Vector3 = item
		seal_directions.append(direction)
		var shape := HazardShape.lane(Vector2(seal_target.x, seal_target.z), atan2(direction.z, direction.x),
			seal_lane_length, seal_lane_half_width)
		shape.clip = arena_bounds
		shape.sight_check = true
		shape.active_override = seal_active_seconds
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
		return maxf(super(), HARD_MIN_RECOVERY)
	return super()


func _set_state(next: BossState) -> void:
	var previous := state
	super(next)
	if state != next:
		return
	match state:
		BossState.APPROACH:
			if previous == BossState.RECOVERY and enraged:
				# WRATH: brisker cadence (warnings are untouched).
				cooldown_remaining = maxf(0.5, cooldown_remaining * enrage_cooldown_scale)
		BossState.RECOVERY:
			_apply_recovery_pose()
		BossState.BURROW, BossState.HIDDEN, BossState.DEATH:
			clear_attack_presentation()


func _base_glow() -> Dictionary:
	if enraged and (state == BossState.APPROACH or state == BossState.EMERGE):
		return {"color": WRATH_GLOW, "energy": 0.5}
	return super()


func _after_move(delta: float) -> void:
	super(delta)
	_advance_presentation(delta)


# ----------------------------------------------------------------- visuals --

func _bind_custom_visual(root: Node3D, _radius: float, height: float) -> void:
	# The supplied visual becomes the body root (rise / sink, facing and the
	# collapse move it); its arms and crown are grouped under pivots.
	_body_height = height
	body_root = root
	var model: Node3D = visual_binding.model if visual_binding != null else null
	if model != null:
		west_arm_pivot = _group_parts(model, "WestArmPivot", WEST_ARM_AT, WEST_ARM_PARTS)
		east_arm_pivot = _group_parts(model, "EastArmPivot", EAST_ARM_AT, EAST_ARM_PARTS)
		crown_pivot = _group_parts(model, "CrownPivot", CROWN_AT, CROWN_PARTS)
		_hover_node = model
		_hover_base = model.position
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
	# Fallback ONLY (the supplied visual was rejected): a robed capsule with a
	# gold crown and two arm boxes on pivots, modelled facing +Z under a turned
	# holder so the poses match the supplied visual. Never the Abomination body.
	mesh.visible = false
	_body_height = body_height
	body_root = Node3D.new()
	body_root.name = "ForgottenKingBody"
	add_child(body_root)
	visual_root = body_root
	var holder := Node3D.new()
	holder.rotation.y = PI
	body_root.add_child(holder)
	var capsule := CapsuleMesh.new()
	capsule.radius = body_radius
	capsule.height = body_height
	_add_part(holder, capsule, Vector3(0.0, body_height * 0.5, 0.0), Vector3.ZERO, hit_material)
	var gold := _flat_material(Color(0.95, 0.78, 0.32))
	crown_pivot = Node3D.new()
	crown_pivot.name = "CrownPivot"
	crown_pivot.position = Vector3(0.0, body_height + 0.1, 0.0)
	holder.add_child(crown_pivot)
	_add_part(crown_pivot, SharedGeometry.box(Vector3(0.8, 0.3, 0.8)), Vector3.ZERO, Vector3.ZERO, gold)
	for side in [-1.0, 1.0]:
		var pivot := Node3D.new()
		pivot.position = Vector3(body_radius * float(side), body_height * 0.7, 0.1)
		holder.add_child(pivot)
		_add_part(pivot, SharedGeometry.box(Vector3(0.3, 1.1, 0.3)), Vector3(0.15 * float(side), -0.4, 0.5), Vector3.ZERO,
			hit_material)
		if side < 0.0:
			west_arm_pivot = pivot
		else:
			east_arm_pivot = pivot
	_hover_node = holder
	_hover_base = holder.position
	_reset_pose()


func _update_windup_visual(progress: float) -> void:
	if active_pattern == null or body_root == null or not OWN_KINDS.has(int(active_pattern.kind)):
		super(progress)
		return
	var p := clampf(progress, 0.0, 1.0)
	var eased := p * p * (3.0 - 2.0 * p)
	match int(active_pattern.kind):
		BossAttackPattern.Kind.JUDGEMENT:
			# Both judge flames raised high and spread, the crown turning.
			body_root.rotation.x = 0.1 * eased
			_pose(west_arm_pivot, Vector3(-2.0 * eased, 0.0, -0.4 * eased))
			_pose(east_arm_pivot, Vector3(-2.0 * eased, 0.0, 0.4 * eased))
			if crown_pivot != null:
				crown_pivot.rotation.y = TAU * 0.5 * eased
		BossAttackPattern.Kind.SEALS:
			# Both hands thrust forward, closing in on the locked point.
			body_root.rotation.x = -0.12 * eased
			_pose(west_arm_pivot, Vector3(-1.4 * eased, 0.0, 0.25 * eased))
			_pose(east_arm_pivot, Vector3(-1.4 * eased, 0.0, -0.25 * eased))


func _update_attack_pose() -> void:
	if body_root == null or active_pattern == null or not OWN_KINDS.has(int(active_pattern.kind)):
		super()
		return
	_update_attack_motion()


func _update_attack_motion() -> void:
	# ATTACK poses, derived from state_time only (they freeze with the run).
	if body_root == null or active_pattern == null:
		return
	match int(active_pattern.kind):
		BossAttackPattern.Kind.JUDGEMENT:
			# The verdict: both arms sweep down and out with the waves.
			var k := clampf(state_time / maxf(attack_hold, 0.05), 0.0, 1.0)
			_pose(west_arm_pivot, Vector3(lerpf(-2.0, -0.3, k), 0.0, lerpf(-0.4, -0.9, k)))
			_pose(east_arm_pivot, Vector3(lerpf(-2.0, -0.3, k), 0.0, lerpf(0.4, 0.9, k)))
		BossAttackPattern.Kind.SEALS:
			# The seals slam: both hands strike down.
			var k := clampf(state_time / 0.15, 0.0, 1.0)
			body_root.rotation.x = lerpf(-0.12, 0.2, k)
			_pose(west_arm_pivot, Vector3(lerpf(-1.4, 0.35, k), 0.0, 0.25))
			_pose(east_arm_pivot, Vector3(lerpf(-1.4, 0.35, k), 0.0, -0.25))


func _apply_recovery_pose() -> void:
	# A clear punish window: arms hang low, the head bows, the crown dims.
	if body_root == null:
		return
	body_root.rotation.x = 0.22
	_pose(west_arm_pivot, Vector3(0.45, 0.0, 0.15))
	_pose(east_arm_pivot, Vector3(0.45, 0.0, -0.15))


func _reset_pose() -> void:
	if body_root == null:
		return
	body_root.rotation.x = 0.0
	body_root.position.x = 0.0
	if state != BossState.EMERGE and state != BossState.BURROW and state != BossState.HIDDEN:
		body_root.position.y = 0.0
	_pose(west_arm_pivot, Vector3(-0.15, 0.0, 0.0))
	_pose(east_arm_pivot, Vector3(-0.15, 0.0, 0.0))
	if crown_pivot != null:
		crown_pivot.rotation = Vector3.ZERO


static func _pose(pivot: Node3D, angles: Vector3) -> void:
	if pivot != null:
		pivot.rotation = angles


func _advance_presentation(delta: float) -> void:
	# Floating, idle sway, the wrathful crown and the attack effects.
	if _hover_node != null and is_instance_valid(_hover_node) and state != BossState.DEATH:
		_hover_node.position = _hover_base + Vector3(0.0, HOVER_HEIGHT + HOVER_BOB * sin(fight_time * 1.7), 0.0)
	if state == BossState.APPROACH and body_root != null:
		_pose(west_arm_pivot, Vector3(-0.15 + 0.08 * sin(fight_time * 1.6), 0.0, -0.05 * sin(fight_time * 0.8)))
		_pose(east_arm_pivot, Vector3(-0.15 + 0.08 * sin(fight_time * 1.6 + 1.2), 0.0, 0.05 * sin(fight_time * 0.8)))
		if crown_pivot != null and enraged:
			crown_pivot.rotation.y = wrapf(crown_pivot.rotation.y + delta * 2.4, -PI, PI)
	if _fx_active:
		_fx_clock += delta
		_update_attack_fx()
		if _fx_clock >= _fx_end:
			_hide_attack_fx()


func clear_attack_presentation() -> void:
	# Hides every wave, wedge, corridor and seal of the current attack (death,
	# relocation, director shutdown). The pieces are evicted by the director.
	presentation_clears += 1
	_hide_attack_fx()


func attack_fx_nodes() -> Array[Node3D]:
	# Visible attack effect nodes (tests / inspector).
	var result: Array[Node3D] = []
	for node in _fx_nodes():
		if node.visible:
			result.append(node)
	return result


func _fx_nodes() -> Array[Node3D]:
	# Every attack effect node built so far (bounded: seals + wave + marker).
	var nodes: Array[Node3D] = []
	for prop in _seal_props:
		if is_instance_valid(prop):
			nodes.append(prop)
	if _wave != null and is_instance_valid(_wave):
		nodes.append(_wave)
	if _safe_marker != null and is_instance_valid(_safe_marker):
		nodes.append(_safe_marker)
	return nodes


func is_safe_marker_visible() -> bool:
	return _safe_marker != null and is_instance_valid(_safe_marker) and _safe_marker.visible


func _begin_attack_fx() -> void:
	_hide_attack_fx()
	if not is_inside_tree():
		return
	_ensure_fx_root()
	_fx_active = true
	_fx_clock = 0.0
	_fx_windup = windup_seconds
	_fx_ground = player.global_position.y if is_instance_valid(player) else global_position.y
	_fx_end = windup_seconds + attack_hold + SEAL_TAIL_SECONDS
	var safe_shape: HazardShape = null
	if planned_kind == BossAttackPattern.Kind.JUDGEMENT and judgement_center.is_finite():
		# The bright SAFE wedge outline (harmless presentation).
		safe_shape = HazardShape.sector(Vector2(judgement_center.x, judgement_center.z), wedge_center_angle,
			judgement_outer_radius(), wedge_degrees)
		safe_shape.clip = arena_bounds
	elif planned_kind == BossAttackPattern.Kind.SEALS and seal_target.is_finite():
		# The bright ESCAPE corridor outline (harmless presentation).
		safe_shape = HazardShape.lane(Vector2(seal_target.x, seal_target.z), corridor_angle, seal_lane_length,
			seal_lane_half_width)
		safe_shape.clip = arena_bounds
		for index in range(seal_directions.size()):
			_seal_prop(index)
	if safe_shape != null:
		var points := safe_shape.rim_triangles(0.0)
		points.append_array(_scaled_fill(safe_shape))
		_safe_marker.mesh = _mesh_from(points)
		_safe_marker.position = Vector3(safe_shape.anchor.x, _fx_ground + 0.06, safe_shape.anchor.y)
		_safe_marker.visible = true
	_update_attack_fx()


func _scaled_fill(shape: HazardShape) -> PackedVector3Array:
	# A faint inner fill for the safe marker (the rim carries the outline).
	return shape.fill_triangles(-0.01)


func _update_attack_fx() -> void:
	match planned_kind:
		BossAttackPattern.Kind.JUDGEMENT:
			# The judgement wave sweeps outwards with the band activations.
			var since := _fx_clock - _fx_windup
			var travel := judgement_stagger_seconds * float(maxi(band_count, 1))
			if since < 0.0 or since > travel or not judgement_center.is_finite():
				_wave.visible = false
			else:
				var radius := judgement_inner_radius + judgement_band_width * (since / maxf(judgement_stagger_seconds, 0.01) + 0.5)
				_wave.visible = true
				_wave.position = Vector3(judgement_center.x, _fx_ground + 0.15, judgement_center.z)
				_wave.scale = Vector3(radius, 1.0, radius)
			_safe_marker.visible = _fx_clock <= _fx_windup + attack_hold
		BossAttackPattern.Kind.SEALS:
			# Each seal slides in along its lane during the warning, slams at
			# the strike and sinks away afterwards.
			var progress := clampf(_fx_clock / maxf(_fx_windup, 0.01), 0.0, 1.0)
			var eased := 1.0 - (1.0 - progress) * (1.0 - progress)
			var after := _fx_clock - _fx_windup
			for index in range(mini(seal_directions.size(), _seal_props.size())):
				var prop := _seal_props[index]
				var direction := seal_directions[index]
				var along := lerpf(seal_lane_length, seal_lane_half_width + 0.6, eased)
				var point := seal_target + direction * along
				var lift := 0.0
				if after > attack_hold:
					lift = -2.0 * clampf((after - attack_hold) / SEAL_TAIL_SECONDS, 0.0, 1.0)
				prop.visible = after <= attack_hold + SEAL_TAIL_SECONDS
				prop.position = Vector3(point.x, _fx_ground + lift, point.z)
				prop.rotation = Vector3(0.0, atan2(-direction.x, -direction.z), 0.0)
				var squash := 1.0 - 0.3 * clampf(1.0 - absf(after) / 0.15, 0.0, 1.0) if after >= 0.0 else 1.0
				prop.scale = Vector3(1.0, squash, 1.0)
			_safe_marker.visible = _fx_clock <= _fx_windup + attack_hold


func _hide_attack_fx() -> void:
	_fx_active = false
	for node in _fx_nodes():
		node.visible = false


func _ensure_fx_root() -> void:
	if _fx_root != null:
		return
	# World-anchored (top_level): the effects stay where they were marked.
	_fx_root = Node3D.new()
	_fx_root.name = "ForgottenKingAttackFx"
	_fx_root.top_level = true
	add_child(_fx_root)
	_fx_root.global_transform = Transform3D.IDENTITY
	_wave_material = _overlay_material(WAVE_COLOR)
	_safe_material = _overlay_material(SAFE_COLOR)
	_wave = MeshInstance3D.new()
	_wave.name = "JudgementWave"
	var torus := TorusMesh.new()
	torus.inner_radius = 0.9
	torus.outer_radius = 1.0
	torus.rings = 48
	torus.ring_segments = 6
	_wave.mesh = torus
	_wave.material_override = _wave_material
	_wave.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_wave.visible = false
	_fx_root.add_child(_wave)
	_safe_marker = MeshInstance3D.new()
	_safe_marker.name = "SafeMarker"
	_safe_marker.material_override = _safe_material
	_safe_marker.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_safe_marker.visible = false
	_fx_root.add_child(_safe_marker)


static func _overlay_material(color: Color) -> StandardMaterial3D:
	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	material.cull_mode = BaseMaterial3D.CULL_DISABLED
	material.albedo_color = color
	return material


static func _mesh_from(points: PackedVector3Array) -> ArrayMesh:
	var mesh_value := ArrayMesh.new()
	if points.is_empty():
		return mesh_value
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = points
	mesh_value.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh_value


func _seal_prop(index: int) -> Node3D:
	while _seal_props.size() <= index:
		var prop := ROYAL_SEAL_SCENE.instantiate() as Node3D
		prop.name = "GoldenSeal%d" % _seal_props.size()
		prop.visible = false
		_fx_root.add_child(prop)
		_seal_props.append(prop)
	return _seal_props[index]
