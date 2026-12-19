extends Node

## Register the shared body and death atlases once on game startup.
const Variants := preload("res://scripts/presentation/actors/zombie_variant.gd")
@export var walker: ActorAppearance
@export var runner: ActorAppearance

func _ready() -> void:
	if not Variants.configure(walker, runner):
		push_warning("ZombieRoster: invalid body or death artwork. Using base visuals.")
