@tool
extends "res://scripts/presentation/actors/actor_visual.gd"

## Resolve the same live grip for the swing node, trail and Titan attachment.
const Motion := preload("res://scripts/presentation/actors/desert_reaper_motion.gd")


func _ready() -> void:
	# The editor foot marker belongs on the model root.
	pass


func weapon_grip_world() -> Variant:
	var model := get_parent() as Motion
	if model == null or not model.is_node_ready():
		return null
	return model.cell_point(model.grip_pixel())
