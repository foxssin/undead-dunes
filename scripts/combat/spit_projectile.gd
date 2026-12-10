extends "res://scripts/combat/projectile_attack_3d.gd"

# ---------------------------------------------------------------------------
# SpitProjectile: ONE pooled Bloated poison spit (package 3c), a real
# BALLISTIC LOB (user extension: "like bombs, arriving from above at a
# slightly raised angle"). A real ProjectileAttack3D child: the parent's
# step_flight() runs lifetime, motion pieces, reaction and commit; this script
# answers the parent's MOTION and REACTION hooks and draws one pixel glob, a
# trail and a ground shadow. Owned by the run's HostileProjectiles pool
# (scripts/combat/hostile_projectiles.gd), which creates its fixed slots ONCE,
# solves the lob, launches / releases the slots and steps them from the
# Arena's PLAYING physics step (pool-driven: this node's own _physics_process
# is disabled, so there is exactly one advance path).
#
# THE LOB (frozen at launch; ProjectileKernel.solve_lob)
#   lob_origin, lob_heading, lob_speed (horizontal), lob_rise (positive start
#   vy), lob_gravity, lob_time (= flat distance / horizontal speed) and
#   lob_target (the ground point + radius). Changing the SpitAttack resource
#   afterwards changes nothing here.
#   position(t) = origin + heading speed t + UP (rise t - gravity t^2 / 2)
#   The ball, its trail and its shadow are drawn at exactly these points:
#   there is no hidden straight hit line under a drawn arc.
# HOOKS
#   _motion_pieces()           MOTION_PIECES (4) chords per step
#   _motion_end(from, d, f0, f1)
#                              the lob point at age + d x f1 (never past
#                              lob_time: the last chord ends ON the target)
#   _resolve_piece(from, to, f0, f1)
#                              the pool's EARLIEST-CONTACT judge on this chord
#                              and its time slice (world sphere, shields,
#                              the player's capsule)
#   _motion_complete()         the lob reached lob_time: it LANDED (ground)
#   _on_range_end()            landed -> released as ground (puff); the
#                              lifetime guard (lob_time + one MAX_STEP, never
#                              reached in a normal flight) -> expired
# No homing: nothing here ever reads the player. can_infect() answers the
# existing contact judge (CombatController._try_contact_hit) ONLY while the
# pool is judging this spit's physical player contact; a released / idle slot
# is never an infection source. No reference to the Bloated that fired it:
# the frozen AttackContext keeps only its instance id (source_id).
# ---------------------------------------------------------------------------

const SpitArt := preload("res://scripts/presentation/bloated_spit_art.gd")
const TRAIL_GAP := 0.22
const MOTION_PIECES := 4
# The lifetime guard on top of lob_time (one MAX_STEP of the pool).
const LANDING_GUARD := 0.05
const SHADOW_LIFT := 0.03
const LAND_EPSILON := 0.000001

var slot: int = -1
var active := false
var generation: int = 0
# The physical contact radius of this shot (SpitAttack.radius).
var radius: float = 0.22
var pool: Node = null
# true only while the pool hands this spit's player contact to the judge.
var judging := false
# The frozen lob (see THE LOB).
var lob_origin := Vector3.ZERO
var lob_heading := Vector3.FORWARD
var lob_speed: float = 0.0
var lob_rise: float = 0.0
var lob_gravity: float = 0.0
var lob_time: float = 0.0
var lob_target := Vector3.ZERO
# The ground height under the target (lob_target.y - radius).
var ground_y: float = 0.0
var landed := false
# Diagnostics (tests): the highest centre reached so far in this flight.
var peak_y: float = 0.0
var glob: Sprite3D
var trail: Sprite3D
var shadow: Sprite3D


func _ready() -> void:
	set_physics_process(false)
	top_level = true
	glob = SpitArt.billboard(&"glob")
	glob.name = "Glob"
	add_child(glob)
	trail = SpitArt.billboard(&"glob")
	trail.name = "Trail"
	trail.scale = Vector3.ONE * 0.55
	trail.modulate = Color(1, 1, 1, 0.55)
	add_child(trail)
	shadow = SpitArt.flat(&"shadow")
	shadow.name = "Shadow"
	shadow.top_level = true
	shadow.modulate = Color(1, 1, 1, 0.45)
	add_child(shadow)
	visible = false


func launch(owner_pool: Node, lob: Dictionary, ball_radius: float, attack: AttackContext) -> void:
	# Called by the pool for a FREE slot with a solved, valid lob.
	pool = owner_pool
	generation += 1
	active = true
	judging = false
	landed = false
	context = attack
	radius = ball_radius
	lob_origin = lob.get("origin", Vector3.ZERO)
	lob_heading = lob.get("heading", Vector3.FORWARD)
	lob_speed = float(lob.get("speed", 0.0))
	lob_rise = float(lob.get("rise", 0.0))
	lob_gravity = float(lob.get("gravity", 0.0))
	lob_time = float(lob.get("time", 0.0))
	lob_target = lob.get("target", lob_origin)
	ground_y = lob_target.y - radius
	# The parent's motion fields: horizontal speed / heading (diagnostics);
	# the flight ends by landing, never by a distance cap.
	speed = lob_speed
	direction = lob_heading
	max_distance = INF
	lifetime = lob_time + LANDING_GUARD
	travelled = 0.0
	age = 0.0
	peak_y = lob_origin.y
	global_position = lob_origin
	visible = true
	if glob != null:
		_fit_to_radius()
		glob.visible = true
		trail.visible = true
		shadow.visible = true
	refresh_presentation()


func _fit_to_radius() -> void:
	# SHARED GEOMETRY (ProjectileKernel.physical_pixel_size): the glob's 10 px
	# texture (incl. its dark contour, no padding beyond it) spans exactly the
	# FROZEN ball diameter 2 x radius that the sweeps use, for every radius
	# variant. Trail (scaled 0.55) and shadow are decorative and share the
	# glob's pixel size. Only node parameters change; textures stay shared.
	var size := glob.texture.get_size() if glob.texture != null else Vector2(10, 10)
	var pixel := Kernel.physical_pixel_size(size, radius)
	if pixel <= 0.0:
		pixel = SpitArt.PIXEL
	glob.pixel_size = pixel
	trail.pixel_size = pixel
	shadow.pixel_size = pixel


func glob_extent() -> float:
	# The drawn size (m) of the glob's larger dimension (tests): 2 x radius.
	if glob == null or glob.texture == null:
		return 0.0
	return Kernel.drawn_extent(glob.texture.get_size(), glob.pixel_size) * glob.scale.y


func deactivate() -> void:
	active = false
	judging = false
	visible = false
	if glob != null:
		glob.visible = false
		trail.visible = false
		shadow.visible = false


func can_infect() -> bool:
	return judging and context != null and context.infects


func point_at(t: float) -> Vector3:
	# The frozen lob at flight time t (clamped to the landing).
	return Kernel.lob_point(lob_origin, lob_heading, lob_speed, lob_rise, lob_gravity, clampf(t, 0.0, lob_time))


func velocity() -> Vector3:
	return Kernel.lob_velocity(lob_heading, lob_speed, lob_rise, lob_gravity, minf(age, lob_time))


# ---------------------------------------------------------------- hooks --

func _motion_pieces(_delta: float) -> int:
	return MOTION_PIECES


func _motion_end(_from: Vector3, delta: float, _f0: float, f1: float) -> Vector3:
	return point_at(age + delta * f1)


func _motion_complete(delta: float, f1: float) -> bool:
	peak_y = maxf(peak_y, global_position.y)
	landed = age + delta * f1 >= lob_time - LAND_EPSILON
	return landed


func _resolve_piece(from: Vector3, to: Vector3, f0: float, f1: float) -> bool:
	if not active or pool == null or not is_instance_valid(pool):
		return false
	return bool(pool.call(&"resolve_segment", self, from, to, f0, f1))


func _on_range_end() -> void:
	if not active or pool == null or not is_instance_valid(pool):
		return
	pool.call(&"release", self, &"ground" if landed else &"expired", global_position)


# --------------------------------------------------------- presentation --

func refresh_presentation() -> void:
	# The glob IS the node position (the lob point); the trail sits behind it
	# along the real velocity, the shadow on the ground straight below.
	if glob == null or not active:
		return
	var motion := velocity()
	if motion.length_squared() > LAND_EPSILON:
		trail.position = -motion.normalized() * TRAIL_GAP
	var height := maxf(global_position.y - ground_y, 0.0)
	shadow.global_position = Vector3(global_position.x, ground_y + SHADOW_LIFT, global_position.z)
	shadow.global_basis = SpitArt.flat_basis(0.0)
	shadow.scale = Vector3.ONE * clampf(1.15 - 0.18 * height, 0.6, 1.15)
