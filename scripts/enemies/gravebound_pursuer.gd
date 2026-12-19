extends "res://scripts/enemies/dune_abomination.gd"

# ---------------------------------------------------------------------------
# THE GRAVEBOUND PURSUER: the guaranteed 15-minute hunter of Desert Dunes
# ENDLESS (BossDirector EventKind.HUNTER). The hooded hunter drags a rusted
# chain blade. The saved mesh remains available as an editor fallback.
#
# WHY IT EXTENDS THE DUNE ABOMINATION
# The whole fair-boss lifecycle is reused, never copied: harmless EMERGE at a
# marked point >= min_emerge_distance away, the rate-limited APPROACH with the
# on-screen attack gate (min_visible_seconds inside screen_margin: no
# off-screen attack), the snapshotted WINDUP, the planted ATTACK, the RECOVERY
# punish window, BURROW / HIDDEN relocation with the director's re-emerge
# warning, the DEATH collapse, bleed pausing underground, the Enemy hit /
# bleed / kill / XP / `defeated` pipeline. It is spawned ONLY by the
# BossDirector (EnemyDefinition.is_boss), so every weapon, Ultimate and skill
# damages it through Enemy.take_attributed_hit with its own DamageSource.
#
# THE THREE ATTACKS (numbers: PursuerTuning, data/bosses/
# gravebound_pursuer_tuning.tres; ranges/recovery/cooldown: the patterns in
# data/bosses/gravebound_pursuer.tres)
#   GRAVE CLEAVE  aim snapshotted on windup entry; one 150 degree, 5 m SECTOR
#                 hazard. Windup 1.2 s (the marked sector), active 0.25 s,
#                 then recovery >= 1.0 s. Walking out of a 5 m sector takes
#                 <= 5 m at 8 m/s (< 0.65 s): no dash needed.
#   DEATH FURROW  a straight 14 m x 1.5 m LANE from the boss towards the
#                 snapshotted target, split into furrow_segments pieces. The
#                 whole lane is marked for >= 1.3 s, then the pieces erupt one
#                 after another (furrow_stagger_seconds apart). The lane is
#                 shortened at the area wall (AreaBounds.distance_to_wall) and
#                 never tracks after commitment. In open desert a single
#                 lane leads a runner. A standalone phase-2 strike marks a
#                 direct lane AND one across the predicted path instead.
#   BURIAL RING   three broken ARC bands (radii 5/7/9 m, band 1 m) around
#                 the planted boss or ahead of an open-desert runner. Each ring
#                 is broken by ring_gaps_per_ring gaps whose free chord is
#                 >= ring_gap_meters (>= 3 m) at the band's INNER edge; every
#                 ring shares the same gap bearings, so straight radial
#                 corridors lead out, and the 1 m annuli between bands are
#                 free. Warnings >= 1.4 s, staggered outwards.
# Every piece is ONE HazardShape sent through Enemy.shaped_hazard_requested ->
# CombatController -> HazardField: the marked area IS the hurt area, judged by
# the Arena's one contact poll (immunity, Sand Step / Last Harvest protection,
# cures-first). This script never calls RunState and never infects directly.
#
# PHASE 2 (health <= phase2_health_fraction of max, i.e. 45000 of 90000 in
# the x100 enemy-health unit; the fraction itself is unit-free)
#   The blade is raised (visual), approach speed becomes 3.8 m/s and the next
#   attack waits phase2_raise_seconds. A Grave Cleave is then followed by ONE
#   Death Furrow (combo) whose lane is snapshotted when the cleave's active
#   time has ended and which gets its OWN full warning. Warnings are never
#   shortened, gaps never removed, nothing overlaps an active attack.
#
# NO DISPLACEMENT
#   Knockback is ignored in every state (counted in knockback_ignored), body
#   shoves are refused (accepts_body_shove false; data resistance 1.0) and
#   Ultimate pulls are refused for the "bosses" group (enemy.gd). Its only
#   motion is its own approach / relocation.
#
# LIMITS
#   at most PursuerTuning.MAX_LIVE_PIECES (24) hazard pieces per attack (the
#   shipped data needs 1 / 5 or 10 / 6); hazards are kept bounded by the HazardField
#   node cap; no projectile, no summon, no per-frame allocation besides the
#   attack plans (a handful of RefCounted shapes per attack).
# ---------------------------------------------------------------------------

const TUNING_DEFAULT := preload("res://data/bosses/gravebound_pursuer_tuning.tres")
const PursuerMotion := preload("res://scripts/presentation/actors/pursuer_motion.gd")
const CLEAVE_HAZARD_ID := &"pursuer_cleave"
const FURROW_HAZARD_ID := &"pursuer_furrow"
const RING_HAZARD_ID := &"pursuer_ring"
const OWN_KINDS: Array[int] = [BossAttackPattern.Kind.CLEAVE, BossAttackPattern.Kind.FURROW, BossAttackPattern.Kind.RING]
const PHASE2_SOUND := &"pursuer_phase2"
const PHASE2_GLOW := Color(0.85, 0.08, 0.05)
const MOUND_COLOR := Color(0.42, 0.32, 0.2)
const RAGS_COLOR := Color(0.24, 0.22, 0.2)
const BLADE_COLOR := Color(0.55, 0.5, 0.46)
const RUST_COLOR := Color(0.55, 0.26, 0.12)
const GRAVE_EYE_COLOR := Color(0.55, 0.95, 0.85)

@export var tuning: PursuerTuning = TUNING_DEFAULT

# Sanitized working copy of the tuning (see PursuerTuning FAIRNESS FLOORS).
var tune: PursuerTuning
var phase2 := false
# Seconds of this boss's own active (physics) time since it entered the tree.
var fight_time: float = 0.0
var phase2_entered_at: float = -1.0
# Phase-2 combo bookkeeping (see PHASE 2).
var combo_pending := false
var hazard_resolution_query: Callable = Callable()
var combo_active := false
# Debug fixture / tests only: prefer this pattern id at the NEXT legal attack
# (every gate still applies; consumed once).
var debug_next_pattern: StringName = &""
# The shapes of the CURRENT attack (snapshotted on windup entry).
var planned_shapes: Array[HazardShape] = []
var planned_kind: int = -1
var furrow_length_snapshot: float = 0.0
var ring_route_bearing: float = 0.0

# Hazard recipes built once from the tuning (private, never shared data).
var cleave_hazard: HazardDefinition
var furrow_hazard: HazardDefinition
var ring_hazard: HazardDefinition

# Diagnostics (validation and fight measurements; never read by gameplay).
var attacks_planned: Dictionary = {}
var combos_started: int = 0
var pieces_requested: int = 0
var max_pieces_in_attack: int = 0
var phase2_switches: int = 0

var _blade_pivot: Node3D
var _left_pivot: Node3D
var _eye_material: StandardMaterial3D
var _blade_edge_material: StandardMaterial3D


func configure_boss(boss_definition: BossDefinition, stage_value: int) -> void:
	super(boss_definition, stage_value)
	_configure_tuning()
	# Only our private definition changes. The parent's turn rate, approach
	# gates, leash and 6 m/s cap still apply to this earlier interception.
	boss.catch_up_distance = minf(boss.catch_up_distance, tune.catch_up_distance)


func _configure_tuning() -> void:
	tune = (tuning if tuning != null else PursuerTuning.new()).sanitized()
	# PLAYER HIT PROFILES (player health): each recipe carries its tuning's explicit
	# profile and a stable attack key (never the display name).
	cleave_hazard = _make_hazard(CLEAVE_HAZARD_ID, tune.cleave_color, tune.cleave_windup_seconds,
		tune.cleave_active_seconds, &"pursuer_cleave", tune.cleave_hp_damage, tune.cleave_infects,
		&"pursuer_grave_cleave")
	furrow_hazard = _make_hazard(FURROW_HAZARD_ID, tune.furrow_color, tune.furrow_warning_seconds,
		tune.furrow_active_seconds, &"pursuer_furrow_erupt", tune.furrow_hp_damage, tune.furrow_infects,
		&"pursuer_death_furrow")
	ring_hazard = _make_hazard(RING_HAZARD_ID, tune.ring_color, tune.ring_warning_seconds,
		tune.ring_active_seconds, &"pursuer_ring_erupt", tune.ring_hp_damage, tune.ring_infects,
		&"pursuer_burial_ring")


func _ready() -> void:
	if tune == null:
		_configure_tuning()
	super()


static func _make_hazard(id: StringName, color: Color, warning: float, active: float, sound: StringName,
		hp_damage: float = 0.0, infects: bool = false, key: StringName = &"") -> HazardDefinition:
	var hazard := HazardDefinition.new()
	hazard.hp_damage = hp_damage
	hazard.infects = infects
	hazard.attack_key = key
	hazard.id = id
	# The disc radius is unused by a shaped piece (HazardShape is the area).
	hazard.radius = 0.5
	# 0: the drawn edge IS the hurt edge (player centre inside the shape).
	hazard.contact_margin = 0.0
	hazard.warning_seconds = warning
	hazard.active_seconds = active
	hazard.fade_seconds = 0.3
	hazard.max_concurrent = 12
	hazard.color = color
	# Above the Abomination's markers (1): a burst of puddles never deletes a
	# telegraphed Pursuer piece the player is reading.
	hazard.cap_priority = 2
	hazard.activation_sound = sound
	hazard.ambient_sound = &""
	return hazard


# --------------------------------------------------------------- queries --

func owned_hazard_ids() -> Array[StringName]:
	# The BossDirector's lifecycle cleanup evicts EXACTLY these ids (death,
	# lost actor, result) and never any other hazard.
	return [CLEAVE_HAZARD_ID, FURROW_HAZARD_ID, RING_HAZARD_ID]


func is_phase2() -> bool:
	return phase2


func get_phase_text() -> String:
	# Short HUD hint under the boss bar: localization keys.
	match state:
		BossState.EMERGE:
			return LocText.mark("pursuer.rising_from_grave")
		BossState.WINDUP:
			if active_pattern != null:
				match int(active_pattern.kind):
					BossAttackPattern.Kind.CLEAVE:
						return LocText.mark("pursuer.grave_cleave_get_out_of")
					BossAttackPattern.Kind.FURROW:
						if planned_shapes.size() > tune.furrow_segments:
							return LocText.mark("pursuer.cross_furrow")
						return LocText.mark("pursuer.death_furrow_leave_lane")
					BossAttackPattern.Kind.RING:
						return LocText.mark("pursuer.burial_ring_walk_through_gap")
			return LocText.mark("world.attacking")
		BossState.ATTACK:
			return LocText.mark("world.attacking")
		BossState.RECOVERY:
			return LocText.mark("pursuer.stuck_in_sand_strike_now")
		BossState.BURROW, BossState.HIDDEN:
			return LocText.mark("pursuer.sinking_into_its_grave")
		BossState.APPROACH:
			if phase2 and fight_time - phase2_entered_at < tune.phase2_raise_seconds:
				return LocText.mark("pursuer.blade_is_raised")
	return ""


# ------------------------------------------------------------- behaviour --

func _behavior_velocity(delta: float, to_player: Vector3) -> Vector3:
	if not is_dead:
		fight_time += delta
		if not phase2 and health <= max_health * tune.phase2_health_fraction:
			_enter_phase2()
	return super(delta, to_player)


func _enter_phase2() -> void:
	# See PHASE 2. Only the approach speed changes (this node's sanitized
	# BossDefinition copy); a running attack keeps its full, already shown
	# warning, and the next one waits phase2_raise_seconds.
	phase2 = true
	phase2_switches += 1
	phase2_entered_at = fight_time
	boss.approach_speed = tune.phase2_approach_speed
	boss.catch_up_speed = clampf(maxf(boss.catch_up_speed, tune.phase2_approach_speed), 0.5, BossDefinition.HARD_MAX_SPEED)
	cooldown_remaining = maxf(cooldown_remaining, tune.phase2_raise_seconds)
	GameAudio.play_sfx(PHASE2_SOUND)
	if _eye_material != null:
		_eye_material.albedo_color = PHASE2_GLOW
	# A running windup/attack keeps its readable pose; the raise shows next.
	if state != BossState.WINDUP and state != BossState.ATTACK:
		_reset_pose()
	elif _blade_edge_material != null:
		_blade_edge_material.albedo_color = PHASE2_GLOW
	refresh_base_emission()


func choose_pattern(distance: float) -> BossAttackPattern:
	if debug_next_pattern != &"":
		for pattern in boss.patterns:
			if pattern.id == debug_next_pattern and distance >= pattern.min_range and distance <= pattern.max_range:
				debug_next_pattern = &""
				return pattern
	return super(distance)


func _start_windup(pattern: BossAttackPattern, to_player: Vector3) -> void:
	# Phase-2 combo: a Cleave chains ONE Furrow (decided on the Cleave's entry).
	if not combo_active:
		combo_pending = phase2 and tune.phase2_combo and pattern != null \
			and int(pattern.kind) == BossAttackPattern.Kind.CLEAVE and _pattern_of_kind(BossAttackPattern.Kind.FURROW) != null
	if pattern != null and pattern.kind == BossAttackPattern.Kind.FURROW and not _cross_furrow():
		# Limit even a dash to ~24 degrees of correction at commitment.
		var lead := (_runner_velocity() * tune.furrow_lead_seconds).limit_length(to_player.length() * 0.4)
		to_player += Vector3(lead.x, 0.0, lead.y)
	super(pattern, to_player)


func _runner_velocity() -> Vector2:
	# Keep the original close-quarters patterns by walls.
	if AreaBounds.is_bounded(arena_bounds) or not player is CharacterBody3D:
		return Vector2.ZERO
	var motion := (player as CharacterBody3D).velocity
	var travel := Vector2(motion.x, motion.z)
	if not travel.is_finite() or travel.length_squared() <= PURSUIT_PROFILE.moving_speed * PURSUIT_PROFILE.moving_speed:
		return Vector2.ZERO
	return travel


func _cross_furrow() -> bool:
	# The follow-up already chains two attacks. Never submit a partial lane
	# or evict the opening segments of our own warning with custom data.
	return phase2 and tune.phase2_cross_furrow and not combo_active and not AreaBounds.is_bounded(arena_bounds) \
		and tune.furrow_segments * 2 <= furrow_hazard.max_concurrent


func _on_windup_entered() -> void:
	# The parent snapshotted aim_origin / aim_direction already. Plan every
	# piece now, request them (their WARNING is the telegraph) and play the
	# windup cue once.
	if active_pattern == null or not OWN_KINDS.has(int(active_pattern.kind)):
		super()
		return
	planned_shapes.clear()
	planned_kind = int(active_pattern.kind)
	var recipe: HazardDefinition = null
	match planned_kind:
		BossAttackPattern.Kind.CLEAVE:
			windup_seconds = tune.cleave_windup_seconds
			recipe = cleave_hazard
			_plan_cleave()
		BossAttackPattern.Kind.FURROW:
			windup_seconds = tune.furrow_warning_seconds
			recipe = furrow_hazard
			_plan_furrow()
		BossAttackPattern.Kind.RING:
			windup_seconds = tune.ring_warning_seconds
			recipe = ring_hazard
			_plan_ring()
	last_windup_seconds = windup_seconds
	var key := String(active_pattern.id)
	attacks_planned[key] = int(attacks_planned.get(key, 0)) + 1
	var count := mini(planned_shapes.size(), PursuerTuning.MAX_LIVE_PIECES)
	for index in range(count):
		shaped_hazard_requested.emit(recipe, planned_shapes[index])
	pieces_requested += count
	max_pieces_in_attack = maxi(max_pieces_in_attack, count)
	GameAudio.play_sfx(active_pattern.telegraph_sound)


func _plan_cleave() -> void:
	var shape := HazardShape.sector(Vector2(aim_origin.x, aim_origin.z), atan2(aim_direction.z, aim_direction.x),
		tune.cleave_radius, tune.cleave_arc_degrees)
	shape.style = HazardShape.Style.BLADE
	shape.clip = arena_bounds
	planned_shapes.append(shape)


func _plan_furrow() -> void:
	# Straight, committed, wall-clipped (see THE THREE ATTACKS).
	var axis := Vector2(aim_direction.x, aim_direction.z).normalized()
	var start := Vector2(aim_origin.x, aim_origin.z)
	var lane_length := tune.furrow_length
	var to_wall := AreaBounds.distance_to_wall(arena_bounds, aim_origin, aim_direction)
	if is_finite(to_wall):
		lane_length = clampf(to_wall - 0.1, 0.0, lane_length)
	furrow_length_snapshot = lane_length
	if lane_length < 0.5:
		return
	_append_lane(start, axis, lane_length, false)
	if _cross_furrow() and is_instance_valid(player):
		var travel := _runner_velocity()
		var target := Vector2(player.global_position.x, player.global_position.z)
		var center := target + (travel * tune.furrow_warning_seconds).limit_length(tune.prediction_limit)
		var across := (axis if travel.is_zero_approx() else travel.normalized()).orthogonal()
		_append_lane(center - across * lane_length * 0.5, across, lane_length, true)


func _append_lane(start: Vector2, axis: Vector2, lane_length: float, center_out: bool) -> void:
	var segment := lane_length / float(tune.furrow_segments)
	for index: int in range(tune.furrow_segments):
		var piece := HazardShape.lane(start + axis * segment * float(index), axis.angle(), segment, tune.furrow_width * 0.5)
		piece.style = HazardShape.Style.BONES
		piece.clip = arena_bounds
		# The middle erupts at the predicted crossing time. Both wings
		# finish within the original lane's hold, including even counts.
		var beat := floori(absf(float(index) - float(tune.furrow_segments - 1) * 0.5)) if center_out else index
		piece.extra_warning = tune.furrow_stagger_seconds * float(beat)
		planned_shapes.append(piece)


func _plan_ring() -> void:
	# Shared gap bearings (radial corridors), see THE THREE ATTACKS.
	var center := Vector2(aim_origin.x, aim_origin.z)
	var gaps := tune.ring_gaps_per_ring
	var share := TAU / float(gaps)
	var roll := behavior_rng.randf()
	ring_route_bearing = roll * TAU
	var travel := _runner_velocity()
	if not travel.is_zero_approx():
		# Put the FIRST band, not the safe centre, on an uninterrupted run
		# at eruption. One draw turns all exits together to either flank.
		var offset := travel.length() * tune.ring_warning_seconds - tune.ring_radii[0]
		center = Vector2(player.global_position.x, player.global_position.z) \
			+ travel.normalized() * clampf(offset, -tune.prediction_limit, tune.prediction_limit)
		ring_route_bearing = travel.angle() + share * lerpf(0.4, 0.6, roll)
	elif AreaBounds.is_bounded(arena_bounds):
		# Keep an open corridor along the player bearing near walls.
		ring_route_bearing = atan2(aim_direction.z, aim_direction.x)
	for ring_index in range(tune.ring_radii.size()):
		var ring_radius := float(tune.ring_radii[ring_index])
		var inner := ring_radius - tune.ring_band_width * 0.5
		var outer := ring_radius + tune.ring_band_width * 0.5
		var gap := tune.gap_angle(ring_radius)
		for gap_index in range(gaps):
			var gap_center := ring_route_bearing + share * float(gap_index)
			var piece := HazardShape.arc(center, inner, outer, gap_center + gap * 0.5, share - gap)
			piece.style = HazardShape.Style.BONES
			piece.clip = arena_bounds
			piece.extra_warning = tune.ring_stagger_seconds * float(ring_index)
			planned_shapes.append(piece)


func _attack_velocity(delta: float) -> Vector3:
	# Planted while the pieces resolve; then RECOVERY or the combo follow-up.
	if active_pattern == null or not OWN_KINDS.has(int(active_pattern.kind)):
		return super(delta)
	if state_time >= attack_hold_seconds():
		_finish_attack()
	return Vector3.ZERO


func attack_hold_seconds() -> float:
	# From the first activation until the LAST piece's active time ended.
	if active_pattern == null:
		return 0.0
	match int(active_pattern.kind):
		BossAttackPattern.Kind.CLEAVE:
			return tune.cleave_active_seconds
		BossAttackPattern.Kind.FURROW:
			return tune.furrow_last_eruption() + tune.furrow_active_seconds
		BossAttackPattern.Kind.RING:
			return tune.ring_last_eruption() + tune.ring_active_seconds
	return active_pattern.attack_seconds


func _finish_attack() -> void:
	# Field clocks include the deferred spawn and any minimum active time.
	# Each Pursuer pattern's id is also its hazard id. Wait until the last
	# piece clears before showing a safe punish window or starting a combo.
	if hazard_resolution_query.is_valid() and bool(hazard_resolution_query.call(active_pattern.id)):
		return
	if combo_pending and not is_dead:
		var follow_up := _pattern_of_kind(BossAttackPattern.Kind.FURROW)
		combo_pending = false
		if follow_up != null and is_instance_valid(player):
			# A FRESH full furrow warning starts only now: the cleave's active
			# time is over, so the two attacks never overlap.
			combo_active = true
			combos_started += 1
			var to_player := player.global_position - global_position
			to_player.y = 0.0
			_start_windup(follow_up, to_player)
			return
	_set_state(BossState.RECOVERY)


func _recovery_seconds() -> float:
	if active_pattern != null and OWN_KINDS.has(int(active_pattern.kind)):
		return maxf(super(), PursuerTuning.HARD_MIN_RECOVERY)
	return super()


func _set_state(next: BossState) -> void:
	super(next)
	if state == BossState.RECOVERY or state == BossState.BURROW or state == BossState.DEATH \
			or state == BossState.APPROACH:
		combo_active = false
		if state != BossState.RECOVERY:
			combo_pending = false


func _pattern_of_kind(kind: int) -> BossAttackPattern:
	for pattern in boss.patterns:
		if int(pattern.kind) == kind:
			return pattern
	return null


func apply_knockback(_direction: Vector3, _strength: float) -> void:
	# See NO DISPLACEMENT: never moved by weapons, in any state.
	knockback_ignored += 1


func accepts_body_shove() -> bool:
	return false


func _base_glow() -> Dictionary:
	if phase2 and state == BossState.APPROACH:
		return {"color": PHASE2_GLOW, "energy": 0.55}
	return super()


# ----------------------------------------------------------------- visuals --

func _bind_custom_visual(root: Node3D, radius: float, height: float) -> void:
	super(root, radius, height)
	_sheet = visual_binding.model as PursuerMotion


func _sync_sheet() -> void:
	if _sheet == null:
		return
	_sync_body_sheet(phase2)
	if state == BossState.WINDUP:
		(_sheet as PursuerMotion).windup(active_pattern.kind, state_time, windup_seconds)
	elif state == BossState.ATTACK:
		(_sheet as PursuerMotion).strike(active_pattern.kind, state_time, tune)


func _update_windup_visual(progress: float) -> void:
	if _sheet != null:
		return
	if active_pattern == null or body_root == null or not OWN_KINDS.has(int(active_pattern.kind)):
		super(progress)
		return
	# (A custom visual has no blade / arm pivots: only the body lean applies.)
	var arms := _blade_pivot != null and _left_pivot != null
	match int(active_pattern.kind):
		BossAttackPattern.Kind.CLEAVE:
			# Blade drawn back and out to the side.
			body_root.rotation.x = 0.1 * progress
			if arms:
				_blade_pivot.rotation = Vector3(-0.5 * progress, 0.0, -1.3 * progress)
		BossAttackPattern.Kind.FURROW:
			# Blade lifted high over the hood, ready to be driven down.
			body_root.rotation.x = 0.18 * progress
			if arms:
				_blade_pivot.rotation = Vector3(-2.7 * progress, 0.0, -0.2 * progress)
		BossAttackPattern.Kind.RING:
			# Both arms raised: the grave is called up around it.
			body_root.rotation.x = 0.12 * progress
			if arms:
				_blade_pivot.rotation = Vector3(-2.3 * progress, 0.0, 0.0)
				_left_pivot.rotation = Vector3(-2.3 * progress, 0.0, 0.0)


func _update_attack_pose() -> void:
	if _sheet != null:
		return
	if body_root == null or active_pattern == null or not OWN_KINDS.has(int(active_pattern.kind)):
		super()
		return
	var arms := _blade_pivot != null and _left_pivot != null
	match int(active_pattern.kind):
		BossAttackPattern.Kind.CLEAVE:
			body_root.rotation.x = -0.25
			if arms:
				_blade_pivot.rotation = Vector3(1.1, 0.0, 1.1)
		BossAttackPattern.Kind.FURROW:
			body_root.rotation.x = -0.4
			if arms:
				_blade_pivot.rotation = Vector3(1.35, 0.0, 0.0)
		BossAttackPattern.Kind.RING:
			body_root.rotation.x = -0.3
			if arms:
				_blade_pivot.rotation = Vector3(1.0, 0.0, 0.0)
				_left_pivot.rotation = Vector3(1.0, 0.0, 0.0)


func _reset_pose() -> void:
	if body_root == null:
		return
	body_root.rotation.x = 0.0
	if _left_pivot != null:
		_left_pivot.rotation = Vector3(0.15, 0.0, 0.1)
	if _blade_pivot != null:
		# Phase 1: the blade drags in the sand; phase 2: raised overhead.
		_blade_pivot.rotation = Vector3(-2.4, 0.0, -0.25) if phase2 else Vector3(0.55, 0.0, -0.1)
	if _blade_edge_material != null:
		_blade_edge_material.albedo_color = PHASE2_GLOW if phase2 else Color(0.92, 0.9, 0.84)


func _build_body_visual(radius: float, height: float, _color: Color) -> void:
	# Hide the capsule and build a hunched gravedigger rising out of a grave
	# mound, facing -Z. Rags and flesh share hit_material (hit flash, death
	# collapse); mound, blade, eyes and bones keep their own colours. Body
	# GEOMETRY is shared (SharedGeometry, immutable); every pose is a NODE
	# transform (the inherited lane stays private and unused).
	mesh.visible = false
	_body_height = height
	body_root = Node3D.new()
	body_root.name = "PursuerBody"
	add_child(body_root)
	visual_root = body_root
	var s := radius / 1.25
	var h := height / 3.8
	var mound := _flat_material(MOUND_COLOR)
	var rags := _flat_material(RAGS_COLOR)
	var bone := _flat_material(BONE_COLOR)
	# The grave mound it is half-buried in (wider than the body, low).
	_add_part(body_root, SharedGeometry.cylinder(1.25 * s, 1.55 * s, 0.55 * h), Vector3(0.0, 0.27 * h, 0.0),
		Vector3.ZERO, mound)
	_add_part(body_root, SharedGeometry.box(Vector3(0.9, 0.18, 0.5) * s), Vector3(0.9 * s, 0.5 * h, 0.4 * s),
		Vector3(0.0, 0.5, 0.2), mound)
	# Waist and hunched torso rising out of the mound.
	_add_part(body_root, SharedGeometry.cylinder(0.85 * s, 1.0 * s, 1.2 * h), Vector3(0.0, 1.05 * h, 0.0),
		Vector3.ZERO, hit_material)
	_add_part(body_root, SharedGeometry.box(Vector3(1.9 * s, 1.15 * h, 1.15 * s)), Vector3(0.0, 2.15 * h, 0.1 * s),
		Vector3(0.28, 0.0, 0.0), hit_material)
	# Tattered shroud over the shoulders.
	_add_part(body_root, SharedGeometry.box(Vector3(2.2 * s, 0.35 * h, 1.35 * s)), Vector3(0.0, 2.75 * h, 0.15 * s),
		Vector3(0.3, 0.0, 0.0), rags)
	_add_part(body_root, SharedGeometry.box(Vector3(1.6 * s, 0.9 * h, 0.12 * s)), Vector3(0.0, 2.0 * h, 0.72 * s),
		Vector3(0.18, 0.0, 0.0), rags)
	# Hooded skull, bowed forward, with two cold grave-light eyes.
	_add_part(body_root, SharedGeometry.ball(0.55 * s), Vector3(0.0, 3.15 * h, -0.35 * s), Vector3.ZERO, hit_material)
	_add_part(body_root, SharedGeometry.cylinder(0.12 * s, 0.68 * s, 0.75 * h), Vector3(0.0, 3.45 * h, -0.2 * s),
		Vector3(-0.35, 0.0, 0.0), rags)
	_add_part(body_root, SharedGeometry.box(Vector3(0.5, 0.3, 0.1) * s), Vector3(0.0, 3.05 * h, -0.85 * s),
		Vector3.ZERO, bone)
	_eye_material = _flat_material(GRAVE_EYE_COLOR)
	for side in [-1.0, 1.0]:
		_add_part(body_root, SharedGeometry.box(Vector3(0.12, 0.08, 0.05) * s), Vector3(0.14 * float(side) * s, 3.18 * h,
			-0.9 * s), Vector3.ZERO, _eye_material)
	# Ribs showing through the rags.
	for index in range(3):
		_add_part(body_root, SharedGeometry.box(Vector3(1.2, 0.07, 0.06) * s),
			Vector3(0.0, (1.85 + 0.22 * float(index)) * h, -0.5 * s), Vector3(0.28, 0.0, 0.0), bone)
	# Left arm: a long gaunt limb clawing at the sand.
	_left_pivot = Node3D.new()
	_left_pivot.position = Vector3(-1.05 * s, 2.65 * h, -0.05 * s)
	body_root.add_child(_left_pivot)
	arm_pivots.append(_left_pivot)
	_add_part(_left_pivot, SharedGeometry.box(Vector3(0.34, 1.5, 0.34) * s), Vector3(-0.08 * s, -0.75 * h, -0.1 * s),
		Vector3(0.0, 0.0, -0.12), hit_material)
	_add_part(_left_pivot, SharedGeometry.box(Vector3(0.5, 0.25, 0.6) * s), Vector3(-0.12 * s, -1.55 * h, -0.3 * s),
		Vector3.ZERO, bone)
	# Right arm holding the GRAVE BLADE: a long iron shaft and a broad, rusted
	# spade-like blade with a bright edge (the edge turns red in phase 2).
	_blade_pivot = Node3D.new()
	_blade_pivot.name = "BladePivot"
	_blade_pivot.position = Vector3(1.05 * s, 2.65 * h, -0.05 * s)
	body_root.add_child(_blade_pivot)
	arm_pivots.append(_blade_pivot)
	_add_part(_blade_pivot, SharedGeometry.box(Vector3(0.36, 1.45, 0.36) * s), Vector3(0.08 * s, -0.7 * h, -0.05 * s),
		Vector3(0.0, 0.0, 0.1), hit_material)
	var steel := _flat_material(BLADE_COLOR)
	var rust := _flat_material(RUST_COLOR)
	_blade_edge_material = _flat_material(Color(0.92, 0.9, 0.84))
	var shaft := Node3D.new()
	shaft.name = "GraveBlade"
	shaft.position = Vector3(0.12 * s, -1.45 * h, -0.2 * s)
	_blade_pivot.add_child(shaft)
	_add_part(shaft, SharedGeometry.cylinder(0.07 * s, 0.07 * s, 2.6 * s), Vector3(0.0, 0.0, -1.0 * s),
		Vector3(PI * 0.5, 0.0, 0.0), rust)
	_add_part(shaft, SharedGeometry.box(Vector3(0.95, 0.1, 1.7) * s), Vector3(0.0, 0.0, -2.9 * s), Vector3.ZERO, steel)
	_add_part(shaft, SharedGeometry.box(Vector3(1.05, 0.12, 0.12) * s), Vector3(0.0, 0.0, -3.78 * s), Vector3.ZERO,
		_blade_edge_material)
	_add_part(shaft, SharedGeometry.box(Vector3(0.5, 0.11, 0.6) * s), Vector3(0.2 * s, 0.01, -2.4 * s), Vector3.ZERO, rust)
	_reset_pose()
