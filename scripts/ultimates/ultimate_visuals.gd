extends RefCounted

# ---------------------------------------------------------------------------
# UltimateVisuals: RETIRED placeholder meshes (replaced by the pixel presentation). The six Ultimates
# are now drawn by the run's ONE UltimatePixelFx
# (scripts/presentation/ultimate_pixel_fx.gd, art in ultimate_pixel_art.gd):
# batched atlas quads instead of one mesh node per beam, burn or lane, and no
# node-bound tween. Only the shared metadata key and the liveness helper
# remain here (every node the presentation shows still carries VISUAL_META).
# ---------------------------------------------------------------------------

const VISUAL_META := &"ultimate_effect"


static func alive(node: Variant) -> bool:
	return is_instance_valid(node) and not (node as Node).is_queued_for_deletion() and (node as Node).is_inside_tree()
