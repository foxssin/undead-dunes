extends RefCounted

## Shared by the shop, the in-world weapon and the existing shot batch.
const ATLAS := preload("res://assets/sprites/weapons/shotguns.png")
const SOCKETS := preload("res://data/appearances/weapon_looks/shotgun_sockets.tres")
const IDS := {&"scatter_iron": 1, &"scatter_burrow": 2, &"scatter_thunder": 3}
const SIZE := 64
const PIXEL_SIZE := WorldPixel.SIZE
const PHASES := 9
const CARRY := PHASES
const BODY_CENTER := Vector2(32, 28)
static var _hands := [SOCKETS.grip_s, SOCKETS.grip_se, SOCKETS.grip_e, SOCKETS.grip_ne,
		SOCKETS.grip_n, SOCKETS.grip_nw, SOCKETS.grip_w, SOCKETS.grip_sw]
static var _carry := [SOCKETS.standard_carry, SOCKETS.iron_carry, SOCKETS.burrow_carry, SOCKETS.thunder_carry]
static var _tips := [
		SOCKETS.standard_ready, SOCKETS.standard_kick, SOCKETS.standard_settle,
		SOCKETS.iron_ready, SOCKETS.iron_kick, SOCKETS.iron_settle,
		SOCKETS.burrow_ready, SOCKETS.burrow_kick, SOCKETS.burrow_settle,
		SOCKETS.thunder_ready, SOCKETS.thunder_kick, SOCKETS.thunder_settle]


static func index_of(id: StringName) -> int:
	return IDS.get(id, 0)


static func sector(aim: Vector3) -> int:
	return posmod(roundi(atan2(aim.x, aim.z) / (PI * 0.25)), 8)


static func phase(pose: int) -> int:
	if pose < 17 or pose > 21:
		return CARRY
	return pose - 18 if pose == 19 or pose == 20 else 0


static func cell(model: int, facing: int, step: int) -> Rect2:
	# The four low-carry rows follow the four complete sets of weapon and FX cells.
	var row := 4 * PHASES + model if step == CARRY else model * PHASES + step
	return Rect2(facing * SIZE, row * SIZE, SIZE, SIZE)


static func grip(facing: int, pose: int) -> Vector2:
	return _hands[facing][pose]


static func tip(model: int, facing: int, pose: int) -> Vector2:
	var step := phase(pose)
	return _carry[model][facing] if step == CARRY else _tips[model * 3 + step][facing]


static func preview(id: StringName, facing: int, pose: int, sprite: Sprite2D) -> void:
	sprite.texture = ATLAS
	sprite.region_enabled = true
	sprite.region_rect = cell(index_of(id), facing, phase(pose))
	sprite.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	sprite.position = grip(facing, pose) - BODY_CENTER
	sprite.z_index = -1 if facing in [3, 4, 5] else 1
	sprite.visible = true
