extends Resource

## Body cells are 64 x 56. Each grip row follows draw, aim, recoil and lower
## (columns 16 through 22). Muzzle rows hold eight offsets from each grip,
## starting at south and turning toward east. All values are in source pixels.
## A second point on the bore, relative to the grip. The grip itself is below it.
@export var breech := Vector2(0, -3)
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

@export_group("Brass muzzle offsets")
@export var brass_ready: PackedVector2Array
@export var brass_kick: PackedVector2Array
@export var brass_settle: PackedVector2Array

@export_group("Vulture muzzle offsets")
@export var vulture_ready: PackedVector2Array
@export var vulture_kick: PackedVector2Array
@export var vulture_settle: PackedVector2Array

@export_group("Noon muzzle offsets")
@export var noon_ready: PackedVector2Array
@export var noon_kick: PackedVector2Array
@export var noon_settle: PackedVector2Array
