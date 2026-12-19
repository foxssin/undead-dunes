extends RefCounted

## Shared by the shop, the in-world weapon and the existing shot batch.
const ATLAS := preload("res://assets/sprites/weapons/sidearms.png")
const SOCKETS := preload("res://data/appearances/weapon_looks/sidearm_sockets.tres")
const IDS := {&"gun_brass": 1, &"gun_vulture": 2, &"gun_noon": 3}
const SIZE := 32
const PIXEL_SIZE := WorldPixel.SIZE
const PHASES := 9
const BODY_CENTER := Vector2(32, 28)
static var _hands := [SOCKETS.grip_s, SOCKETS.grip_se, SOCKETS.grip_e, SOCKETS.grip_ne,
		SOCKETS.grip_n, SOCKETS.grip_nw, SOCKETS.grip_w, SOCKETS.grip_sw]
static var _tips := [
		SOCKETS.standard_ready, SOCKETS.standard_kick, SOCKETS.standard_settle,
		SOCKETS.brass_ready, SOCKETS.brass_kick, SOCKETS.brass_settle,
		SOCKETS.vulture_ready, SOCKETS.vulture_kick, SOCKETS.vulture_settle,
		SOCKETS.noon_ready, SOCKETS.noon_kick, SOCKETS.noon_settle]


static func index_of(id: StringName) -> int:
	return IDS.get(id, 0)


static func sector(aim: Vector3) -> int:
	return posmod(roundi(atan2(aim.x, aim.z) / (PI * 0.25)), 8)


static func phase(pose: int) -> int:
	return pose - 18 if pose == 19 or pose == 20 else 0


static func cell(model: int, facing: int, step: int) -> Rect2:
	return Rect2(facing * SIZE, (model * PHASES + step) * SIZE, SIZE, SIZE)


static func grip(facing: int, pose: int) -> Vector2:
	return _hands[facing][clampi(pose - 16, 0, 6)]


static func tip(model: int, facing: int, pose: int) -> Vector2:
	return _tips[model * 3 + phase(pose)][facing]


static func preview(id: StringName, facing: int, pose: int, sprite: Sprite2D) -> void:
	sprite.texture = ATLAS
	sprite.region_enabled = true
	sprite.region_rect = cell(index_of(id), facing, phase(pose))
	sprite.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	sprite.position = grip(facing, pose) - BODY_CENTER
	sprite.z_index = -1 if facing in [3, 4, 5] else 1
	sprite.visible = pose >= 16 and pose <= 22
