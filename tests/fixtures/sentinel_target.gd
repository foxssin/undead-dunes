extends StaticBody3D

# ---------------------------------------------------------------------------
# QA-ONLY target body for the Sentinel Revolvers search regression
# (tests/regression/sentinel_revolvers_search.gd). A slim STATIC box on the
# enemy hit layer only (BodyContacts.ENEMY_HIT = 4), visible, standing on its
# origin (the box spans 0 .. 1.8 m, like an enemy capsule), exposing the
# damage interface the effect uses on a real Enemy (is_dead, health,
# can_take_damage, get_body_radius, take_attributed_hit). `damageable =
# false` makes it an undamageable body (can_take_damage() false: never a
# target, refuses every hit). Never dies. Never used by production code.
# ---------------------------------------------------------------------------

const BODY := preload("res://scripts/physics/body_contacts.gd")

var max_health: float = 1.0e6
var health: float = 1.0e6
var is_dead := false
var damageable := true
var hits_taken: int = 0
var damage_taken: float = 0.0
var kinds: Array[int] = []


func _init(can_be_damaged: bool = true) -> void:
	damageable = can_be_damaged
	collision_layer = BODY.ENEMY_HIT
	collision_mask = 0
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(0.3, 1.8, 0.3)
	shape.shape = box
	shape.position = Vector3.UP * 0.9
	add_child(shape)


func get_body_radius() -> float:
	return 0.15


func can_take_damage() -> bool:
	return damageable and not is_dead


func take_attributed_hit(damage: float, kind: int) -> bool:
	hits_taken += 1
	if kinds.size() < 64:
		kinds.append(kind)
	if not damageable:
		return false
	damage_taken += maxf(damage, 0.0)
	health = maxf(1.0, health - maxf(damage, 0.0))
	return false
