extends RefCounted

## Shared by the shop and equipped model. Both use a wrist origin at (10, 9).
const GRIP := Vector2(10, 9)
const PIXEL_SIZE := WorldPixel.SIZE
const HEAD_TEXELS := 31.0
const DEFAULT := preload("res://assets/sprites/weapons/scythes_default.tres")
const FRAMES := {
	&"reaper_flint": preload("res://assets/sprites/weapons/scythes_flint.tres"),
	&"reaper_mirror": preload("res://assets/sprites/weapons/scythes_mirror.tres"),
	&"reaper_eclipse": preload("res://assets/sprites/weapons/scythes_eclipse.tres"),
}


static func frames_for(id: StringName) -> SpriteFrames:
	return FRAMES.get(id, DEFAULT)


static func apply(look: WeaponLook, id: StringName) -> void:
	# The caller owns a local copy. Preserve the legacy 1.55 m head mount.
	look.sprite_frames = frames_for(id)
	look.pixel_size = PIXEL_SIZE
	look.grip = GRIP
	look.head_texels = HEAD_TEXELS


static func preview(id: StringName, sprite: Sprite2D) -> void:
	sprite.texture = frames_for(id).get_frame_texture(&"idle", 0)
	sprite.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	sprite.region_enabled = false
	sprite.centered = false
	sprite.offset = -GRIP
	sprite.visible = true
