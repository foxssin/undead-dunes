extends "res://scripts/enemies/jackal_enemy.gd"

# ---------------------------------------------------------------------------
# DemiReaperEnemy: the Necropolis Demi-mutated Reaper (docs/ARCHITECTURE.md
# "Demi-mutated Reaper"). A regular enemy, unrelated to the playable Desert
# Reaper. It reuses the shared committed-charge state machine of
# jackal_enemy.gd unchanged (APPROACH, CIRCLE, TELEGRAPH, CHARGE, RECOVER,
# the charge_attackers slot, the on-screen gate, the frozen MeleeAttackContext,
# the one-hit ledger, the run-bound swept contact with its world sight ray,
# stagger, cancel_tracked_charge, the pixel lane) and only changes what makes
# it a Reaper:
#
#   STALK      CIRCLE does not orbit: the Reaper creeps straight in at
#              circle_speed until it is within circle_radius, then stands.
#   PLANT      TELEGRAPH (inherited): feet planted for telegraph_seconds while
#              the pixel lane shows the exact snapshotted direction and length.
#   LUNGE      CHARGE (inherited): straight along the snapshot. Tracking is
#              forced OFF on this Reaper's own sanitized copy, whatever the
#              data says, so the heading never follows the player after the
#              lock. One accepted hit per lunge, player HP only (infection is
#              forced off as well).
#   RECOVER    (inherited): recover_seconds standing still, also after a miss,
#              a wall stop or a stagger.
#
# WORLD SAFETY (the lane never promises a path through a blocker)
# Right before a telegraph the lunge length is clipped ONCE for this attack:
#   - to the room bounds handed in by bind_room() (AreaBounds.distance_to_wall
#     minus the body radius and wall_margin), and
#   - by ONE sphere cast (body radius, WORLD layer, lifted above the floor)
#     along the snapshot: the lunge ends before the first wall or solid prop.
# A clipped reach shorter than MIN_LUNGE_REACH starts no telegraph at all
# (the Reaper keeps stalking and retries after another settle time). During
# the lunge move_and_slide and the inherited is_on_wall() end still stop it
# at any blocker, and the swept player contact keeps its world sight ray, so
# a hit never passes through a wall. `attack` is this Reaper's PRIVATE
# sanitized copy (jackal_enemy._ready), so writing the clipped distance into
# it never touches the shared ChargeAttack resource.
#
# FACING: the custom visual (scenes/actors/visuals/necropolis/demi_reaper.tscn,
# modelled facing +Z, turned by the appearance's yaw_offset_degrees) is the
# body the inherited _face() turns. A rejected visual falls back to the plain
# capsule, never to the Jackal's canine body.
# ---------------------------------------------------------------------------

# A clipped lunge shorter than this is not worth a telegraph (metres).
const MIN_LUNGE_REACH := 1.0
# The sphere cast starts this far above the feet, so the floor never counts.
const PROBE_LIFT := 0.3
# Extra distance kept between the stopped body and the blocker it saw.
const WALL_SKIN := 0.05
const DEFAULT_WALL_MARGIN := 0.4

# The data's full lunge length (the shared ChargeAttack charge_distance).
var nominal_lunge: float = 4.0
# The current room (empty = unbounded) and the margin kept from its bounds.
var room: Rect2 = Rect2()
var wall_margin: float = DEFAULT_WALL_MARGIN
# Diagnostics (tests / inspector; gameplay never reads them).
var lunge_probes: int = 0
var lunges_clipped: int = 0
var lunges_refused: int = 0
var last_lunge_reach: float = 0.0

var _probe := PhysicsShapeQueryParameters3D.new()
var _probe_sphere := SphereShape3D.new()


func _ready() -> void:
	super()
	# The Reaper's lunge is never a homing or infecting attack (see the header).
	attack.tracking_enabled = false
	attack.tracking_window_fraction = 0.0
	attack.tracking_turn_rate_degrees = 0.0
	attack.tracking_max_turn_degrees = 0.0
	attack.infects = false
	nominal_lunge = attack.charge_distance
	last_lunge_reach = nominal_lunge
	_probe.collision_mask = BODY.WORLD
	_probe.shape = _probe_sphere


func bind_room(bounds: Rect2, margin: float = DEFAULT_WALL_MARGIN) -> void:
	# DemiReaperController: before add_child and on every area change.
	room = bounds if AreaBounds.is_bounded(bounds) else Rect2()
	wall_margin = clampf(margin, 0.0, 3.0) if is_finite(margin) else DEFAULT_WALL_MARGIN


func lunge_reach(direction: Vector3) -> float:
	# How far a lunge from here along `direction` may go (see WORLD SAFETY).
	var heading := Vector3(direction.x, 0.0, direction.z)
	if heading.length_squared() < 0.000001:
		return 0.0
	heading = heading.normalized()
	var radius := get_body_radius()
	var reach := nominal_lunge
	if AreaBounds.is_bounded(room):
		reach = minf(reach, AreaBounds.distance_to_wall(room, global_position, heading) - radius - wall_margin)
	if reach > 0.0 and is_inside_tree() and get_world_3d() != null:
		var travel := reach + WALL_SKIN
		_probe_sphere.radius = radius
		_probe.transform = Transform3D(Basis.IDENTITY, global_position + Vector3(0.0, PROBE_LIFT + radius, 0.0))
		_probe.motion = heading * travel
		var fractions := get_world_3d().direct_space_state.cast_motion(_probe)
		lunge_probes += 1
		if fractions.size() >= 1 and fractions[0] < 1.0:
			reach = minf(reach, travel * fractions[0] - WALL_SKIN)
	return maxf(0.0, reach)


# --------------------------------------------------------------- behavior --

func _orbit_velocity(to_player: Vector3, distance: float) -> Vector3:
	# STALK instead of the Jackal's orbit: straight in, then stand.
	if distance <= attack.circle_radius or distance < 0.001:
		return Vector3.ZERO
	return to_player / distance * attack.circle_speed


func _start_telegraph(to_player: Vector3) -> void:
	# Clip this attack's lunge BEFORE the inherited telegraph freezes it and
	# draws the lane, so the warning shows the real, blocker-free path.
	var direction := Vector3(to_player.x, 0.0, to_player.z)
	if direction.length_squared() < 0.0001:
		direction = -global_transform.basis.z
		direction.y = 0.0
	var reach := lunge_reach(direction)
	if reach < MIN_LUNGE_REACH:
		# Pinned against a blocker: no warning, no lunge; settle and retry.
		lunges_refused += 1
		state_time = 0.0
		return
	if reach < nominal_lunge - 0.001:
		lunges_clipped += 1
	attack.charge_distance = minf(reach, nominal_lunge)
	last_lunge_reach = attack.charge_distance
	super(direction)


# ------------------------------------------------------------------ visuals --

func _build_body_visual(_radius: float, _height: float, _color: Color) -> void:
	# Fallback only (the authored visual was rejected): the plain capsule with
	# hit_material stands in and is the node _face() turns.
	canine_root = mesh


func reaper_snapshot() -> Dictionary:
	# Plain data for tests and the debug inspector (a new dictionary per call).
	return {"state": int(state), "nominal_lunge": nominal_lunge, "lunge": attack.charge_distance,
		"last_reach": last_lunge_reach, "clipped": lunges_clipped, "refused": lunges_refused, "probes": lunge_probes,
		"room": room, "hits": charge_hits_accepted, "telegraphs": telegraphs_started, "charges": charges_started,
		"staggers": staggers, "dead": is_dead}
