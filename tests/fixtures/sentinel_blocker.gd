extends StaticBody3D

# ---------------------------------------------------------------------------
# QA-ONLY body blocker for the Sentinel Revolvers gameplay suite
# (tests/regression/sentinel_revolvers_gameplay.gd "walls"). A wide, thin
# STATIC box on the enemy hit layer only (BodyContacts.ENEMY_HIT = 4) that
# is INVISIBLE (visible = false), so the target search never picks it (it
# only targets visible enemies) while a projectile flying through it still
# collides with it: the first valid body on the shot's path ends the shot
# (no pierce). Exposes the damage interface the effect uses on a real Enemy
# (is_dead, health, can_take_damage, get_body_radius, take_attributed_hit)
# and never dies. Never used by production code.
# ---------------------------------------------------------------------------

const BODY := preload("res://scripts/physics/body_contacts.gd")

var max_health: float = 1.0e6
var health: float = 1.0e6
var is_dead := false
var hits_taken: int = 0
var damage_taken: float = 0.0
var kinds: Array[int] = []


func _init(size: Vector3 = Vector3(3.4, 1.8, 0.3)) -> void:
	collision_layer = BODY.ENEMY_HIT
	collision_mask = 0
	visible = false
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = size
	shape.shape = box
	shape.position = Vector3.UP * (size.y * 0.5)
	add_child(shape)


func get_body_radius() -> float:
	return 0.15


func can_take_damage() -> bool:
	return not is_dead


func take_attributed_hit(damage: float, kind: int) -> bool:
	hits_taken += 1
	damage_taken += maxf(damage, 0.0)
	if kinds.size() < 64:
		kinds.append(kind)
	health = maxf(1.0, health - maxf(damage, 0.0))
	return false
