extends Resource

## Pixel coordinates of the gripping hand from the top left of each 64 x 56 cell.
## One list per facing, in the same column order as motion.png.
@export var grip_s: PackedVector2Array
@export var grip_se: PackedVector2Array
@export var grip_e: PackedVector2Array
@export var grip_ne: PackedVector2Array
@export var grip_n: PackedVector2Array
@export var grip_nw: PackedVector2Array
@export var grip_w: PackedVector2Array
@export var grip_sw: PackedVector2Array
