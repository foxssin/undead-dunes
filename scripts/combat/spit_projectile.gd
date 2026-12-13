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
# No homing: nothing here ever reads the player. current_player_attack()
# (Step 7; can_infect() before) answers the player judge
# (CombatController._try_contact_hit) ONLY while the pool is judging this
# spit's physical player contact, and only ONCE per flight (see ONE-SHOT JUDGE
# OFFER); a released / idle slot is never a source. No reference to the Bloated that fired it:
# the frozen AttackContext keeps only its instance id (source_id).
# ART PROFILE (package 4d): the owning pool sets art_profile BEFORE the slot
# enters the tree. &"poison" (the default, the Bloated pool) draws exactly the
# historical BloatedSpitArt glob; &"flesh" (the Walker flesh pool) draws the
# WalkerFleshArt meat chunk with the same ids, the same physical-size contract
# (_fit_to_radius) and the same trail / shadow layout. The profile is
# presentation only: motion, contacts and the judge never read it.
# ONE-SHOT JUDGE OFFER (package 4d fix for configured pools; Fix10 extends
# it to EVERY slot, the default poison slots included): the pool opens AT
# MOST ONE offer per flight (open_judge_offer, bound to this flight's
# generation) before it hands the contact to the judge, and
# current_player_attack() CLAIMS that offer atomically on its first question
# inside CombatController._try_contact_hit, i.e. before
# RunState.apply_player_hit, cures, feedback and hit_accepted. Any later
# question about the same flight (a hit_accepted listener that clears the
# global immunity and judges this ball again, a reentrant advance / resolve,
# a stale callback after the slot was cleared or reused by a newer flight)
# answers null. A no-op profile, a protected or an immune contact consume
# the offer just the same: one flight, one judgement. The rule never relies
# on the global immunity, and a NEW flight (a new generation) gets its own
# offer: a pooled slot is never disabled for good.
# judge_once (set by a CONFIGURED pool before the slot enters the tree) now
# only selects two configured-pool details: the legacy can_infect() also
# claims the offer there, and deactivate() hides generation-bound. On the
# default slots can_infect() is a read-only view that never claims.
# Before Fix10 the default slots answered current_player_attack() whenever
# `judging` was true, so a hit_accepted listener could take a second hit
# (and a second infection penalty) from the same physical flight.
# REVEAL REVALIDATION (launch): showing the node and each of its parts emits
# visibility_changed synchronously; a listener may clear / close the pool or
# even reuse this slot. After EVERY reveal the flight must still be this
# launch's (active, same generation); otherwise the launch stops, and a slot
# that is still this generation's is hidden whole (never half shown).
# ---------------------------------------------------------------------------

const SpitArt := preload("res://scripts/presentation/bloated_spit_art.gd")
const FleshArt := preload("res://scripts/presentation/walker_flesh_art.gd")
const ART_POISON := &"poison"
const ART_FLESH := &"flesh"
const TRAIL_GAP := 0.22
const MOTION_PIECES := 4
# The lifetime guard on top of lob_time (one MAX_STEP of the pool).
const LANDING_GUARD := 0.05
const SHADOW_LIFT := 0.03
const LAND_EPSILON := 0.000001

var slot: int = -1
# See ART PROFILE (set by the pool before _ready; never changed afterwards).
var art_profile: StringName = ART_POISON
var active := false
var generation: int = 0
# The physical contact radius of this shot (SpitAttack.radius).
var radius: float = 0.22
var pool: Node = null
# true only while the pool hands this spit's player contact to the judge
# (set by open_judge_offer, cleared by launch / deactivate). On its own it
# grants nothing: the judge also needs the still-unclaimed offer below.
var judging := false
# See ONE-SHOT JUDGE OFFER (configured pools; false = a default poison slot).
var judge_once := false
# The generation that already received its one offer (0 = none yet) and
# whether that offer is still unclaimed. Every slot uses both (Fix10).
var _offered_generation: int = 0
var _offer_open := false
# Diagnostics (tests): offers opened / claimed and questions refused.
var offers_opened: int = 0
var offers_claimed: int = 0
var offers_refused: int = 0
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
	var flesh := art_profile == ART_FLESH
	glob = FleshArt.billboard(&"glob") if flesh else SpitArt.billboard(&"glob")
	glob.name = "Glob"
	add_child(glob)
	trail = FleshArt.billboard(&"glob") if flesh else SpitArt.billboard(&"glob")
	trail.name = "Trail"
	trail.scale = Vector3.ONE * 0.55
	trail.modulate = Color(1, 1, 1, 0.55)
	add_child(trail)
	shadow = FleshArt.flat(&"shadow") if flesh else SpitArt.flat(&"shadow")
	shadow.name = "Shadow"
	shadow.top_level = true
	shadow.modulate = Color(1, 1, 1, 0.45)
	add_child(shadow)
	visible = false


func launch(owner_pool: Node, lob: Dictionary, ball_radius: float, attack: AttackContext) -> bool:
	# Called by the pool for a FREE slot with a solved, valid lob. Returns
	# false when a callback of a reveal ended (or replaced) this flight before
	# the launch completed (see REVEAL REVALIDATION); the default pool ignores
	# the answer (without listeners it is always true).
	pool = owner_pool
	generation += 1
	var mine := generation
	active = true
	judging = false
	_offer_open = false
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
	if not _still_mine(mine):
		return false
	if glob != null:
		_fit_to_radius()
		glob.visible = true
		if not _still_mine(mine):
			return false
		trail.visible = true
		if not _still_mine(mine):
			return false
		shadow.visible = true
		if not _still_mine(mine):
			return false
	refresh_presentation()
	return true


func _still_mine(mine: int) -> bool:
	# REVEAL REVALIDATION: true while the launch `mine` still owns this slot.
	# A cleared flight of the same generation is hidden whole; a NEWER flight
	# (a callback relaunched the slot) is never touched.
	if active and generation == mine:
		return true
	if generation == mine:
		_hide_parts(mine)
	return false


func _hide_parts(mine: int) -> void:
	# Hides the node and each part that is still visible (no redundant change,
	# so no redundant callback), stopping as soon as a hide callback handed the
	# slot to a NEWER flight. Bounded: the node and three parts.
	if visible:
		visible = false
	if generation == mine and glob != null and is_instance_valid(glob) and glob.visible:
		glob.visible = false
	if generation == mine and trail != null and is_instance_valid(trail) and trail.visible:
		trail.visible = false
	if generation == mine and shadow != null and is_instance_valid(shadow) and shadow.visible:
		shadow.visible = false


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
	_offer_open = false
	if judge_once:
		# CONFIGURED SLOTS (package 4d fix02, release-hide reuse): hiding the
		# node or any part emits visibility_changed synchronously, and a hide
		# listener may legally reserve + launch a NEWER flight into this very
		# slot (it is free the moment `active` is false). The rest of this
		# release must then never touch the newer flight's parts, so the hide
		# is bound to the generation being released and re-checked at every
		# part boundary (_hide_parts). Bounded: the node and three parts.
		_hide_parts(generation)
		return
	# The default (poison) slots keep their historical unconditional hide.
	visible = false
	if glob != null:
		glob.visible = false
		trail.visible = false
		shadow.visible = false


func open_judge_offer() -> bool:
	# See ONE-SHOT JUDGE OFFER. The pool calls this right before it hands this
	# flight's player contact to the judge. false = this flight already had
	# its one offer (or is no live flight): the pool must not judge it again.
	# GENERATION GATE (every slot since Fix10; before, configured only): the
	# offer is bound to the flight, not to the slot. A second contact of the
	# SAME generation (e.g. a judge callback that steps the default pool again
	# while this ball is still active) is refused here, while the next launch
	# (generation + 1) opens a fresh offer.
	if not active or _offered_generation == generation:
		offers_refused += 1
		return false
	_offered_generation = generation
	_offer_open = true
	judging = true
	offers_opened += 1
	return true


func can_infect() -> bool:
	if not judge_once:
		# DEFAULT (poison) slots: the legacy infection-only query is READ-ONLY
		# (Fix10). It answers true only while this generation's offer is still
		# open and unclaimed, and it never claims it. So a caller that asks this
		# legacy question first can never use up the offer that the real judge
		# (current_player_attack) needs, and a flight whose offer was already
		# claimed never reports itself as an infection source again.
		return judging and _offer_open and active and _offered_generation == generation \
			and context != null and context.infects
	# ONE-SHOT JUDGE OFFER: the first question claims (closes) the offer
	# BEFORE anything else is decided, so no nested or stale question can see
	# it open again; only a live flight of the offered generation with an
	# explicit infects flag answers true.
	if not _offer_open:
		if judging:
			offers_refused += 1
		return false
	_offer_open = false
	if not judging or not active or _offered_generation != generation or context == null or not context.infects:
		return false
	offers_claimed += 1
	return true


func current_player_attack() -> AttackContext:
	# PLAYER HIT JUDGE question (Step 7, CombatController._source_attack): the
	# ball's frozen profile while the pool hands its contact to the judge, else
	# null. The ONE-SHOT JUDGE OFFER rule for EVERY slot (Fix10: the default
	# poison slots included; they used to answer whenever `judging` was true),
	# with the profile (affects_player: HP damage and / or infection) as the
	# answer: a damaging non-infecting ball is a real hit.
	# ONCE-PER-ATTACK GATE: an offer that is already claimed (or was never
	# opened) answers null. This is what refuses a hit_accepted listener that
	# clears the global immunity and judges the SAME ball again, whatever the
	# immunity says.
	if not _offer_open:
		if judging:
			offers_refused += 1
		return null
	# ATOMIC CLAIM: the offer closes BEFORE anything is decided, i.e. before
	# RunState.apply_player_hit, cures, feedback and hit_accepted can run any
	# callback. A no-op profile, a protected or an immune contact therefore
	# consume this flight's judgement too (the contact already consumed the
	# ball physically).
	_offer_open = false
	# FLIGHT GATE: only the live flight that received this offer (same
	# generation) answers; a stale question after the slot was cleared or
	# relaunched by a newer flight gets nothing.
	if not judging or not active or _offered_generation != generation or context == null \
			or not context.affects_player():
		return null
	offers_claimed += 1
	return context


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
