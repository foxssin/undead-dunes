extends RefCounted

# Recover the sampled source pixels from the actual mesh UVs.
static func matches(material: StandardMaterial3D, cell: AtlasTexture) -> bool:
	if cell == null or material.albedo_texture != cell.atlas:
		return false
	var size := cell.atlas.get_size()
	var start := Vector2(material.uv1_offset.x, material.uv1_offset.y) * size
	var span := Vector2(material.uv1_scale.x, material.uv1_scale.y) * size
	return start.is_equal_approx(cell.region.position) and span.is_equal_approx(cell.region.size)
