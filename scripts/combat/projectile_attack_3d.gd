extends Node3D

# ---------------------------------------------------------------------------
# ProjectileAttack3D: the THIN shared parent of every NODE projectile
# (package 3c, docs/ARCHITECTURE.md "Projectile foundation"). Preloaded by
# path (extends "res://scripts/combat/projectile_attack_3d.gd"), never a
# global class. Children: bullet.gd (player bullets / pellets, Dragon Breath
# shells, Crossfire instant pellets) and spit_projectile.gd (the Bloated
# poison spit). The pooled Sentinel shots use the same ProjectileKernel by
# composition instead (no node per shot).
#
# WHAT LIVES HERE (and nothing else)
#   speed, lifetime, direction   the flight's motion snapshot (bullet.tscn
#                                exports speed / lifetime exactly as before)
#   max_distance, travelled      an optional flight-distance cap (INF: none,
#                                the bullet's historical behaviour)
#   context                      the FROZEN AttackContext of this flight
#   age                          active flight seconds (the motion clock)
#   step_flight(delta)           THE one flight step:
#                                  1. lifetime -= delta; expired -> the
#                                     child's _on_range_end(), nothing moves
#                                  2. the step is cut into _motion_pieces()
#                                     (1 for a straight flight, at most
#                                     MAX_MOTION_PIECES) consecutive time
#                                     slices [f0, f1] of the step; for each:
#                                  3. the MOTION hook _motion_end(from, delta,
#                                     f0, f1) gives the slice's end point
#                                     (default: the straight segment, speed x
#                                     delta, capped by the distance left;
#                                     bit-exact for bullets, which use one
#                                     slice)
#                                  4. the REACTION hook _resolve_piece(from,
#                                     to, f0, f1) decides every contact on that
#                                     slice (default: _resolve_segment(from,
#                                     to)); true = commit
#                                  5. commit the slice; _motion_complete()
#                                     (default: the distance cap is reached)
#                                     ends the flight through _on_range_end
# MOTION HOOKS (small, real, one per behaviour; no switch in this parent)
#   straight    the defaults below (bullets, pellets, Dragon Breath, the
#               Crossfire instant pellets never step at all)
#   ballistic   spit_projectile.gd: a frozen ProjectileKernel lob, a few
#               pieces per step so moving shields / the player are judged on
#               each piece's own time slice
#   _physics_process(delta)      calls step_flight() for SELF-DRIVEN
#                                projectiles (bullets). A pool-driven
#                                projectile (the spit) disables its physics
#                                processing and is stepped by its owner from
#                                the run's PLAYING physics step instead: there
#                                is exactly ONE advance path per projectile.
#                                Crossfire's set_physics_process(false) keeps
#                                holding a bullet exactly as before.
#   sweep_segment(...)           ProjectileKernel.sweep with this node's
#                                reusable ray query
# WHAT DOES NOT LIVE HERE
#   damage, procs, pierce / ricochet, pixel art, impact choices, pools,
#   teams: each child keeps its own. Motion (the segment) and reaction (the
#   child's visitor / resolver) are separate extension points, so a later
#   curve, explode or bounce adds a segment or a reaction without a new
#   parent layer.
# ---------------------------------------------------------------------------

const Kernel := preload("res://scripts/combat/projectile_kernel.gd")
const AttackContext := preload("res://scripts/combat/attack_context.gd")
const DISTANCE_EPSILON := 0.0001
# Upper bound of motion pieces per step (a curve's chords; a fixed budget).
const MAX_MOTION_PIECES := 4

@export var speed: float = 32.0
@export var lifetime: float = 2.0

# Normalized flight direction, assigned before the projectile enters the tree.
var direction := Vector3.FORWARD
# Optional flight-distance cap (metres; INF = none) and the distance flown.
var max_distance: float = INF
var travelled: float = 0.0
# Active flight seconds (advanced by step_flight after every full step).
var age: float = 0.0
# The FROZEN AttackContext of this flight (null for a bare scene test).
var context: AttackContext = null
# Diagnostics (tests): flight steps taken through step_flight().
var flight_steps: int = 0

var _ray_query: PhysicsRayQueryParameters3D = null


func _physics_process(delta: float) -> void:
	step_flight(delta)


func step_flight(delta: float) -> void:
	# See the header. Children never override this; they answer the hooks.
	flight_steps += 1
	lifetime -= delta
	if lifetime <= 0.0:
		_on_range_end()
		return
	var pieces := clampi(_motion_pieces(delta), 1, MAX_MOTION_PIECES)
	for piece in range(pieces):
		var f0 := float(piece) / float(pieces)
		var f1 := float(piece + 1) / float(pieces)
		var from := global_position
		var to := _motion_end(from, delta, f0, f1)
		if not _resolve_piece(from, to, f0, f1):
			return
		travelled += from.distance_to(to)
		global_position = to
		if _motion_complete(delta, f1):
			_on_range_end()
			return
	age += delta


func _motion_pieces(_delta: float) -> int:
	# MOTION hook: slices of this step (a straight flight needs one).
	return 1


func _motion_end(from: Vector3, delta: float, f0: float, f1: float) -> Vector3:
	# MOTION hook: the end of the slice [f0, f1] of this step. Straight: the
	# speed x delta segment capped by the distance left (one slice: f1 - f0 is
	# exactly 1.0, so this is bit-exact with the historical bullet step).
	return Kernel.cap_segment(from, from + direction * speed * delta * (f1 - f0), max_distance - travelled)


func _motion_complete(_delta: float, _f1: float) -> bool:
	# MOTION hook: true when the committed slice ended the flight.
	return travelled >= max_distance - DISTANCE_EPSILON


func _resolve_piece(from: Vector3, to: Vector3, _f0: float, _f1: float) -> bool:
	# REACTION hook of one slice; a straight flight judges its segment.
	return _resolve_segment(from, to)


func _resolve_segment(_from: Vector3, _to: Vector3) -> bool:
	# Hook: judge every contact on this step's segment. true = nothing ended
	# the flight, commit the motion.
	return true


func _on_range_end() -> void:
	# Hook: the lifetime or the distance cap ran out.
	queue_free()


func flight_space() -> PhysicsDirectSpaceState3D:
	if not is_inside_tree():
		return null
	return get_world_3d().direct_space_state


func ray_query(mask: int) -> PhysicsRayQueryParameters3D:
	# This projectile's ONE reusable ray query (bodies only, hit_from_inside).
	if _ray_query == null:
		_ray_query = Kernel.make_ray(mask)
	_ray_query.collision_mask = mask
	return _ray_query


func sweep_segment(from: Vector3, to: Vector3, mask: int, exclude: Array[RID], max_casts: int,
		visitor: Callable) -> Vector2i:
	return Kernel.sweep(flight_space(), ray_query(mask), from, to, exclude, max_casts, visitor)
