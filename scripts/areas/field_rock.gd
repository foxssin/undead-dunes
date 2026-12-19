extends Sprite3D

# World metres keep the playable footprint independent of sprite resolution.
# The loose pebbles share one small central contact.
@export var footprint_widths := PackedFloat32Array([0.7, 0.95, 0.775, 0.35, 0.6, 0.4, 1.075, 0.875])
@export var heights := PackedFloat32Array([0.375, 0.75, 1.05, 0.3, 0.5, 0.4, 0.6, 0.65])

@onready var obstacle: StaticBody3D = $Obstacle
@onready var contact: CollisionShape3D = $Obstacle/CollisionShape3D
var shadow: MeshInstance3D


func _ready() -> void:
	frame_changed.connect(_fit_footprint)
	visibility_changed.connect(_sync_collision)
	_fit_footprint()
	_sync_collision()


func _fit_footprint() -> void:
	var diameter := footprint_widths[frame]
	var cylinder := contact.shape as CylinderShape3D
	cylinder.radius = diameter * 0.5
	cylinder.height = heights[frame]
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
