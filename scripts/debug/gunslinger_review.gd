extends Node3D
## F6 art review. Left/right steps a sector, Space toggles autoplay.
## Down switches between inspection and gameplay-scale framing.
const Shadows := preload("res://scripts/presentation/pixel_shadows.gd")
@export_range(0, 7) var sector := 0
@export_range(0.25, 4.0) var seconds_per_pose := 1.25
@export var autoplay := true
var elapsed := 0.0


func _ready() -> void:
	for actor: Node3D in [$Reference, $Medium, $Coarse]:
		Shadows.add_to(actor, Vector2(1.05, 0.88))
	turn_to(sector)


func turn_to(index: int) -> void:
	sector = posmod(index, 8)
	elapsed = 0.0
	var direction := Vector3.BACK.rotated(Vector3.UP, sector * PI / 4.0)
	$Reference.set_rig_motion(Vector3.ZERO, direction)
	$Medium/Sprite.frame = sector
	$Coarse/Sprite.frame = sector


func _process(delta: float) -> void:
	if autoplay:
		elapsed += delta
		if elapsed >= seconds_per_pose:
			turn_to(sector + 1)


func _unhandled_key_input(event: InputEvent) -> void:
	var key := event as InputEventKey
	if key == null or not key.pressed or key.echo:
		return
	match key.keycode:
		KEY_LEFT, KEY_RIGHT:
			autoplay = false
			turn_to(sector + (1 if key.keycode == KEY_RIGHT else -1))
		KEY_SPACE:
			autoplay = not autoplay
			elapsed = 0.0
		KEY_DOWN:
			$Camera.size = 18.0 if $Camera.size < 10.0 else 6.0
