@tool
extends Resource

## One row per costume. Columns are head, chest, sleeve, forearm, thigh and boot.
@export var sheet: Texture2D
@export var boxes: Array[Rect2i]
## X coordinates of the top and bottom joints relative to each trimmed region.
@export var joints: Array[Vector2]

func parts_at(variant: int) -> Array:
	var result := []
	for c in 6:
		var i := 6 * variant + c
		result.append({"rect": Rect2(boxes[i]), "top_x": joints[i].x, "bot_x": joints[i].y})
	return result
