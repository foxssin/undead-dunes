extends Resource

## Body cells are 64 x 56. Grip rows follow all 24 animation columns.
## Muzzle rows hold eight offsets from each grip,
## starting at south and turning toward east. All values are in source pixels.
## A second point on the bore, relative to the grip. The grip itself is below it.
@export var breech := Vector2(0, -2)
@export_group("Hand positions")
@export var grip_s: PackedVector2Array
@export var grip_se: PackedVector2Array
@export var grip_e: PackedVector2Array
@export var grip_ne: PackedVector2Array
@export var grip_n: PackedVector2Array
@export var grip_nw: PackedVector2Array
@export var grip_w: PackedVector2Array
@export var grip_sw: PackedVector2Array

@export_group("Standard muzzle offsets")
@export var standard_ready: PackedVector2Array
@export var standard_kick: PackedVector2Array
@export var standard_settle: PackedVector2Array
@export var standard_carry: PackedVector2Array

@export_group("Iron muzzle offsets")
@export var iron_ready: PackedVector2Array
@export var iron_kick: PackedVector2Array
@export var iron_settle: PackedVector2Array
@export var iron_carry: PackedVector2Array

@export_group("Burrow muzzle offsets")
@export var burrow_ready: PackedVector2Array
@export var burrow_kick: PackedVector2Array
@export var burrow_settle: PackedVector2Array
@export var burrow_carry: PackedVector2Array

@export_group("Thunder muzzle offsets")
@export var thunder_ready: PackedVector2Array
@export var thunder_kick: PackedVector2Array
@export var thunder_settle: PackedVector2Array
@export var thunder_carry: PackedVector2Array
