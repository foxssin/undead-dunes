extends RefCounted

# ---------------------------------------------------------------------------
# UltimateVisuals: lightweight pixel-style placeholder visuals of the six
# Ultimates. SHARED immutable meshes/materials (created once, never
# recoloured per node), unshaded flat colours, no shadows, no particles and
# no textures. Every node an effect creates carries the metadata VISUAL_META
# = its kind and is parented to the run's effect root (freed with it, cleared
# by travel); effects list the nodes they OWN, ownership is never inferred
# from a node name.
# ---------------------------------------------------------------------------

const VISUAL_META := &"ultimate_effect"
const KIND_BEAM := &"sun_lance_beam"
const KIND_CORE := &"gravity_core"
const KIND_CORE_RING := &"gravity_core_ring"
const KIND_ARM := &"crossfire_arm"
const KIND_FLAME := &"dragon_burn"
const KIND_LANE := &"last_harvest_lane"

const BEAM_COLOR := Color(1.0, 0.86, 0.36, 0.85)
const CORE_COLOR := Color(0.55, 0.32, 0.95, 0.95)
const RING_COLOR := Color(0.62, 0.42, 1.0, 0.55)
const ARM_COLOR := Color(1.0, 0.5, 0.18, 1.0)
const FLAME_COLOR := Color(1.0, 0.42, 0.08, 0.9)
const INHERITED_FLAME_COLOR := Color(1.0, 0.7, 0.25, 0.75)
const LANE_COLOR := Color(0.72, 0.85, 1.0, 0.6)

static var _meshes: Dictionary = {}


static func shared_mesh(kind: StringName) -> Mesh:
	if _meshes.has(kind):
		return _meshes[kind]
	var mesh: Mesh
	match kind:
		KIND_BEAM:
			# Unit box along local -Z (scaled to the real beam length).
			var box := BoxMesh.new()
			box.size = Vector3(1.0, 1.0, 1.0)
			box.material = _flat(BEAM_COLOR, true)
			mesh = box
		KIND_CORE:
			var sphere := SphereMesh.new()
			sphere.radius = 0.55
			sphere.height = 1.1
			sphere.radial_segments = 8
			sphere.rings = 4
			sphere.material = _flat(CORE_COLOR, true)
			mesh = sphere
		KIND_CORE_RING:
			# Unit ring (outer radius 1) scaled to the REAL pull/damage radius.
			var ring := TorusMesh.new()
			ring.inner_radius = 0.9
			ring.outer_radius = 1.0
			ring.rings = 32
			ring.ring_segments = 4
			ring.material = _flat(RING_COLOR, true)
			mesh = ring
		KIND_ARM:
			var pellet := BoxMesh.new()
			pellet.size = Vector3(0.16, 0.16, 0.42)
			pellet.material = _flat(ARM_COLOR, false)
			mesh = pellet
		KIND_FLAME:
			var flame := PrismMesh.new()
			flame.size = Vector3(0.36, 0.5, 0.36)
			flame.material = _flat(FLAME_COLOR, true)
			mesh = flame
		&"dragon_burn_inherited":
			var weak := PrismMesh.new()
			weak.size = Vector3(0.26, 0.36, 0.26)
			weak.material = _flat(INHERITED_FLAME_COLOR, true)
			mesh = weak
		KIND_LANE:
			var lane := BoxMesh.new()
			lane.size = Vector3(1.0, 0.06, 1.0)
			lane.material = _flat(LANE_COLOR, true)
			mesh = lane
		_:
			var fallback := BoxMesh.new()
			fallback.size = Vector3(0.2, 0.2, 0.2)
			mesh = fallback
	_meshes[kind] = mesh
	return mesh


static func make(effect_root: Node, kind: StringName, mesh_kind: StringName, order: int) -> MeshInstance3D:
	# One owned visual node, or null when the effect root is unusable.
	if effect_root == null or not effect_root.is_inside_tree():
		return null
	var node := MeshInstance3D.new()
	node.name = "Ultimate_%s_%d" % [String(kind), order]
	node.set_meta(VISUAL_META, kind)
	node.mesh = shared_mesh(mesh_kind)
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	effect_root.add_child(node)
	return node


static func release(node: Variant) -> void:
	if is_instance_valid(node) and not (node as Node).is_queued_for_deletion():
		(node as Node).queue_free()


static func alive(node: Variant) -> bool:
	return is_instance_valid(node) and not (node as Node).is_queued_for_deletion() and (node as Node).is_inside_tree()


static func place_segment(node: MeshInstance3D, from: Vector3, to: Vector3, width: float, height: float) -> void:
	# Stretch a unit box between two points (horizontal), `width` wide.
	if node == null or not node.is_inside_tree():
		return
	var flat := Vector3(to.x - from.x, 0.0, to.z - from.z)
	var length := maxf(flat.length(), 0.05)
	var forward := flat / length if flat.length() > 0.0001 else Vector3.FORWARD
	# Local scale: width across, height up, length along the segment.
	var basis := Basis.looking_at(forward, Vector3.UP) * Basis.from_scale(Vector3(width, height, length))
	node.global_transform = Transform3D(basis, (from + to) * 0.5)


static func _flat(color: Color, translucent: bool) -> StandardMaterial3D:
	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.albedo_color = color
	material.cull_mode = BaseMaterial3D.CULL_DISABLED
	if translucent:
		material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	return material
