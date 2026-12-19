extends "res://scripts/enemies/enemy.gd"

# ---------------------------------------------------------------------------
# Infected Jackal: circles the player, TELEGRAPHS a committed
# directional sprint, CHARGES along that snapshotted line, then RECOVERS.
#
# WHY THIS ENEMY EXISTS
# Walkers, Runners and Tanks all walk straight at the player, so kiting in a
# straight line beats them. A Jackal circles at mid range and then sprints
# across the player's path; the player must READ the lane and step aside.
#
# STATE MACHINE (same enum style as Arena.Flow and Player.MovePhase)
#   APPROACH   run towards the player at movement_speed until within
#              ChargeAttack.circle_radius (+ a little slack).
#   CIRCLE     orbit at circle_radius for a random circle time. A telegraph
#              may start only when ALL of these hold:
#                - the cooldown since the last charge has elapsed;
#                - the Jackal is within trigger_distance of the player;
#                - it has been ON SCREEN for min_visible_seconds (no attack
#                  ever starts from off-screen, see _is_on_screen());
#                - fewer than max_concurrent_attackers enemies are already
#                  telegraphing/charging (group ATTACK_GROUP).
#              Falling far behind sends it back to APPROACH.
#   TELEGRAPH  stand still for telegraph_seconds. The aim was SNAPSHOTTED on
#              entry; a ground lane (lane_width x charge_distance) shows the
#              exact path and fills up as the sprint approaches. The body
#              glows orange and the growl plays ONCE. This is the reaction
#              window (0.7 s by default).
#   CHARGE     sprint straight along the snapshot at charge_speed (NOT
#              homing). Ends after charge_distance (the last step is
#              shortened, so the distance is never exceeded), on hitting a
#              wall, after a safety time, or when a strong knockback
#              staggers it. The lunge cue plays ONCE on entry.
#   RECOVER    stand nearly still for recover_seconds (punish window), then
#              CIRCLE again; the next telegraph waits for cooldown_seconds.
# A knockback of at least stagger_knockback during TELEGRAPH or CHARGE
# cancels the attack (the lane would no longer match the start point) and
# goes straight to RECOVER, so the scythe's base knockback and Heavy Impact
# pellets are counters.
#
# FAIRNESS RULES
# - PLAYER HIT (player health): ONLY the real CHARGE hurts. The
#   ChargeAttack profile (jackal_charge: 35 HP, no infection) is frozen into
#   ONE AttackContext when the TELEGRAPH starts; current_player_attack()
#   answers it only while the state is CHARGE and this charge has not landed
#   a hit yet. The geometry is the polled ContactArea of the sprinting body;
#   the player judge applies the global immunity and calls
#   commit_player_hit() before any feedback: at most ONE accepted hit per
#   charge. APPROACH / CIRCLE / TELEGRAPH / RECOVER bodies are harmless. A
#   charge never kills outright beyond its HP damage and never touches the
#   player's movement or camera (enemies never move the player; it only
#   collides).
# - Sand Step phasing works through the shared body collision step
#   (enemy.gd BODY COLLISIONS).
# - BODY: a circling/recovering Jackal is a heavy-ish solid body that a
#   walking player shoves only slightly (jackal.tres Body group). A CHARGE is
#   committed to its lane: _passes_enemy_bodies() lets it pass other enemies
#   (walls and the player still stop it), and neither shoves nor knockback
#   transfer can move it off the lane while TELEGRAPH/CHARGE.
# - Every timer here is advanced from _physics_process, which stops while
#   the tree is paused (pause menu, upgrade modal, result screen). There is
#   no Timer node and no tween with a callback, so nothing can fire late.
# - Charge speed/distance and the telegraph length are hard bounded by
#   ChargeAttack.sanitized().
#
# BODY
# The directional sheet follows the sprint heading and skids along its last
# direction. The mesh fallback turns its canine root. Both share the capsule
# from enemy.tscn (jackal.tres height 1.3 m) and the existing hit feedback.
#
# PIXEL PRESENTATION (specialist pixel effects; scripts/presentation/enemy_specialist_pixel_fx.gd)
# The lane is pixel cells of the EXACT snapshot (charge_origin,
# charge_direction, lane_width, charge_distance; continuous yaw): the full
# footprint from the first TELEGRAPH frame with a progressive fill, fully lit
# while the REAL CHARGE runs, hidden at RECOVER. During the real charge small
# sand scratches are spaced along the ACTUAL per-step displacement (walls
# applied); recovery, stagger and death stop new marks. No extra cue, no burst.
#
# CHARGE TRACKING (docs/ARCHITECTURE.md "Charge
# tracking"). Applies to a Jackal BOUND to a run (enemy.gd "charge impacts
# (charge tracking)", MIGRATION BOUNDARY) whose ChargeAttack opts in (jackal.tres);
# everything is frozen when the TELEGRAPH starts. A never-bound Jackal keeps
# the exact straight sprint and the ContactArea poll described above.
#   TRACKING   only the FIRST THIRD of the real sprint (nominal distance) may
#              turn the heading towards the player's current position, at
#              most 75 deg/s and 20 deg cumulative absolute turn
#              (ChargeTracking); then the heading is locked. Speed 14 m/s,
#              distance, telegraph, recovery, cooldown, the attacker slot and
#              the stagger counter are unchanged.
#   PLAYER HIT the polled ContactArea is replaced by a SWEPT contact of each
#              step's ACTUAL displacement (ChargeImpacts PLAYER: relative
#              motion, body reach, height, one world ray). A step's contact is
#              offered to the ONE judge by the next poll (is_touching_player /
#              current_player_attack), also when that step ended the sprint,
#              and it expires at this Jackal's next step (never banked).
#              Still ONE accepted hit per charge (commit_player_hit ledger).
#   ENEMIES    each normal unit swept by the sprint gets ONE forward shove
#              (0.8 m over 0.2 s, its body_shove_resistance, terrain) and NO
#              damage, credit, assist or reward (ChargeImpacts ENEMIES, once
#              per charge, path order; bosses immune).
#   WARNING    the TELEGRAPH lane stays the exact snapshot; under it the
#              subtle ChargeFanView shows every place the tracked sprint can
#              still reach. During the sprint the lane is re-placed on the
#              REMAINING path from the body's actual position and heading
#              (pixel_fx.move_lane) and the fan shrinks to the remaining
#              correction; at the lock the fan disappears and the lane alone
#              is the fixed remaining path.
#   END PATHS  stagger, death, travel / result (cancel_tracked_charge) void
#              the pending contact and close the ledger; recovery after a
#              natural end keeps only the last step's contact for one poll.
# ---------------------------------------------------------------------------

const SpecialistPixelFx := preload("res://scripts/presentation/enemy_specialist_pixel_fx.gd")
const PixelArt := preload("res://scripts/presentation/enemy_specialist_pixel_art.gd")
const ChargeTracking := preload("res://scripts/enemies/ai/charge_tracking.gd")
const ChargeFanView := preload("res://scripts/presentation/charge_fan_view.gd")

enum JackalState { APPROACH, CIRCLE, TELEGRAPH, CHARGE, RECOVER }

# Every enemy using a ChargeAttack joins this group while TELEGRAPH/CHARGE.
# Nodes leave groups automatically when freed, so a despawned or replaced
# attacker can never block the slot.
const ATTACK_GROUP := &"charge_attackers"
const TELEGRAPH_GLOW := Color(1.0, 0.42, 0.08)
const LANE_LIFT := 0.06
const EYE_COLOR := Color(0.85, 1.0, 0.2)
const STATE_HISTORY_LIMIT := 32
# Extra seconds a charge may last beyond distance / speed (wall scraping).
const CHARGE_TIME_MARGIN := 0.25

var attack: ChargeAttack
var state: JackalState = JackalState.APPROACH
# Seconds of ACTIVE play spent in the current state.
var state_time: float = 0.0
var circle_duration: float = 1.2
# +1 or -1: orbit direction, chosen per circling phase.
var orbit_sign: float = 1.0
var cooldown_remaining: float = 0.0
# Continuous on-screen time (resets to 0 whenever it leaves the screen).
var visible_time: float = 0.0
# The snapshotted sprint: start point, unit direction, distance so far.
var charge_origin := Vector3.ZERO
var charge_direction := Vector3.ZERO
var charge_travelled: float = 0.0
# Diagnostics for validation (never read by gameplay).
var telegraphs_started: int = 0
var charges_started: int = 0
var staggers: int = 0
var state_history: Array[int] = [JackalState.APPROACH]
# Test hook: -1 uses the real camera, 0 forces "off screen", 1 "on screen".
var screen_check_override: int = -1

var behavior_rng := RandomNumberGenerator.new()
var canine_root: Node3D
# The pixel lane slot of pixel_fx (see PIXEL PRESENTATION).
var lane: MeshInstance3D
var pixel_fx: SpecialistPixelFx
# Position at the previous charge step (ACTUAL displacement for the marks).
var _trace_from := Vector3.ZERO
# PLAYER HIT (player health, see FAIRNESS RULES): the frozen context of the current
# attack, its once-per-charge ledger and a diagnostic counter.
var _charge_attack: MeleeAttackContext = null
var _charge_hit_landed := false
var charge_hits_accepted: int = 0
# CHARGE TRACKING (see the header). Frozen when the TELEGRAPH starts:
# whether this attack is a bound (tracked / swept) one and its profile.
var tracking := ChargeTracking.new()
var impacts: ChargeImpactsModel = null
var fan: ChargeFanView = null
var _charge_bound := false
var _tracking_profile: ChargeTracking.Profile = null
var _charge_provenance: HitProvenance = null
# This step's sweep: the body before the move, the player's position at the
# previous Jackal step, and the swept contact offered to the next poll.
var _sweep_from := Vector3.ZERO
var _sweep_player_from := Vector3.INF
var _sweep_contact := false
var _sweep_contact_flight: int = 0
var sweep_contacts: int = 0
var sweep_contacts_voided: int = 0


func _ready() -> void:
	# Enemy._ready() sizes the capsule, builds the body (_build_body_visual)
	# and connects the contact area; then this attack is prepared.
	super()
	attack = (definition.charge_attack if definition.charge_attack != null else ChargeAttack.new()).sanitized()
	if behavior_seed != 0:
		behavior_rng.seed = behavior_seed
	else:
		behavior_rng.randomize()
	orbit_sign = -1.0 if behavior_rng.randf() < 0.5 else 1.0
	_build_lane()


# --------------------------------------------------------------- behavior --

func _behavior_velocity(delta: float, to_player: Vector3) -> Vector3:
	# Called by Enemy._physics_process (never while paused). Advances this
	# state's clock and returns the desired horizontal velocity.
	# CHARGE TRACKING: the previous step's swept contact had its poll; it
	# expires now (a contact is offered for exactly one attacker step).
	_sweep_contact = false
	state_time += delta
	cooldown_remaining = maxf(0.0, cooldown_remaining - delta)
	if _is_on_screen():
		visible_time += delta
	else:
		visible_time = 0.0
	var distance := to_player.length()
	# APPROACH is ordinary chase (enemy.gd OBELISK ZONE PURSUIT); the orbit,
	# telegraph, charge and recover keep their own authored speeds.
	if state == JackalState.APPROACH:
		if distance <= attack.circle_radius + 0.5:
			_set_state(JackalState.CIRCLE)
			return _orbit_velocity(to_player, distance)
		return to_player.normalized() * pursuit_speed()
	if state == JackalState.CIRCLE:
		if distance > attack.circle_radius + 3.0:
			_set_state(JackalState.APPROACH)
			return to_player.normalized() * pursuit_speed()
		if state_time >= circle_duration and can_start_telegraph(distance):
			_start_telegraph(to_player)
			return Vector3.ZERO
		return _orbit_velocity(to_player, distance)
	if state == JackalState.TELEGRAPH:
		_update_lane(clampf(state_time / attack.telegraph_seconds, 0.0, 1.0))
		if state_time >= attack.telegraph_seconds:
			_set_state(JackalState.CHARGE)
			return _charge_velocity(delta)
		return Vector3.ZERO
	if state == JackalState.CHARGE:
		return _charge_velocity(delta)
	# RECOVER: a short, nearly motionless punish window.
	if state_time >= attack.recover_seconds:
		_set_state(JackalState.CIRCLE)
	return Vector3.ZERO


func _after_move(delta: float) -> void:
	# Charge bookkeeping and facing. The travelled distance is the nominal
	# sprint (speed x time, shortened on the last step), so the path length
	# is bounded by charge_distance even if something slows the body down.
	if state == JackalState.CHARGE:
		# Presentation only: this step's ACTUAL displacement gets its marks
		# before the end checks below (a wall-stopped step adds nothing).
		if pixel_fx != null:
			pixel_fx.note_travel(_trace_from, global_position)
		_trace_from = global_position
		# CHARGE TRACKING: this step's swept player / enemy contacts, BEFORE the
		# end checks, so the final step of a sprint still counts.
		if _charge_bound:
			_sweep_step()
		if state == JackalState.CHARGE and (charge_travelled >= attack.charge_distance - 0.001 or is_on_wall() \
				or state_time >= attack.get_charge_seconds() + CHARGE_TIME_MARGIN):
			# NATURAL END: nothing is carried over. Every enemy contact was
			# judged and acted on in the SAME step that swept it (ChargeImpacts
			# SAME-STEP COVERAGE); there is no end-of-charge catch-up.
			_set_state(JackalState.RECOVER)
		elif state == JackalState.CHARGE and _charge_bound:
			_update_tracked_warning()
	if _heavy_motion == null:
		_face(charge_direction if state == JackalState.TELEGRAPH or state == JackalState.CHARGE else velocity)
	# ACTOR PRESENTATION: a custom visual's animation follows the attack state.
	if visual_binding != null:
		_present_action(&"windup" if state == JackalState.TELEGRAPH else (&"attack" if state == JackalState.CHARGE
			else (&"recover" if state == JackalState.RECOVER else &"")))
	if pixel_fx != null:
		pixel_fx.advance(delta)


func _orbit_velocity(to_player: Vector3, distance: float) -> Vector3:
	# Tangential motion around the player plus a gentle radial correction
	# towards circle_radius, normalized to circle_speed.
	if distance < 0.001:
		return Vector3.ZERO
	var inward := to_player / distance
	var tangent := inward.cross(Vector3.UP) * orbit_sign
	var correction := clampf(distance - attack.circle_radius, -1.5, 1.5) * 0.8
	var desired := tangent + inward * correction
	return desired.normalized() * attack.circle_speed


func _charge_velocity(delta: float) -> Vector3:
	# Straight along the snapshot. The final step is shortened so the sprint
	# covers exactly charge_distance (no overshoot past the shown lane).
	# CHARGE TRACKING: a bound, opted-in charge may first turn its heading for
	# this step's share of the tracking window (ChargeTracking WINDOW), then
	# the whole step moves along the (possibly turned) heading.
	var remaining := maxf(0.0, attack.charge_distance - charge_travelled)
	var speed := attack.charge_speed
	if delta > 0.0:
		speed = minf(speed, remaining / delta)
	var step := speed * delta
	if _charge_bound and tracking.active:
		var desired := Vector3.ZERO
		if is_run_live() and player != null and is_instance_valid(player):
			desired = player.global_position - global_position
		tracking.advance(step, desired)
		if tracking.cumulative > 0.0:
			charge_direction = tracking.heading
	charge_travelled += step
	_sweep_from = global_position
	return charge_direction * speed


func _sweep_step() -> void:
	# CHARGE TRACKING: the swept contacts of THIS step's actual displacement
	# (_sweep_from -> the post-move position). The player contact is only
	# offered to the next poll (the judge decides); the enemy impacts act now.
	var from := _sweep_from
	var to := global_position
	if impacts == null:
		return
	if player != null and is_instance_valid(player):
		var player_now := player.global_position
		var player_before := _sweep_player_from if _sweep_player_from.is_finite() else player_now
		if not _charge_hit_landed and _charge_attack != null and _charge_attack.affects_player() \
				and _sweep_charge_player(impacts, from, to, player_before, player_now):
			_sweep_contact = true
			_sweep_contact_flight = _charge_attack.flight_id
			sweep_contacts += 1
		_sweep_player_from = player_now
	if _charge_attack != null:
		_apply_charge_impacts(impacts, from, to, _charge_provenance, attack.enemy_damage, attack.enemy_shove_distance,
			attack.enemy_shove_seconds, charge_direction, _charge_attack.flight_id)


func _update_tracked_warning() -> void:
	# CHARGE TRACKING presentation: the lane on the REMAINING path from the
	# body's actual position and heading; the fan while correction is still
	# permitted, gone at the lock.
	var remaining := maxf(0.0, attack.charge_distance - charge_travelled)
	if pixel_fx != null:
		pixel_fx.move_lane(global_position, charge_direction, attack.lane_width * 0.5, remaining, LANE_LIFT)
	if fan == null:
		return
	if tracking.correction_permitted():
		fan.show_fan(global_position, charge_direction, tracking.remaining_turn_possible(), attack.lane_width * 0.5,
			remaining, LANE_LIFT * 0.5)
	else:
		fan.hide_fan()


func _void_sweep_contact() -> void:
	# A stagger, death or cancellation: the pending swept contact is dropped.
	if _sweep_contact:
		sweep_contacts_voided += 1
	_sweep_contact = false
	_sweep_contact_flight = 0


func _sweep_contact_live() -> bool:
	return _sweep_contact and _charge_attack != null and _sweep_contact_flight == _charge_attack.flight_id


func _charge_attack_running(flight: int) -> bool:
	# enemy.gd hook: this exact charge is still sprinting.
	return not is_dead and state == JackalState.CHARGE and _charge_attack != null and _charge_attack.flight_id == flight


func cancel_tracked_charge() -> void:
	# Travel / result (CombatController, group ChargeTracking.CHARGER_GROUP):
	# a telegraph or sprint ends NOW, with no stale contact, impact or warning.
	if is_dead:
		return
	_void_sweep_contact()
	if state == JackalState.TELEGRAPH or state == JackalState.CHARGE:
		_set_state(JackalState.RECOVER)
	else:
		_end_attack()


func tracking_snapshot() -> Dictionary:
	# Diagnostics (tests, inspector; a new dictionary per call).
	return {"bound": _charge_bound, "profile": _tracking_profile.describe() if _tracking_profile != null else {},
		"tracking": tracking.snapshot(), "impacts": impacts.snapshot() if impacts != null else {},
		"enemy": charge_impact_snapshot(), "sweep_contact": _sweep_contact, "sweep_contacts": sweep_contacts,
		"sweep_contacts_voided": sweep_contacts_voided, "fan": fan.state() if fan != null else {},
		"direction": charge_direction}


func can_start_telegraph(distance: float) -> bool:
	# The offscreen/fairness guard (see FAIRNESS RULES). Public for tests.
	if is_dead or cooldown_remaining > 0.0:
		return false
	if distance > attack.trigger_distance:
		return false
	if visible_time < attack.min_visible_seconds:
		return false
	return get_tree().get_nodes_in_group(ATTACK_GROUP).size() < attack.max_concurrent_attackers


func _start_telegraph(to_player: Vector3) -> void:
	# Snapshot the aim NOW; it never changes until RECOVER.
	var direction := to_player
	direction.y = 0.0
	if direction.length_squared() < 0.0001:
		direction = -global_transform.basis.z
		direction.y = 0.0
	charge_direction = direction.normalized()
	charge_origin = global_position
	charge_travelled = 0.0
	# PLAYER HIT (player health): this attack's profile is frozen NOW.
	_charge_attack = MeleeAttackContext.new(MeleeAttackContext.TEAM_ENEMY, get_instance_id(), telegraphs_started + 1,
		DamageSource.NONE, attack.infects, false, &"", attack.attack_key, null, attack.hp_damage)
	_charge_hit_landed = false
	# CHARGE TRACKING: bound or legacy, the profile and the
	# enemy-owned provenance are frozen NOW for this whole attack.
	_void_sweep_contact()
	_charge_bound = is_run_bound()
	_tracking_profile = ChargeTracking.make_profile(attack.tracking_enabled, attack.tracking_window_fraction,
		attack.tracking_turn_rate_degrees, attack.tracking_max_turn_degrees) if _charge_bound else ChargeTracking.Profile.new()
	_charge_provenance = make_charge_provenance(attack.attack_key, _charge_attack.flight_id, attack.enemy_damage > 0.0) \
		if _charge_bound else null
	if _charge_bound and impacts == null:
		impacts = ChargeImpactsModel.new()
	_set_state(JackalState.TELEGRAPH)
	if _charge_bound:
		add_to_group(ChargeTracking.CHARGER_GROUP)
		_show_telegraph_fan()


func _set_state(next: JackalState) -> void:
	# The only place the state changes. Entry effects (group slot, lane,
	# sounds, glow, timers) live here so every path into a state looks the
	# same, mirroring Arena._set_flow() / Player._set_move_phase().
	if next == state or is_dead:
		return
	state = next
	state_time = 0.0
	state_history.append(next)
	if state_history.size() > STATE_HISTORY_LIMIT:
		state_history.remove_at(0)
	match next:
		JackalState.CIRCLE:
			circle_duration = behavior_rng.randf_range(attack.circle_time_min, attack.circle_time_max)
			# Occasionally reverse the orbit so circling is less predictable.
			if behavior_rng.randf() < 0.35:
				orbit_sign = -orbit_sign
		JackalState.TELEGRAPH:
			add_to_group(ATTACK_GROUP)
			telegraphs_started += 1
			_show_lane()
			# One growl per telegraph (throttled per group in sound_bank.gd).
			GameAudio.play_sfx(definition.telegraph_sound)
		JackalState.CHARGE:
			charge_travelled = 0.0
			charges_started += 1
			_trace_from = global_position
			# CHARGE TRACKING: the REAL sprint starts the tracker and the
			# once-per-charge enemy ledger (a bound attack only).
			_sweep_from = global_position
			_void_sweep_contact()
			if _charge_bound and _charge_attack != null:
				tracking.begin(_charge_attack.flight_id, charge_direction, attack.charge_distance, attack.charge_speed,
					_tracking_profile)
				if impacts != null:
					impacts.begin(_charge_attack.flight_id)
				_sweep_player_from = player.global_position if player != null and is_instance_valid(player) else Vector3.INF
			if pixel_fx != null:
				pixel_fx.set_lane_committed()
				pixel_fx.begin_travel()
			GameAudio.play_sfx(definition.attack_sound)
		JackalState.RECOVER:
			_end_attack()
		JackalState.APPROACH:
			_end_attack()
	refresh_base_emission()


func _end_attack() -> void:
	# Leaving TELEGRAPH/CHARGE: free the attack slot, hide the lane and start
	# the cooldown (only if an attack was actually under way).
	if is_in_group(ATTACK_GROUP):
		remove_from_group(ATTACK_GROUP)
		cooldown_remaining = attack.cooldown_seconds
	if pixel_fx != null:
		pixel_fx.hide_lane()
		pixel_fx.end_travel()
	# CHARGE TRACKING: the tracker, the enemy ledger and the fan end with the
	# attack (a natural end keeps only the last step's swept contact for one
	# poll; stagger / death / cancel void it before calling this).
	tracking.end()
	if impacts != null:
		impacts.close()
	if fan != null:
		fan.hide_fan()
	if is_in_group(ChargeTracking.CHARGER_GROUP):
		remove_from_group(ChargeTracking.CHARGER_GROUP)


func apply_knockback(direction: Vector3, strength: float) -> void:
	# The shared push first (resistance, clamp), then the stagger rule.
	super(direction, strength)
	if is_dead:
		return
	if (state == JackalState.TELEGRAPH or state == JackalState.CHARGE) \
			and knockback_velocity.length() >= attack.stagger_knockback:
		staggers += 1
		# A stagger is a legitimate counter: no pending contact survives it.
		_void_sweep_contact()
		_set_state(JackalState.RECOVER)


func _on_death() -> void:
	# A dead Jackal frees its attack slot and hides its lane (and every pixel
	# accent) at once.
	_void_sweep_contact()
	_end_attack()
	if pixel_fx != null:
		pixel_fx.clear()
	if fan != null:
		fan.clear()


func is_attacking() -> bool:
	return state == JackalState.TELEGRAPH or state == JackalState.CHARGE


func current_player_attack() -> MeleeAttackContext:
	# PLAYER HIT (see FAIRNESS RULES): the frozen profile during the real
	# CHARGE until its one accepted hit; null in every other state.
	# CHARGE TRACKING: also for the ONE poll after the sprint's final step when
	# that step really swept the player (its contact expires at the next step).
	if is_dead or is_queued_for_deletion() or _charge_hit_landed:
		return null
	if state != JackalState.CHARGE and not _sweep_contact_live():
		return null
	if _charge_attack == null or not _charge_attack.affects_player():
		return null
	return _charge_attack


func is_touching_player() -> bool:
	# CHARGE TRACKING: a bound sprint touches the player only through its
	# SWEPT contact (the actual per-step displacement; see the header). Every
	# other state and every never-bound Jackal keeps the ContactArea overlap.
	if _charge_bound and (state == JackalState.CHARGE or _sweep_contact_live()):
		return not is_dead and _sweep_contact_live()
	return super()


func commit_player_hit(hit_attack: MeleeAttackContext) -> void:
	# The judge ACCEPTED a hit of this charge: no second one from it.
	if hit_attack != null and hit_attack == _charge_attack:
		_charge_hit_landed = true
		charge_hits_accepted += 1


func get_charge_attack() -> MeleeAttackContext:
	# The frozen context of the current / last charge (tests, inspector).
	return _charge_attack


func _passes_enemy_bodies() -> bool:
	# The sprint follows the shown lane through a crowd (see BODY above).
	return state == JackalState.CHARGE


func accepts_body_shove() -> bool:
	# A walking push never moves a telegraphing or charging Jackal off the
	# snapshotted lane (only a strong weapon knockback staggers it).
	return super() and not is_attacking()


func _is_on_screen() -> bool:
	# True when the body's centre projects inside the viewport, at least
	# screen_margin pixels from the edge, and is in front of the camera.
	if screen_check_override >= 0:
		return screen_check_override == 1
	if not is_inside_tree():
		return false
	var camera := get_viewport().get_camera_3d()
	if camera == null or not camera.is_inside_tree():
		return false
	var point := global_position + Vector3.UP * 0.65
	if camera.is_position_behind(point):
		return false
	var rect := get_viewport().get_visible_rect().grow(-attack.screen_margin)
	return rect.has_point(camera.unproject_position(point))


func _base_glow() -> Dictionary:
	# The telegraph/charge glow outranks the elite glow (EMISSION LAYERS).
	if state == JackalState.TELEGRAPH or state == JackalState.CHARGE:
		return {"color": TELEGRAPH_GLOW, "energy": 1.6}
	return super()


# ------------------------------------------------------------------ visuals --

func _update_heavy_motion(_delta: float, _aim: Vector3) -> void:
	# Tracking can still turn the charge. Keep its final heading through
	# the skid, even if a shove or stagger changes the body's velocity.
	var old_facing := _heavy_motion.facing
	match state:
		JackalState.TELEGRAPH:
			_heavy_motion.set_combat_motion(Vector3.ZERO, charge_direction, &"windup", state_time / attack.telegraph_seconds)
		JackalState.CHARGE:
			_heavy_motion.set_charge_motion(charge_direction, state_time)
		JackalState.RECOVER:
			_heavy_motion.set_combat_motion(Vector3.ZERO, charge_direction, &"recover", state_time / attack.recover_seconds)
		_:
			_heavy_motion.set_motion(velocity, Vector3.ZERO)
	if ground_shadow != null and old_facing != _heavy_motion.facing:
		ground_shadow.rotation.y = _heavy_motion.facing * PI * 0.25


func _face(direction: Vector3) -> void:
	# Turn the canine body (never the hitbox) towards a horizontal direction.
	direction.y = 0.0
	if canine_root == null or direction.length_squared() < 0.01:
		return
	canine_root.rotation.y = atan2(-direction.x, -direction.z)


func _bind_custom_visual(root: Node3D, _radius: float, _height: float) -> void:
	# ACTOR PRESENTATION: the custom visual is the body the Jackal turns.
	canine_root = root


func _custom_visual_faces_itself() -> bool:
	return true


func _build_body_visual(_radius: float, _height: float, _color: Color) -> void:
	# Hide the capsule and build a low, long, dog-like body facing -Z. Every
	# fur part uses hit_material (one private material per Jackal).
	mesh.visible = false
	canine_root = Node3D.new()
	canine_root.name = "CanineBody"
	add_child(canine_root)
	visual_root = canine_root
	# [size, position] boxes: body, chest, head, snout, four legs, tail.
	var parts := [
		[Vector3(0.44, 0.42, 1.05), Vector3(0.0, 0.78, 0.0)],
		[Vector3(0.38, 0.4, 0.32), Vector3(0.0, 0.93, -0.5)],
		[Vector3(0.32, 0.3, 0.36), Vector3(0.0, 1.08, -0.74)],
		[Vector3(0.18, 0.16, 0.3), Vector3(0.0, 1.0, -1.02)],
		[Vector3(0.12, 0.6, 0.12), Vector3(0.15, 0.3, -0.38)],
		[Vector3(0.12, 0.6, 0.12), Vector3(-0.15, 0.3, -0.38)],
		[Vector3(0.12, 0.6, 0.12), Vector3(0.15, 0.3, 0.38)],
		[Vector3(0.12, 0.6, 0.12), Vector3(-0.15, 0.3, 0.38)],
		[Vector3(0.1, 0.1, 0.48), Vector3(0.0, 0.92, 0.72)],
	]
	# Geometry comes from SharedGeometry (immutable, shared by every Jackal);
	# the tail droop and facing are NODE transforms, materials stay private.
	var tail: MeshInstance3D = null
	for part in parts:
		tail = _add_part(SharedGeometry.box(part[0]), part[1], hit_material)
	# The last part is the tail: let it droop a little.
	tail.rotation.x = 0.45
	# Pointed ears.
	for side in [-1.0, 1.0]:
		_add_part(SharedGeometry.prism(Vector3(0.13, 0.22, 0.07)), Vector3(0.1 * side, 1.33, -0.68), hit_material)
	# Glowing sickly eyes (their own unshaded material; they do not flash).
	var eye_material := StandardMaterial3D.new()
	eye_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	eye_material.albedo_color = EYE_COLOR
	for side in [-1.0, 1.0]:
		_add_part(SharedGeometry.box(Vector3(0.06, 0.05, 0.04)), Vector3(0.09 * side, 1.14, -0.93), eye_material)


func _add_part(shape: PrimitiveMesh, position_value: Vector3, material: Material) -> MeshInstance3D:
	var part := MeshInstance3D.new()
	part.mesh = shape
	part.material_override = material
	part.position = position_value
	canine_root.add_child(part)
	return part


func _build_lane() -> void:
	# The ground telegraph (see PIXEL PRESENTATION): a pixel-cell lane of the
	# exact sprint size whose fill grows from the Jackal to the end of the lane
	# while the telegraph runs. pixel_fx is a top_level child: world-anchored,
	# freed together with this Jackal; its plane is shared, its material private.
	pixel_fx = SpecialistPixelFx.new()
	add_child(pixel_fx)
	pixel_fx.setup(self, PixelArt.FAMILY_JACKAL)
	lane = pixel_fx.lane_node()


func _show_telegraph_fan() -> void:
	# CHARGE TRACKING: the whole reachable fan of the coming sprint, from the
	# snapshot (the largest correction its frozen profile can ever make).
	# The fan node is created LAZILY by the first bound, opted-in telegraph
	# (a never-bound or non-tracking Jackal never builds one; the Jackal's own
	# lane outline / base colours; see ChargeFanView).
	var turn := ChargeTracking.max_possible_turn(_tracking_profile, attack.charge_distance, attack.charge_speed)
	if turn <= 0.0:
		if fan != null:
			fan.hide_fan()
		return
	if fan == null:
		fan = ChargeFanView.new()
		add_child(fan)
		fan.setup(PixelArt.JACKAL_GROUND[0], PixelArt.JACKAL_GROUND[1])
	fan.show_fan(charge_origin, charge_direction, turn, attack.lane_width * 0.5, attack.charge_distance, LANE_LIFT * 0.5)


func _show_lane() -> void:
	# The lane's local -Z points along the snapshot; its start is charge_origin.
	if pixel_fx == null:
		return
	pixel_fx.show_lane(charge_origin, charge_direction, attack.lane_width * 0.5, attack.charge_distance, LANE_LIFT)
	_update_lane(0.0)


func _update_lane(progress: float) -> void:
	# progress 0..1 through the telegraph: the fill grows from the start, so
	# the moment of the sprint is predictable (the full lane is always drawn).
	if pixel_fx != null:
		pixel_fx.set_lane_progress(progress)


func _allows_crowd_rest() -> bool:
	# Phase/charge motion and attack bookkeeping always resolve at full rate.
	return false


func _terrain_steering_kind() -> int:
	# TERRAIN STEERING (enemy.gd): APPROACH is ground pursuit; CIRCLE is an
	# authored orbit that may be led around a cactus and then resumes; the
	# standing TELEGRAPH, the committed CHARGE along its snapshotted lane and
	# the RECOVER punish window never steer (their rules stay exact).
	match state:
		JackalState.APPROACH:
			return TerrainSteering.KIND_PURSUIT
		JackalState.CIRCLE:
			return TerrainSteering.KIND_AUTHORED
	return TerrainSteering.KIND_NONE
