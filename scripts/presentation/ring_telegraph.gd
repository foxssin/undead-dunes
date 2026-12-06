class_name RingTelegraph
extends RefCounted

# ---------------------------------------------------------------------------
# RingTelegraph: the shared presentation vocabulary of a Runner ring warning.
# Used by BOTH rings:
#   - Timed Survival's fixed 1:30 ring (TimedEventController; its _torus and
#     _material delegate here unchanged, so its look and behaviour are
#     identical to before the extraction)
#   - the recurring Endless Runner ring (RunnerRingEncounter)
# Static helpers only: no state, no node of its own, no RNG.
#   RING_SOUND / RING_COLOR  the audible cue and the warning colour
#   material(color)          an unshaded, alpha-blended StandardMaterial3D
#   torus(r, width, mat)     a flat ground ring (one TorusMesh per call, as
#                            the Timed ring always built it)
#   ring_point(...)          a point on a ring at an angle (X/Z plane)
#   flat_distance(a, b)      horizontal distance (Y ignored)
# ---------------------------------------------------------------------------

const RING_SOUND := &"runner_shriek"
const RING_COLOR := Color(1.0, 0.55, 0.15)


static func material(color: Color) -> StandardMaterial3D:
	var result := StandardMaterial3D.new()
	result.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	result.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	result.albedo_color = color
	return result


static func torus(radius: float, width: float, ring_material: Material) -> MeshInstance3D:
	var ring := MeshInstance3D.new()
	var mesh := TorusMesh.new()
	mesh.inner_radius = maxf(0.05, radius - width)
	mesh.outer_radius = radius
	mesh.rings = 48
	ring.mesh = mesh
	ring.material_override = ring_material
	ring.position.y = 0.06
	ring.scale = Vector3(1.0, 0.3, 1.0)
	ring.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return ring


static func ring_point(center: Vector3, angle: float, radius: float, height: float) -> Vector3:
	return Vector3(center.x + cos(angle) * radius, height, center.z + sin(angle) * radius)


static func flat_distance(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()
