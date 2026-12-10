extends StaticBody3D

# ---------------------------------------------------------------------------
# QA-ONLY persistent target for the Warden Blades saturation fixture
# (tests/regression/warden_blades_gameplay.gd "density"). A STATIC body on the
# enemy hit layer only (BodyContacts.ENEMY_HIT = 4), so dozens of them can sit
# exactly on the blade circle without pushing each other away (real enemy
# capsules block each other). It exposes the same damage interface the effect
# uses on a real Enemy (is_dead, health, can_take_damage, get_body_radius,
# take_attributed_hit) and never dies (very high health). Never used by
# production code.
# ---------------------------------------------------------------------------

const BODY := preload("res://scripts/physics/body_contacts.gd")
const RADIUS := 0.04

var max_health: float = 1.0e6
var health: float = 1.0e6
var is_dead := false
var hits_taken: int = 0


func _init() -> void:
	collision_layer = BODY.ENEMY_HIT
	collision_mask = 0
	var shape := CollisionShape3D.new()
	var sphere := SphereShape3D.new()
	sphere.radius = RADIUS
	shape.shape = sphere
	shape.position = Vector3.UP * 0.5
	add_child(shape)


func get_body_radius() -> float:
	return RADIUS


func can_take_damage() -> bool:
	return not is_dead


func take_attributed_hit(damage: float, _kind: int) -> bool:
	hits_taken += 1
	health = maxf(1.0, health - maxf(damage, 0.0))
	return false
