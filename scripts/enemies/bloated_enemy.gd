extends "res://scripts/enemies/enemy.gd"

# ---------------------------------------------------------------------------
# Bloated Zombie: a slow, tough, visibly swollen RANGED enemy that keeps its
# distance and bombards the player with a telegraphed poison lob; its REAL
# death leaves one temporary infectious puddle.
#
# WHAT THIS SCRIPT DOES (and what it deliberately does not)
# The Bloated is the first user of the shared enemy AI
# building blocks (scripts/enemies/ai/, docs/ARCHITECTURE.md "Enemy AI core"):
#   EnemyAIContext  ai_context   its target / condition facts (values only)
#   RangeIntent     range_intent APPROACH / HOLD / RETREAT with hysteresis
#   AttackPhase     spit_phase   the spit's READY / WINDUP / COOLDOWN clock
# All three are owned by THIS body, created with it and never shared. The
# physical motion is still the ONE Enemy._physics_process / move_and_slide;
# this script only answers the enemy.gd hooks (_behavior_velocity,
# _terrain_steering_kind, _after_move, _base_glow, _on_death, _exit_tree).
# The puddle is pure DATA: bloated.tres sets EnemyDefinition.death_hazard, and
# enemy.gd emits hazard_requested ONCE in its death path. Distance cleanup,
# cap replacement and scene changes never emit it, so they leave no puddle.
#
# BODY
# The normal capsule (wide and tall from bloated.tres, so bullets on the
# Y = 0.9 plane always hit the real hitbox) gets a big belly sphere and a few
# glowing pustules as CHILDREN of the capsule mesh:
#   - the belly shares hit_material, so the hit flash covers it;
#   - the death squash scales the capsule mesh (visual_root), the breathing
#     scales only the belly, so the two never fight over the same property;
#   - breathing is driven by active physics time, so it freezes with pause.
#
# RANGED MODE vs LEGACY CHASE (enemy AI core)
# Ranged mode = a spit module (EnemyDefinition.spit_attack) AND a bound
# HostileProjectiles service (CombatController.track_enemy). Without either
# (an editor scene, a hand-placed sandbox body, data without spit) the body
# keeps the OLD behaviour exactly: the inherited straight chase, no facing,
# no intent. A service that was bound but is CLOSED (secured finale, RESULT,
# teardown; a FREED service counts as closed) or not PLAYING (pause, modal,
# travel) is NOT "no service" either: it is ranged mode with EVERY voluntary
# AI action stopped (see the context's SERVICE_* states):
#   - zero voluntary velocity (no approach, retreat or steering request), no
#     facing turn, no intent decision, no attack start, no fire;
#   - no AI clock ages: active age / visible time / line memory, the spit
#     phase and retry, the intent's cornered-fallback timers (note_motion is
#     only fed on LIVE steps) and the target facts all stay frozen, so
#     nothing catches up when the service is live again;
#   - a running warning is cancelled at once by a CLOSED service (no shot).
# Physical motion is NOT an AI action: knockback, body shoves and Ultimate
# pulls are still added by the one enemy.gd movement loop. Only a NEVER-bound
# service (hostile == null) keeps the exact legacy chase.
#
# DISTANCE HOLDING (RangeIntent; data: EnemyDefinition.range_band, a
# RangeBand copied and sanitized per body, then fitted inside the spit's own
# 3..7 m range; shipped band 4.2..5.8 m, hysteresis 0.3 m)
#   APPROACH  beyond 6.1 m until 5.8 m: the inherited chase
#             (Enemy._behavior_velocity: pursuit_speed(), obelisk factor
#             included), steered by the ordinary KIND_PURSUIT terrain rule.
#   HOLD      inside the band: no voluntary motion; the body turns to face
#             the player and waits for its spit.
#   RETREAT   below 3.9 m until 4.2 m: AWAY from the player at the SAME
#             pursuit_speed() (never faster). Terrain steering is asked as
#             KIND_AUTHORED, so walls / cacti are followed relative to the
#             RETREAT direction itself and the pursuit rule can never turn
#             it back towards the player. A retreat has its OWN goal, so it
#             may navigate scenery even inside enemy.gd's near-player zone
#             (_terrain_observes_near_player answers true for it); pressing
#             the player itself is still never a detour. A retreat that stays
#             blocked with no local route (sealed corner, U-pocket, crowd)
#             falls back to HOLD for a bounded time (RangeIntent CORNERED
#             FALLBACK), then tries again.
#   Pressures (one value per step, from context facts):
#   - the spit's own line-of-sight check reported a BLOCKED line (recycled
#     result, remembered 1.5 s; no extra ray): APPROACH through the normal
#     pursuit steering until a clear check, so a body behind a wall
#     repositions instead of holding and retrying forever;
#   - live but off screen: close in to the band's inner edge (it walks into
#     view; it still never spits off screen: the spit gate is unchanged).
#   On every intent change Enemy.notify_locomotion_intent_changed() wakes a
#   crowd rest and cancels a terrain detour chosen for the old goal. The
#   crowd rest itself stays enabled; the intent and the spit clocks run in
#   _behavior_velocity(), which enemy.gd calls even while the motion rests.
#   The REAL player offset (contact, infection, near-player rules) is never
#   replaced by the steering goal.
#
# POISON SPIT (ballistic lob; data: EnemyDefinition.spit_attack = SpitAttack,
# scripts/definitions/spit_attack.gd; pool and budgets: the run's
# HostileProjectiles). Clock: spit_phase (AttackPhase), advanced ONCE per
# ACTIVE step (only while the service is live, i.e. PLAYING; pause, modals,
# travel and a closed run never advance it, so nothing catches up).
#   READY    a start needs: alive and visible, >= 2 s active age, >= 0.75 s
#            CONTINUOUSLY on screen (both in ai_context), the player on the
#            same level 3..7 m away (flat; the SPIT's own range, not the
#            movement band), cooldown and retry over, ONE clear WORLD ray to
#            the player, then a run-wide warning slot (max 2, which also
#            reserves the shot's pool slot; max 12 live spits). A refused
#            start (line, budget) waits retry_seconds (AttackPhase.refuse).
#   WINDUP   the 0.9 s WARNING: no voluntary motion and no terrain steering
#            (knockback, shoves and pulls are still added by enemy.gd). At
#            the START the player's GROUND point is captured as spit_target
#            and never updated: a flat landing marker lies on it, a chevron
#            hint points to it, the belly turns towards it (and stays turned:
#            the facing logic pauses) and a pixel charge swells. ONE cue.
#   FIRE     the ONE-TIME event at the end of the windup (AttackPhase claims
#            it on exactly one advance per windup; a zero / repeated /
#            reentrant step never republishes it): ONE ballistic lob leaves
#            the belly front at shot_height towards the fixed target from the
#            body's REAL current position (HostileProjectiles.launch). An
#            impossible lob or a blocked body -> spawn line is refused. Fired
#            or refused, the attack ends and the 7 s COOLDOWN starts. The
#            windup is finished BEFORE the service is called, so a reentrant
#            cancel / close / death from inside launch finds no windup: no
#            second cooldown, cancel count, cue or launch, and the slot is
#            released exactly once by this body.
#   Every end path is synchronous and idempotent (AttackPhase.finish /
#   abort return false the second time): a real death, despawn / cap
#   replacement / travel clean-up (_exit_tree), travel and close through the
#   pool (cancel_spit_warning) and a closed service never fire later and
#   always release the warning slot. A spit already flying keeps flying
#   after its Bloated dies (its AttackContext keeps only the instance id).
#   WARNING ART (charge, hint, marker; owned by THIS body, built lazily ONCE
#   and reused): attaching a part (child_entered_tree) and showing a part
#   (visibility_changed) are callback boundaries where any of the end paths
#   above may run synchronously. All three parts are therefore created hidden
#   and assigned before the first add_child, the warning is revalidated
#   (_spit_warning_active: alive, windup still running) after the
#   attach and after EACH part is shown, and a failed revalidation hides all
#   three and stops the step: no part comes back, nothing fires, and the
#   next warning reuses the complete set.
#
# LEGACY PROPERTY ADAPTERS
# spit_state (SPIT_READY / SPIT_WARNING), spit_warning_left, spit_cooldown,
# spit_retry, spit_age and spit_visible_time keep their old names and value
# meanings, but they are DELEGATING properties over spit_phase / ai_context
# (no second copy of any clock). Writing them primes the model the way the
# old plain fields were primed by fixtures (AttackPhase prime_*): it never
# reserves a slot, starts a warning cue or fires.
# Body contact, health, XP, drops, death and the ONE death puddle are
# unchanged; nothing here touches the director, spawns or boss pacing.
# ---------------------------------------------------------------------------

const PUSTULE_COLOR := Color(0.62, 1.0, 0.25)
# Breaths per second and how much the belly swells (fraction of its size).
const BREATH_RATE := 0.55
const BREATH_DEPTH := 0.06
const SpitAttackScript := preload("res://scripts/definitions/spit_attack.gd")
const SpitArt := preload("res://scripts/presentation/bloated_spit_art.gd")
const AttackPhase := preload("res://scripts/enemies/ai/attack_phase.gd")
const RangeIntent := preload("res://scripts/enemies/ai/range_intent.gd")
const EnemyAIContext := preload("res://scripts/enemies/ai/enemy_ai_context.gd")
const SPIT_READY := 0
const SPIT_WARNING := 1
# Ground lift of the chevron hint and its length along the aim (metres).
const HINT_LIFT := 0.07
const HINT_LENGTH := 2.4
# Diameter of the flat landing marker on the fixed target (metres).
const MARKER_SIZE := 1.1
# How fast the belly turns towards the player outside a warning (rad/s of
# exponential approach; presentation of the ranged stance only).
const FACE_TURN_RATE := 5.0

var belly: MeshInstance3D
var _breath_phase: float = 0.0
# Enemy AI core models (see the header). Created with the body, never shared.
var ai_context: EnemyAIContext = EnemyAIContext.new()
var spit_phase: AttackPhase = AttackPhase.new()
var range_intent: RangeIntent = RangeIntent.new()
# Spit module (see POISON SPIT). spit = the sanitized SpitAttack copy (null:
# no ranged attack); hostile = the run's HostileProjectiles (null: none).
var spit: Resource = null
var hostile: Node = null
# True once a real service was bound. Kept separately from `hostile` so a
# service that was bound and later FREED is a CLOSED service (no voluntary
# AI action), never mistaken for "never bound" (the legacy chase).
var _hostile_bound := false

# LEGACY PROPERTY ADAPTERS (see the header): views of spit_phase / ai_context.
var spit_state: int:
	get:
		return SPIT_WARNING if spit_phase.phase == AttackPhase.WINDUP else SPIT_READY
	set(value):
		spit_phase.prime_windup(value == SPIT_WARNING)
var spit_warning_left: float:
	get:
		return spit_phase.windup_left()
	set(value):
		spit_phase.prime_windup_left(value)
var spit_cooldown: float:
	get:
		return spit_phase.cooldown_left()
	set(value):
		spit_phase.prime_cooldown(value)
var spit_retry: float:
	get:
		return spit_phase.retry_left
	set(value):
		spit_phase.prime_retry(value)
var spit_age: float:
	get:
		return ai_context.active_age
	set(value):
		ai_context.active_age = maxf(value, 0.0) if is_finite(value) else 0.0
var spit_visible_time: float:
	get:
		return ai_context.visible_time
	set(value):
		ai_context.visible_time = maxf(value, 0.0) if is_finite(value) else 0.0

var spit_direction := Vector3.ZERO
# The player's ground point captured at the warning's start (fixed).
var spit_target := Vector3.INF
# Test hook: -1 uses the real camera, 0 forces "off screen", 1 "on screen".
var screen_check_override: int = -1
var spit_charge: Sprite3D
var spit_hint: Sprite3D
var spit_marker: Sprite3D
# True only while _attach_spit_art adds the three parts (a reentrant
# _show_spit_warning from a child_entered_tree callback returns early).
var _spit_art_attaching := false
var _spit_ray: PhysicsRayQueryParameters3D = null
# Motion bookkeeping of the current step for the cornered fallback: where the
# body stood when it asked for motion and how far it asked to move (metres).
var _step_origin := Vector3.ZERO
var _step_request: float = 0.0
# True only for a step whose voluntary velocity was decided with a LIVE
# service: only such steps feed the cornered fallback (see RANGED MODE).
var _step_live := false
# Diagnostics (tests, inspector; gameplay never reads them).
var spit_warnings: int = 0
var spit_shots: int = 0
var spit_cancels: int = 0
var spit_refusals: int = 0
var spit_los_blocked: int = 0
var spit_sound_requests: int = 0
var intent_changes: int = 0


func bind_hostile_projectiles(service: Node) -> void:
	# CombatController.track_enemy, BEFORE the body enters the tree.
	hostile = service
	_hostile_bound = service != null


func _ready() -> void:
	super()
	var source: Resource = definition.spit_attack if definition != null else null
	if source != null and source.get_script() == SpitAttackScript:
		spit = source.call(&"sanitized")
	ai_context.instance_seed = behavior_seed if behavior_seed != 0 else get_instance_id()
	if spit != null:
		_sync_spit_phase()
		range_intent.configure(definition.range_band, float(spit.get(&"min_range")), float(spit.get(&"max_range")))
	_refresh_service_state()


func _sync_spit_phase() -> void:
	# The phase durations come from THIS body's own spit copy (a test or a
	# future modifier may edit that copy; the shared resource never changes).
	spit_phase.configure(float(spit.get(&"warning_seconds")), float(spit.get(&"cooldown_seconds")),
		float(spit.get(&"retry_seconds")))


func _custom_visual_faces_itself() -> bool:
	# The belly-facing rule (_face_target / the spit aim) turns visual_root.
	return true


func _build_body_visual(radius: float, height: float, _color: Color) -> void:
	# The capsule mesh is centred at height / 2; children use its local space.
	# Geometry is SHARED (SharedGeometry, immutable): breathing scales the
	# belly NODE, never its mesh. Materials below stay private per enemy.
	belly = MeshInstance3D.new()
	belly.name = "Belly"
	belly.mesh = SharedGeometry.sphere(radius * 1.12, radius * 1.9)
	belly.material_override = hit_material
	# Slightly below the capsule centre and pushed forward a little: a sagging
	# gut is readable from the tilted top-down camera.
	belly.position = Vector3(0.0, -height * 0.06, -radius * 0.18)
	mesh.add_child(belly)
	# Pustules: small unshaded spheres on the belly surface. Their material is
	# separate (they keep glowing while the skin flashes white).
	var pustule_material := StandardMaterial3D.new()
	pustule_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	pustule_material.albedo_color = PUSTULE_COLOR
	var spots := [
		Vector3(0.55, 0.25, -0.55), Vector3(-0.6, 0.1, -0.45), Vector3(0.15, 0.45, -0.75),
		Vector3(-0.25, -0.2, -0.8), Vector3(0.7, -0.15, 0.2),
	]
	for index in range(spots.size()):
		var spot: Vector3 = spots[index]
		var pustule := MeshInstance3D.new()
		var size := 0.11 + 0.03 * float(index % 3)
		pustule.mesh = SharedGeometry.sphere(size, size * 2.0)
		pustule.material_override = pustule_material
		pustule.position = spot.normalized() * radius * 1.05
		belly.add_child(pustule)


func _after_move(delta: float) -> void:
	# CORNERED FALLBACK input: requested vs real planar motion of this step
	# (a resting or blocked body made none). Ranged mode, LIVE steps only: a
	# frozen or closed step must not age (or reset) the fallback timers.
	if uses_range_intent() and not is_dead and _step_live:
		var moved := Vector2(global_position.x - _step_origin.x, global_position.z - _step_origin.z).length()
		range_intent.note_motion(_step_request, moved, delta)
	_step_request = 0.0
	_step_live = false
	# ACTOR PRESENTATION: a custom visual winds up during the spit warning.
	if visual_binding != null and _heavy_motion == null:
		_present_action(&"windup" if spit_state == SPIT_WARNING else &"")
	# Slow breathing swell (belly only; see BODY). Active time only.
	if belly == null:
		return
	_breath_phase = fmod(_breath_phase + delta * BREATH_RATE, 1.0)
	var swell := 1.0 + BREATH_DEPTH * sin(_breath_phase * TAU)
	if spit_state == SPIT_WARNING and spit != null:
		# The charging gut swells visibly harder during the warning.
		swell += 0.12 * spit_progress()
	belly.scale = Vector3(swell, 1.0 + (swell - 1.0) * 0.5, swell)


func _update_heavy_motion(delta: float, _facing: Vector3) -> void:
	# Follow the same turn as the body when holding range or backpedalling.
	# During a warning the projectile aims at the committed target instead.
	var warning := spit_state == SPIT_WARNING
	var aim := Vector3.ZERO
	if warning:
		aim = _aim_now()
	elif uses_range_intent() and ai_context.has_target:
		aim = -visual_root.basis.z
	var elapsed := delta if not uses_range_intent() or ai_context.is_service_live() else 0.0
	_present_action(_heavy_motion.advance_spit(elapsed, velocity, aim, warning, spit_progress()))


# -------------------------------------------------------- behaviour hooks --

func _behavior_velocity(delta: float, to_player: Vector3) -> Vector3:
	# Called by enemy.gd every step, also while the crowd rest parks the
	# motion query, so target facts, intent and spit clocks never stall.
	# The service state is read ONCE per step, first; everything below uses
	# that one answer (see RANGED MODE).
	var ranged := uses_range_intent()
	if spit != null:
		_refresh_service_state()
	var live := ranged and ai_context.is_service_live()
	if live:
		_observe_target()
	_tick_spit(delta, to_player)
	_step_origin = global_position
	_step_request = 0.0
	# A LIVE warning step still reports "no request" to the fallback (as
	# before); a frozen / closed step reports nothing at all.
	_step_live = live
	if spit_state == SPIT_WARNING:
		# The warning holds the body still (knockback is still added by enemy.gd).
		return Vector3.ZERO
	if not ranged:
		# LEGACY CHASE (no spit module or never-bound service): unchanged.
		return super(delta, to_player)
	if not live:
		# BOUND but CLOSED / FROZEN: no voluntary AI action and no AI clock
		# (intent, fallback, facing). Physical impulses are added by enemy.gd.
		return Vector3.ZERO
	return _range_velocity(delta, to_player)


func uses_range_intent() -> bool:
	# RANGED MODE (see the header): a spit module and a bound service (bound
	# stays true when that service is later closed or freed).
	return spit != null and _hostile_bound


func _observe_target() -> void:
	# Writes the REAL current target facts into the context (values only).
	var id := 0
	var where := Vector3.INF
	if player != null and is_instance_valid(player):
		id = player.get_instance_id()
		where = player.global_position
	if ai_context.observe_target(id, global_position, where):
		# A new target (or a teleported one): decide the band afresh.
		range_intent.reset()


func _range_pressure() -> int:
	# One pressure value per step from context facts (see DISTANCE HOLDING).
	# Only reached on LIVE steps (a frozen or closed service makes no
	# decision at all, see RANGED MODE); the guard keeps the model safe if a
	# future caller forgets that.
	if not ai_context.is_service_live():
		return RangeIntent.PRESSURE_NONE
	if ai_context.is_line_blocked():
		return RangeIntent.PRESSURE_CHASE
	if not ai_context.on_screen:
		return RangeIntent.PRESSURE_CLOSE_IN
	return RangeIntent.PRESSURE_NONE


func _range_velocity(delta: float, to_player: Vector3) -> Vector3:
	# The voluntary velocity of a ranged step (never faster than the chase).
	var distance := ai_context.target_distance if ai_context.has_target else NAN
	var intent := range_intent.update(distance, _range_pressure(), delta)
	if range_intent.changed:
		intent_changes += 1
		notify_locomotion_intent_changed()
	_face_target(delta)
	var desired := Vector3.ZERO
	if intent == RangeIntent.APPROACH:
		desired = super._behavior_velocity(delta, to_player)
	elif intent == RangeIntent.RETREAT:
		desired = ai_context.away_direction() * pursuit_speed()
	_step_request = Vector2(desired.x, desired.z).length() * delta
	return desired


func _face_target(delta: float) -> void:
	# Outside a warning the belly (mesh -Z) turns towards the REAL player;
	# during a warning the aim fixed at its start stays authoritative.
	# (visual_root IS the capsule mesh for the built-in body, or the custom
	# visual of the appearance.)
	var body: Node3D = visual_root if visual_root != null else mesh
	if body == null:
		return
	var toward := ai_context.toward_direction()
	if toward == Vector3.ZERO:
		return
	var goal := atan2(-toward.x, -toward.z)
	body.rotation.y = lerp_angle(body.rotation.y, goal, clampf(FACE_TURN_RATE * delta, 0.0, 1.0))


func _terrain_steering_kind() -> int:
	# A telegraph is no locomotion (enemy.gd TERRAIN STEERING).
	if spit_state == SPIT_WARNING:
		return TerrainSteering.KIND_NONE
	# A RETREAT is steered along its OWN direction (KIND_AUTHORED: the goal is
	# the behaviour's velocity), never turned back towards the player.
	if uses_range_intent() and range_intent.intent == RangeIntent.RETREAT:
		return TerrainSteering.KIND_AUTHORED
	return super()


func _terrain_observes_near_player(kind: int) -> bool:
	# enemy.gd TERRAIN STEERING hook: a RETREAT steers towards its OWN goal
	# (away from the player), so a wall it presses into is locomotion, not
	# combat, even inside the near-player zone. Only this one exclusion is
	# relaxed: to_player stays the REAL offset (contact, infection, crowd and
	# despawn rules unchanged), pressing the player is still never a detour
	# (TerrainSteering.stall_normal), and the shared algorithm, budget and
	# bounds are unchanged. Every other step keeps the default (false).
	return kind == TerrainSteering.KIND_AUTHORED and uses_range_intent() \
		and range_intent.intent == RangeIntent.RETREAT


# ------------------------------------------------------------ poison spit --

func spit_live() -> bool:
	return spit != null and hostile != null and is_instance_valid(hostile) and bool(hostile.call(&"is_live"))


func _refresh_service_state() -> void:
	# The context's service fact from the REAL service (see RANGED MODE).
	if not _hostile_bound:
		ai_context.set_service(EnemyAIContext.SERVICE_NONE)
	elif hostile == null or not is_instance_valid(hostile) or bool(hostile.get(&"closed")):
		ai_context.set_service(EnemyAIContext.SERVICE_CLOSED)
	elif bool(hostile.call(&"is_live")):
		ai_context.set_service(EnemyAIContext.SERVICE_LIVE)
	else:
		ai_context.set_service(EnemyAIContext.SERVICE_FROZEN)


func spit_progress() -> float:
	if spit == null:
		return 0.0
	return spit_phase.windup_progress()


func _tick_spit(delta: float, to_player: Vector3) -> void:
	# Reads the service state written by _behavior_velocity THIS step.
	if spit == null or is_dead:
		return
	if not ai_context.is_service_live():
		# Frozen outside PLAYING (no time passes, no catch-up); a closed (or
		# freed) service ends a running warning without a shot.
		if spit_state == SPIT_WARNING and ai_context.service_state == EnemyAIContext.SERVICE_CLOSED:
			_end_spit(false)
		return
	# ONE advance of every active clock of this step. `due` is the one-time
	# fire event (AttackPhase claims it; it is never reported twice).
	ai_context.advance_active(delta, _spit_on_screen())
	var due := spit_phase.advance(delta)
	if spit_phase.is_winding_up():
		if not _show_spit_warning(spit_progress()):
			# Ended synchronously inside a warning-art callback (already
			# finished: no shot), or the art could not be shown: an unseen
			# telegraph never fires either (_end_spit is idempotent).
			_end_spit(false)
			return
		if due:
			_fire_spit()
		return
	if _spit_gates_open(to_player):
		_try_begin_spit(to_player)


func _spit_gates_open(to_player: Vector3) -> bool:
	# The cheap gates (no query): see POISON SPIT, READY.
	if not spit_phase.can_start() or not is_visible_in_tree():
		return false
	if spit_age < float(spit.get(&"min_age_seconds")) or spit_visible_time < float(spit.get(&"min_visible_seconds")):
		return false
	if player == null or not is_instance_valid(player):
		return false
	if absf(player.global_position.y - global_position.y) > float(spit.get(&"max_vertical_gap")):
		return false
	var flat := Vector2(to_player.x, to_player.z).length()
	return flat >= float(spit.get(&"min_range")) and flat <= float(spit.get(&"max_range"))


func _try_begin_spit(to_player: Vector3) -> void:
	var lift := Vector3.UP * float(spit.get(&"shot_height"))
	_sync_spit_phase()
	if not _world_line_clear(global_position + lift, player.global_position + lift):
		spit_los_blocked += 1
		# The ONE line check of this attempt also feeds the movement intent.
		ai_context.note_line(false)
		spit_phase.refuse()
		return
	ai_context.note_line(true)
	if not bool(hostile.call(&"try_begin_warning", self)):
		spit_refusals += 1
		spit_phase.refuse()
		return
	if not spit_phase.try_start():
		# Unreachable after the gates; never keep a slot without a warning.
		hostile.call(&"end_warning", self)
		return
	spit_warnings += 1
	spit_target = player.global_position
	spit_direction = Vector3(to_player.x, 0.0, to_player.z).normalized()
	# The belly (pushed to -Z in mesh space) faces the FIXED aim.
	var body: Node3D = visual_root if visual_root != null else mesh
	if body != null:
		body.rotation.y = atan2(-spit_direction.x, -spit_direction.z)
	_play_spit_sound(StringName(spit.get(&"warning_sound")))
	if not _show_spit_warning(0.0):
		# A synchronous cancel / close / death inside the art's callbacks
		# already ended it (idempotent no-op then); otherwise an art that could
		# not be shown ends the warning without a shot.
		_end_spit(false)
	if not is_dead:
		refresh_base_emission()


func _aim_now() -> Vector3:
	# The flat direction from the body's CURRENT position to the fixed target
	# (the warning direction when the target is right below the body).
	if not spit_target.is_finite():
		return spit_direction
	var flat := Vector3(spit_target.x - global_position.x, 0.0, spit_target.z - global_position.z)
	return flat.normalized() if flat.length_squared() > 0.0001 else spit_direction


func _fire_spit() -> void:
	# The FIRE event (AttackPhase.advance claimed it for this windup). The
	# windup is FINISHED (cooldown started) before the service is called, so
	# any reentrant end path during launch (a pool close / travel cancel ->
	# cancel_spit_warning, a death) sees no windup: it cannot count a second
	# cancel, start a second cooldown or reach this launch again.
	if not spit_phase.is_winding_up():
		return
	var target := spit_target
	var body_radius := get_body_radius()
	var aim := _aim_now()
	var body_point := global_position + Vector3.UP * float(spit.get(&"shot_height"))
	var spawn_point := body_point + aim * (body_radius + float(spit.get(&"radius")) + 0.05)
	var finished := spit_phase.finish()
	var fired := target.is_finite() and hostile != null and is_instance_valid(hostile) \
		and bool(hostile.call(&"launch", self, body_point, spawn_point, target, spit))
	if fired:
		spit_shots += 1
		if _heavy_motion != null and not is_dead:
			_heavy_motion.begin_spit(aim)
		_play_spit_sound(StringName(spit.get(&"fire_sound")))
	elif finished:
		spit_cancels += 1
	_release_spit_warning()


func _end_spit(fired: bool) -> void:
	# Finished or cancelled: ONE cooldown (AttackPhase.finish is idempotent,
	# so a second end path in the same step changes nothing), the slot
	# released, visuals hidden.
	if spit_phase.finish() and not fired:
		spit_cancels += 1
	_release_spit_warning()


func _release_spit_warning() -> void:
	# The slot / visual side of every end path. Idempotent: the service's
	# end_warning returns false for a holder it no longer knows.
	spit_target = Vector3.INF
	if hostile != null and is_instance_valid(hostile):
		hostile.call(&"end_warning", self)
	_hide_spit_warning()
	if not is_dead:
		refresh_base_emission()


func cancel_spit_warning() -> void:
	# HostileProjectiles travel / close: a running warning ends NOW (no shot,
	# charge / marker / hint hidden, cooldown started). Idempotent.
	if spit_state == SPIT_WARNING:
		_end_spit(false)
	else:
		_hide_spit_warning()


func _world_line_clear(from: Vector3, to: Vector3) -> bool:
	if not is_inside_tree():
		return false
	if _spit_ray == null:
		_spit_ray = PhysicsRayQueryParameters3D.new()
		_spit_ray.collide_with_areas = false
		_spit_ray.collide_with_bodies = true
		_spit_ray.collision_mask = BODY.WORLD
		_spit_ray.hit_from_inside = true
	_spit_ray.from = from
	_spit_ray.to = to
	return get_world_3d().direct_space_state.intersect_ray(_spit_ray).is_empty()


func _spit_on_screen() -> bool:
	# The body's centre projects inside the viewport, screen_margin pixels
	# from the edge, and in front of the camera (as specialists do).
	if screen_check_override >= 0:
		return screen_check_override == 1
	if not is_inside_tree():
		return false
	var camera := get_viewport().get_camera_3d()
	if camera == null or not camera.is_inside_tree():
		return false
	var point := global_position + Vector3.UP * 0.9
	if camera.is_position_behind(point):
		return false
	var rect := get_viewport().get_visible_rect().grow(-float(spit.get(&"screen_margin")))
	return rect.has_point(camera.unproject_position(point))


func _play_spit_sound(id: StringName) -> void:
	if id == &"":
		return
	spit_sound_requests += 1
	GameAudio.play_sfx(id)


func _spit_warning_active() -> bool:
	# The ONE revalidation after every callback boundary of the warning art
	# (add_child -> child_entered_tree, visible -> visibility_changed). Any
	# synchronous end path (cancel_spit_warning from travel / close, a death,
	# _exit_tree) finishes or aborts the windup, so a cancelled warning is
	# never shown again by the update that was running.
	return spit != null and not is_dead and spit_phase.is_winding_up()


func _spit_art_ready() -> bool:
	return is_instance_valid(spit_charge) and is_instance_valid(spit_hint) and is_instance_valid(spit_marker)


func _attach_spit_art() -> void:
	# Lazily builds the three warning sprites ONCE per body (later warnings
	# reuse them). All three are created HIDDEN and assigned to their fields
	# BEFORE the first add_child, so a callback fired while they are attached
	# (child_entered_tree) never sees a partly built set: _hide_spit_warning
	# finds all three, and a reentrant _show_spit_warning returns early
	# (_spit_art_attaching) instead of building a second set.
	# A part freed by someone else leaves the set incomplete: rebuild it whole.
	for leftover in [spit_charge, spit_hint, spit_marker]:
		if is_instance_valid(leftover):
			(leftover as Node).queue_free()
	var charge := SpitArt.billboard(&"charge")
	charge.name = "SpitCharge"
	var hint := SpitArt.flat(&"hint")
	hint.name = "SpitHint"
	var marker := SpitArt.flat(&"target")
	marker.name = "SpitMarker"
	for sprite: Sprite3D in [charge, hint, marker]:
		sprite.top_level = true
		sprite.visible = false
	spit_charge = charge
	spit_hint = hint
	spit_marker = marker
	_spit_art_attaching = true
	add_child(charge)
	add_child(hint)
	add_child(marker)
	_spit_art_attaching = false


func _reveal_spit_part(sprite: Sprite3D) -> bool:
	# Shows one warning part, then revalidates: a visibility_changed callback
	# may have ended the warning synchronously. In that case EVERY part is
	# hidden again (none may survive half shown) and the caller stops.
	sprite.visible = true
	if _spit_warning_active() and is_instance_valid(sprite):
		return true
	_hide_spit_warning()
	return false


func _show_spit_warning(progress: float) -> bool:
	# Places and shows the warning art for THIS windup step. Returns false when
	# the warning is no longer active (it ended synchronously inside a callback
	# of this call or before it); then every part is hidden and nothing fires.
	if _spit_art_attaching:
		# Reentered from an attach callback: the outer call places and shows
		# the art after its own revalidation. Not a failure while still active.
		return _spit_warning_active()
	if not _spit_warning_active():
		return false
	if not _spit_art_ready():
		_attach_spit_art()
		if not _spit_art_ready() or not _spit_warning_active():
			_hide_spit_warning()
			return false
	var radius := get_body_radius()
	var lift := float(spit.get(&"shot_height")) if spit != null else 0.9
	var swell := 0.45 + 0.75 * progress
	var aim := _aim_now()
	if _heavy_motion != null:
		_heavy_motion.place_charge(spit_charge, aim, swell)
	else:
		spit_charge.global_position = global_position + Vector3.UP * lift + aim * (radius * 0.95)
	spit_charge.scale = Vector3.ONE * swell
	spit_charge.modulate = Color(1.0, 1.0, 1.0, 0.65 + 0.35 * progress)
	# The hint runs from the body towards the fixed target (at most up to it).
	var yaw := atan2(aim.z, aim.x)
	var reach := HINT_LENGTH
	var has_target := spit_target.is_finite()
	if has_target:
		var gap := Vector2(spit_target.x - global_position.x, spit_target.z - global_position.z).length() - radius
		reach = clampf(gap - MARKER_SIZE * 0.5, 0.4, HINT_LENGTH)
	var start := global_position + aim * (radius + reach * 0.5)
	spit_hint.global_transform = Transform3D(SpitArt.flat_basis(yaw), Vector3(start.x, global_position.y + HINT_LIFT, start.z))
	spit_hint.scale = Vector3(reach / (32.0 * SpitArt.PIXEL), 1.0, 1.0)
	spit_hint.modulate = Color(1.0, 1.0, 1.0, 0.45 + 0.55 * progress)
	# The landing marker lies on the FIXED ground point (never follows).
	if has_target:
		var pulse := 1.0 + 0.08 * sin(progress * TAU * 2.0)
		spit_marker.global_transform = Transform3D(SpitArt.flat_basis(0.0),
			Vector3(spit_target.x, spit_target.y + HINT_LIFT + 0.01, spit_target.z))
		spit_marker.scale = Vector3.ONE * (MARKER_SIZE / (16.0 * SpitArt.PIXEL)) * pulse
		spit_marker.modulate = Color(1.0, 1.0, 1.0, 0.6 + 0.4 * progress)
	# Shown LAST, one part at a time, each followed by a revalidation (see
	# _reveal_spit_part): a synchronous cancel inside a callback hides all
	# three. The marker needs a target (a fixture-primed windup has none).
	if not _reveal_spit_part(spit_charge) or not _reveal_spit_part(spit_hint):
		return false
	return _reveal_spit_part(spit_marker) if has_target else true


func _hide_spit_warning() -> void:
	# Every end path. Tolerates a missing or externally freed part.
	if is_instance_valid(spit_charge):
		spit_charge.visible = false
	if is_instance_valid(spit_hint):
		spit_hint.visible = false
	if is_instance_valid(spit_marker):
		spit_marker.visible = false


func is_spit_warning_visible() -> bool:
	# Legacy helper: true only when ALL THREE parts are shown. Tests of a
	# cancellation must also check each part on its own (a partly shown
	# warning is still a visible warning); see spit_warning_parts_visible().
	return _spit_art_ready() and spit_charge.visible and spit_hint.visible and spit_marker.visible


func spit_warning_parts_visible() -> Array[bool]:
	# Diagnostics: [charge, hint, marker] visibility, each on its own (false
	# for a part that does not exist yet). A new array per call; tests only.
	return [is_instance_valid(spit_charge) and spit_charge.visible, is_instance_valid(spit_hint) and spit_hint.visible,
		is_instance_valid(spit_marker) and spit_marker.visible]


func spit_marker_position() -> Vector3:
	# Diagnostics: where the landing marker lies (INF while hidden).
	return spit_marker.global_position if is_instance_valid(spit_marker) and spit_marker.visible else Vector3.INF


func _base_glow() -> Dictionary:
	# A sickly glow while charging (enemy.gd EMISSION LAYERS: telegraph first).
	if spit_state == SPIT_WARNING and not is_dead:
		return {"color": SpitArt.LIME, "energy": 0.8}
	return super()


func _on_death() -> void:
	# A real death never fires afterwards; the slot is released at once.
	if spit_state == SPIT_WARNING:
		_end_spit(false)
	else:
		_hide_spit_warning()
	super()


func _exit_tree() -> void:
	# Despawn, cap replacement, travel clean-up and teardown never keep a slot.
	# A running windup is dropped without a cooldown (the body is leaving).
	if spit_phase.abort():
		spit_cancels += 1
	if hostile != null and is_instance_valid(hostile):
		hostile.call(&"end_warning", self)
	super()


func spit_snapshot() -> Dictionary:
	return {"enabled": spit != null, "bound": _hostile_bound, "state": spit_state, "age": spit_age,
		"visible_time": spit_visible_time, "cooldown": spit_cooldown, "retry": spit_retry,
		"warning_left": spit_warning_left, "direction": spit_direction, "target": spit_target, "warnings": spit_warnings,
		"shots": spit_shots, "cancels": spit_cancels, "refusals": spit_refusals, "los_blocked": spit_los_blocked,
		"sounds": spit_sound_requests}


func ai_snapshot() -> Dictionary:
	# Diagnostics of the enemy AI core models (tests, inspector; a new dictionary
	# per call, never built in the physics step).
	return {"ranged": uses_range_intent(), "intent": range_intent.intent,
		"intent_name": RangeIntent.intent_name(range_intent.intent), "intent_changes": intent_changes,
		"context": ai_context.snapshot(), "range": range_intent.snapshot(), "phase": spit_phase.snapshot()}
