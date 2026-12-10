extends "res://scripts/enemies/enemy.gd"

# ---------------------------------------------------------------------------
# Bloated Zombie: a slow, tough, visibly swollen chaser whose
# REAL death leaves one temporary infectious puddle.
#
# WHAT THIS SCRIPT DOES (and what it deliberately does not)
# Movement is the shared straight-line chase from enemy.gd (slow: see
# data/enemies/bloated.tres). The puddle is pure DATA: bloated.tres sets
# EnemyDefinition.death_hazard, and enemy.gd emits hazard_requested ONCE in
# its death path, which the Arena forwards to HazardField. Distance cleanup,
# cap replacement and scene changes never emit it, so they leave no puddle.
# This script builds the swollen body and its breathing animation and, since
# package 3c, runs the telegraphed POISON SPIT module (below).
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
# POISON SPIT (package 3c; data: EnemyDefinition.spit_attack = SpitAttack,
# scripts/definitions/spit_attack.gd; pool and budgets: the run's
# HostileProjectiles, bound by CombatController.track_enemy before the body
# enters the tree)
#   READY    the ordinary chase. Each step (ACTIVE play only: the module
#            ticks only while the bound pool is live, i.e. PLAYING) the spawn
#            age, the CONTINUOUS on-screen time, the cooldown and the retry
#            wait advance. A start needs: alive and visible, >= 2 s since
#            spawn, >= 0.75 s continuously on screen, the player on the same
#            level 3..7 m away (flat), cooldown and retry over, ONE clear
#            WORLD ray to the player, then a run-wide warning slot (max 2,
#            which also reserves the shot's pool slot; max 12 live spits).
#            A refused start (line, budget) waits retry_seconds: never a new
#            warning every frame, and the chase simply continues.
#   WARNING  0.9 s: the body stops (zero pursuit velocity, no terrain
#            steering). At the START the player's GROUND point (feet) is
#            captured as spit_target and never updated (no tracking): a
#            flat pixel LANDING MARKER lies on it, a chevron hint points from
#            the body to it, the belly turns towards it and a pixel charge
#            swells at the belly. A knockback during the warning moves the
#            body, never the target. ONE warning cue at the start.
#   FIRE     the warning ends: ONE ballistic lob leaves the belly front at
#            shot_height towards the fixed target from the body's REAL
#            current position (HostileProjectiles.launch solves the arc from
#            that real spawn point; ProjectileKernel.solve_lob); ONE fire cue.
#            An impossible lob (the target now beyond 9 m / 1.5 s, too
#            close, bad data) or a blocked body -> spawn line is refused. The
#            attack ends in every case (fired or refused) and the 7 s
#            cooldown starts.
#   A real death, despawn / cap replacement / travel clean-up (_exit_tree),
#   a closed pool (SECURED / RESULT) or a refused launch never fires later;
#   every path releases the warning slot (the pool prunes dead holders too).
#   Travel and close cancel a running warning AT ONCE through the pool
#   (cancel_spit_warning): state, charge, marker and hint go immediately.
#   A spit already flying keeps flying until it hits or expires; it holds no
#   reference to this body (its AttackContext keeps only the instance id).
# Body contact, health, XP, drops, death and the ONE death puddle are
# unchanged; nothing here touches the director, spawns or boss pacing.
# ---------------------------------------------------------------------------

const PUSTULE_COLOR := Color(0.62, 1.0, 0.25)
# Breaths per second and how much the belly swells (fraction of its size).
const BREATH_RATE := 0.55
const BREATH_DEPTH := 0.06
const SpitAttackScript := preload("res://scripts/definitions/spit_attack.gd")
const SpitArt := preload("res://scripts/presentation/bloated_spit_art.gd")
const SPIT_READY := 0
const SPIT_WARNING := 1
# Ground lift of the chevron hint and its length along the aim (metres).
const HINT_LIFT := 0.07
const HINT_LENGTH := 2.4
# Diameter of the flat landing marker on the fixed target (metres).
const MARKER_SIZE := 1.1

var belly: MeshInstance3D
var _breath_phase: float = 0.0
# Spit module (see POISON SPIT). spit = the sanitized SpitAttack copy (null:
# no ranged attack); hostile = the run's HostileProjectiles (null: none).
var spit: Resource = null
var hostile: Node = null
var spit_state: int = SPIT_READY
var spit_age: float = 0.0
var spit_visible_time: float = 0.0
var spit_cooldown: float = 0.0
var spit_retry: float = 0.0
var spit_warning_left: float = 0.0
var spit_direction := Vector3.ZERO
# The player's ground point captured at the warning's start (fixed).
var spit_target := Vector3.INF
# Test hook: -1 uses the real camera, 0 forces "off screen", 1 "on screen".
var screen_check_override: int = -1
var spit_charge: Sprite3D
var spit_hint: Sprite3D
var spit_marker: Sprite3D
var _spit_ray: PhysicsRayQueryParameters3D = null
# Diagnostics (tests, inspector; gameplay never reads them).
var spit_warnings: int = 0
var spit_shots: int = 0
var spit_cancels: int = 0
var spit_refusals: int = 0
var spit_los_blocked: int = 0
var spit_sound_requests: int = 0


func bind_hostile_projectiles(service: Node) -> void:
	# CombatController.track_enemy, BEFORE the body enters the tree.
	hostile = service


func _ready() -> void:
	super()
	var source: Resource = definition.spit_attack if definition != null else null
	if source != null and source.get_script() == SpitAttackScript:
		spit = source.call(&"sanitized")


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
	# Slow breathing swell (belly only; see BODY). Active time only.
	if belly == null:
		return
	_breath_phase = fmod(_breath_phase + delta * BREATH_RATE, 1.0)
	var swell := 1.0 + BREATH_DEPTH * sin(_breath_phase * TAU)
	if spit_state == SPIT_WARNING and spit != null:
		# The charging gut swells visibly harder during the warning.
		swell += 0.12 * spit_progress()
	belly.scale = Vector3(swell, 1.0 + (swell - 1.0) * 0.5, swell)


# ------------------------------------------------------------ poison spit --

func _behavior_velocity(delta: float, to_player: Vector3) -> Vector3:
	_tick_spit(delta, to_player)
	if spit_state == SPIT_WARNING:
		# The warning holds the body still (knockback is still added by enemy.gd).
		return Vector3.ZERO
	return super(delta, to_player)


func _terrain_steering_kind() -> int:
	# A telegraph is no locomotion (enemy.gd TERRAIN STEERING).
	if spit_state == SPIT_WARNING:
		return TerrainSteering.KIND_NONE
	return super()


func spit_live() -> bool:
	return spit != null and hostile != null and is_instance_valid(hostile) and bool(hostile.call(&"is_live"))


func spit_progress() -> float:
	if spit == null or spit_state != SPIT_WARNING:
		return 0.0
	var total := float(spit.get(&"warning_seconds"))
	return clampf(1.0 - spit_warning_left / maxf(total, 0.0001), 0.0, 1.0)


func _tick_spit(delta: float, to_player: Vector3) -> void:
	if spit == null or is_dead:
		return
	if not spit_live():
		# Frozen outside PLAYING (no time passes, no catch-up); a closed pool
		# ends a running warning without a shot.
		if spit_state == SPIT_WARNING and hostile != null and is_instance_valid(hostile) and bool(hostile.get(&"closed")):
			_end_spit(false)
		return
	spit_age += delta
	if _spit_on_screen():
		spit_visible_time += delta
	else:
		spit_visible_time = 0.0
	spit_cooldown = maxf(0.0, spit_cooldown - delta)
	spit_retry = maxf(0.0, spit_retry - delta)
	if spit_state == SPIT_WARNING:
		spit_warning_left -= delta
		_show_spit_warning(spit_progress())
		if spit_warning_left <= 0.0:
			_fire_spit()
		return
	if _spit_gates_open(to_player):
		_try_begin_spit(to_player)


func _spit_gates_open(to_player: Vector3) -> bool:
	# The cheap gates (no query): see POISON SPIT, READY.
	if spit_cooldown > 0.0 or spit_retry > 0.0 or not is_visible_in_tree():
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
	if not _world_line_clear(global_position + lift, player.global_position + lift):
		spit_los_blocked += 1
		spit_retry = float(spit.get(&"retry_seconds"))
		return
	if not bool(hostile.call(&"try_begin_warning", self)):
		spit_refusals += 1
		spit_retry = float(spit.get(&"retry_seconds"))
		return
	spit_state = SPIT_WARNING
	spit_warnings += 1
	spit_warning_left = float(spit.get(&"warning_seconds"))
	spit_target = player.global_position
	spit_direction = Vector3(to_player.x, 0.0, to_player.z).normalized()
	# The belly (pushed to -Z in mesh space) faces the FIXED aim.
	if mesh != null:
		mesh.rotation.y = atan2(-spit_direction.x, -spit_direction.z)
	_play_spit_sound(StringName(spit.get(&"warning_sound")))
	_show_spit_warning(0.0)
	refresh_base_emission()


func _aim_now() -> Vector3:
	# The flat direction from the body's CURRENT position to the fixed target
	# (the warning direction when the target is right below the body).
	if not spit_target.is_finite():
		return spit_direction
	var flat := Vector3(spit_target.x - global_position.x, 0.0, spit_target.z - global_position.z)
	return flat.normalized() if flat.length_squared() > 0.0001 else spit_direction


func _fire_spit() -> void:
	var body_radius := get_body_radius()
	var aim := _aim_now()
	var body_point := global_position + Vector3.UP * float(spit.get(&"shot_height"))
	var spawn_point := body_point + aim * (body_radius + float(spit.get(&"radius")) + 0.05)
	var fired := spit_target.is_finite() and bool(hostile.call(&"launch", self, body_point, spawn_point, spit_target, spit))
	if fired:
		spit_shots += 1
		_play_spit_sound(StringName(spit.get(&"fire_sound")))
	_end_spit(fired)


func _end_spit(fired: bool) -> void:
	# Finished or cancelled: one cooldown, the slot released, visuals hidden.
	if spit_state == SPIT_WARNING and not fired:
		spit_cancels += 1
	spit_state = SPIT_READY
	spit_warning_left = 0.0
	spit_target = Vector3.INF
	if spit != null:
		spit_cooldown = float(spit.get(&"cooldown_seconds"))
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


func _show_spit_warning(progress: float) -> void:
	if spit_charge == null:
		spit_charge = SpitArt.billboard(&"charge")
		spit_charge.name = "SpitCharge"
		spit_charge.top_level = true
		add_child(spit_charge)
		spit_hint = SpitArt.flat(&"hint")
		spit_hint.name = "SpitHint"
		spit_hint.top_level = true
		add_child(spit_hint)
		spit_marker = SpitArt.flat(&"target")
		spit_marker.name = "SpitMarker"
		spit_marker.top_level = true
		add_child(spit_marker)
	var radius := get_body_radius()
	var lift := float(spit.get(&"shot_height")) if spit != null else 0.9
	var swell := 0.45 + 0.75 * progress
	var aim := _aim_now()
	spit_charge.global_position = global_position + Vector3.UP * lift + aim * (radius * 0.95)
	spit_charge.scale = Vector3.ONE * swell
	spit_charge.modulate = Color(1.0, 1.0, 1.0, 0.65 + 0.35 * progress)
	spit_charge.visible = true
	# The hint runs from the body towards the fixed target (at most up to it).
	var yaw := atan2(aim.z, aim.x)
	var reach := HINT_LENGTH
	if spit_target.is_finite():
		var gap := Vector2(spit_target.x - global_position.x, spit_target.z - global_position.z).length() - radius
		reach = clampf(gap - MARKER_SIZE * 0.5, 0.4, HINT_LENGTH)
	var start := global_position + aim * (radius + reach * 0.5)
	spit_hint.global_transform = Transform3D(SpitArt.flat_basis(yaw), Vector3(start.x, global_position.y + HINT_LIFT, start.z))
	spit_hint.scale = Vector3(reach / (32.0 * SpitArt.PIXEL), 1.0, 1.0)
	spit_hint.modulate = Color(1.0, 1.0, 1.0, 0.45 + 0.55 * progress)
	spit_hint.visible = true
	# The landing marker lies on the FIXED ground point (never follows).
	if spit_target.is_finite():
		var pulse := 1.0 + 0.08 * sin(progress * TAU * 2.0)
		spit_marker.global_transform = Transform3D(SpitArt.flat_basis(0.0),
			Vector3(spit_target.x, spit_target.y + HINT_LIFT + 0.01, spit_target.z))
		spit_marker.scale = Vector3.ONE * (MARKER_SIZE / (16.0 * SpitArt.PIXEL)) * pulse
		spit_marker.modulate = Color(1.0, 1.0, 1.0, 0.6 + 0.4 * progress)
		spit_marker.visible = true


func _hide_spit_warning() -> void:
	if spit_charge != null:
		spit_charge.visible = false
	if spit_hint != null:
		spit_hint.visible = false
	if spit_marker != null:
		spit_marker.visible = false


func is_spit_warning_visible() -> bool:
	return spit_charge != null and spit_charge.visible and spit_hint != null and spit_hint.visible \
		and spit_marker != null and spit_marker.visible


func spit_marker_position() -> Vector3:
	# Diagnostics: where the landing marker lies (INF while hidden).
	return spit_marker.global_position if spit_marker != null and spit_marker.visible else Vector3.INF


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
	if spit_state == SPIT_WARNING:
		spit_state = SPIT_READY
		spit_cancels += 1
	if hostile != null and is_instance_valid(hostile):
		hostile.call(&"end_warning", self)
	super()


func spit_snapshot() -> Dictionary:
	return {"enabled": spit != null, "bound": hostile != null, "state": spit_state, "age": spit_age,
		"visible_time": spit_visible_time, "cooldown": spit_cooldown, "retry": spit_retry,
		"warning_left": spit_warning_left, "direction": spit_direction, "target": spit_target, "warnings": spit_warnings,
		"shots": spit_shots, "cancels": spit_cancels, "refusals": spit_refusals, "los_blocked": spit_los_blocked,
		"sounds": spit_sound_requests}
