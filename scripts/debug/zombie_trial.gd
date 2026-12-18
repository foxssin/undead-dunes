extends Node

# Run this scene with F6. Only a trial session owns the crowd art resources.
# The standard boot path never instantiates this scene or loads these textures.
const Variants := preload("res://scripts/presentation/actors/zombie_variant.gd")
@export var walker: ActorAppearance
@export var runner: ActorAppearance
@export var start: PackedScene

func _ready() -> void:
	if not Variants.use_trial(walker, runner):
		push_error("Zombie trial: assign both rig profiles and their matching death sheet.")
		return
	get_tree().change_scene_to_packed.call_deferred(start)
