extends RefCounted

# StandardMaterial3D samples the full backing image. Bind one UV rectangle
# per shared material, once, before the MultiMesh starts drawing instances.
static func bind(material: StandardMaterial3D, cell: AtlasTexture) -> void:
	var size := cell.atlas.get_size()
	var uv := cell.region.position / size
	var span := cell.region.size / size
	material.albedo_texture = cell.atlas
	material.uv1_scale = Vector3(span.x, span.y, 1)
	material.uv1_offset = Vector3(uv.x, uv.y, 0)
