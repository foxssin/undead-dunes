extends RefCounted

# ---------------------------------------------------------------------------
# PassiveFormation: the shared SCREEN-SPACE layout of the three passives
# (docs/ARCHITECTURE.md "Passive formation"). Preloaded, pure, no node kept,
# no autoloads. The run camera is ORTHOGRAPHIC (scenes/run/arena.tscn,
# Player/Camera3D: size 18 m, pitch -55 deg, no yaw), so a world offset maps
# LINEARLY onto the screen: screen right = camera basis X (world +X), screen
# up = camera basis Y. A ring of radius r around the player is therefore an
# ellipse r wide and only 0.82 r tall on screen, while the hero sprite is a
# 2.24 m tall billboard. The formation is laid out in screen terms:
#
#   hero        the body sprite: a 64 x 64 frame at 0.035 m per pixel,
#               centred HERO_CENTRE_HEIGHT above the feet (HERO_HALF_EXTENT
#               each way on screen); its opaque silhouette stays within
#               HERO_HALF_WIDTH of the centre line. Characters without sprite
#               art use a 0.45 m capsule (smaller on screen).
#   revolvers   Sentinel Revolvers: two FIXED pivots left and right of the
#               hero along the screen's horizontal axis (side_axis), at
#               shoulder height (SentinelRevolversRules SIDE_OFFSET 1.3 m,
#               MUZZLE_HEIGHT 1.5 m), BACK_OFFSET 0.28 m behind the player
#               (~9 px higher on screen: above the held weapon at rest):
#               outside the silhouette and inside the shield ring at every
#               aim angle, hover and recoil.
#   inner ring  Scrap Guardians: radius 2.2 m at 1.4 m: its 0.64 m shields
#               pass below the whole sprite frame, above it and outside both
#               revolvers (the revolvers sit just above the ring's widest point on
#               screen); 1.4 m is where descending lobs cross that ring.
#   outer ring  Warden Blades: radius 3.1 m (rank I 3.4 m) at the same 1.4 m
#               (one screen centre for both rings), at least 0.9 m outside the
#               shields, so a blade (and its short trail) never touches a
#               shield at any pair of angles.
# Every pair keeps at least MIN_GAP_PIXELS of empty screen at the reference
# resolution (REFERENCE_HEIGHT_PIXELS over the CAMERA_SIZE view) over the
# full common loop (FULL_LOOP_SECONDS) for every rank combination
# (tests/regression/passive_formation.gd, tests/visual/passive_formation_visual.gd).
# Not part of the formation: transient sparks / flashes at hit points, the
# flying Sentinel tracers, and the held weapon model of characters without
# sprite art (it turns with their aim).
# TELEPORT: a player jump of more than TELEPORT_DISTANCE in one step (debug
# placement, scripted relocation) never becomes a swept hit / block segment;
# the rings restart at the new place (no sweep across the jump).
# ---------------------------------------------------------------------------

const CAMERA_PITCH_DEGREES := -55.0
const CAMERA_SIZE := 18.0
const REFERENCE_HEIGHT_PIXELS := 720.0
const MIN_GAP_PIXELS := 2.0
const HERO_CENTRE_HEIGHT := 0.9
const HERO_HALF_EXTENT := 1.12
const HERO_HALF_WIDTH := 0.84
# Common period of the blades (2.4 s), the shields (3.2 s) and the revolver
# hover (1.6 s): after it every formation element is back in place.
const FULL_LOOP_SECONDS := 9.6
const TELEPORT_DISTANCE := 4.0


static func default_view_basis() -> Basis:
	# The shipped run camera's orientation (pitch -55 deg, no yaw / roll).
	return Basis.from_euler(Vector3(deg_to_rad(CAMERA_PITCH_DEGREES), 0.0, 0.0))


static func view_basis(node: Node) -> Basis:
	# The live orthographic camera of `node`'s viewport, else the shipped
	# default (bare actors in headless fixtures have no camera).
	if node != null and is_instance_valid(node) and node.is_inside_tree():
		var viewport := node.get_viewport()
		var camera: Camera3D = viewport.get_camera_3d() if viewport != null else null
		if camera != null and camera.projection == Camera3D.PROJECTION_ORTHOGONAL:
			return camera.global_basis.orthonormalized()
	return default_view_basis()


static func screen_offset(offset: Vector3, basis: Basis) -> Vector2:
	# A world offset in screen metres (x right, y up) under the camera basis.
	return Vector2(offset.dot(basis.x), offset.dot(basis.y))


static func screen_angle(direction: Vector3, basis: Basis, fallback: float = 0.0) -> float:
	# The on-screen angle of a world direction (0 = right, PI / 2 = up).
	var flat := screen_offset(direction, basis)
	if flat.length_squared() < 1.0e-8:
		return fallback
	return atan2(flat.y, flat.x)


static func side_axis(basis: Basis) -> Vector3:
	# The flat world direction that reads as "screen right".
	var axis := Vector3(basis.x.x, 0.0, basis.x.z)
	return axis.normalized() if axis.length_squared() > 1.0e-6 else Vector3.RIGHT


static func screen_basis(basis: Basis, angle: float) -> Basis:
	# A sprite lying in the camera plane (facing the camera) whose local +X
	# points along the on-screen angle.
	return basis * Basis(Vector3.BACK, angle)


static func teleported(previous: Vector3, current: Vector3) -> bool:
	# A jump too far for one step of real motion (see TELEPORT).
	if not previous.is_finite() or not current.is_finite():
		return false
	return Vector2(current.x - previous.x, current.z - previous.z).length() > TELEPORT_DISTANCE


static func pixels(metres: float) -> float:
	# Screen metres at the reference resolution (720 px over 18 m: 40 px/m).
	return metres * REFERENCE_HEIGHT_PIXELS / CAMERA_SIZE
