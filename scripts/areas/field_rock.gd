extends Sprite3D

# The field obstacle inherits the oasis prop's atlas. Measure footprints in
# source texels, not the padded 48 x 48 cell. The three loose pebbles share
# one small central contact, leaving the space around them traversable.
@export var footprint_widths := PackedInt32Array([28, 38, 31, 14, 24, 16, 43, 35])
@export var heights := PackedInt32Array([15, 30, 42, 12, 20, 16, 24, 26])

@onready var obstacle: StaticBody3D = $Obstacle
@onready var contact: CollisionShape3D = $Obstacle/CollisionShape3D
var shadow: MeshInstance3D


func _ready() -> void:
	frame_changed.connect(_fit_footprint)
	visibility_changed.connect(_sync_collision)
	_fit_footprint()
	_sync_collision()


func _fit_footprint() -> void:
	var diameter := footprint_widths[frame] * pixel_size
	var cylinder := contact.shape as CylinderShape3D
	cylinder.radius = diameter * 0.5
	cylinder.height = heights[frame] * pixel_size
	contact.position.y = cylinder.height * 0.5
	var size := Vector2(diameter + 0.2, diameter * 0.75 + 0.2)
	if shadow == null:
		shadow = PixelShadows.add_to(self, size, Vector3(0, 0, 0.06))
	else:
		PixelShadows.resize(shadow, size)


func _sync_collision() -> void:
	# A hidden sprite still owns a physics body. Tile recycling, moving to
	# another area and event reservations must retire the contact as well.
	obstacle.collision_layer = 1 if is_visible_in_tree() else 0
