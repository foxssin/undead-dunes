extends StaticBody3D

# ---------------------------------------------------------------------------
# QA-ONLY target body for tests/regression/projectile_foundation.gd. A slim
# STATIC box on the enemy hit layer only (BodyContacts.ENEMY_HIT = 4), in the
# "enemies" group (bullet ricochet search; also a Sentinel Revolvers target
# in the foundation's real-flight context proof), standing on its origin (0 .. 1.8
# m, like an enemy capsule). It answers the damage interface a bullet uses on
# a real Enemy (take_hit, take_attributed_hit, can_take_damage,
# get_health_fraction) and records every hit (amount, kind, order). It never
# dies and never moves. `damageable = false` makes it a corpse-like body that
# a sweep must SKIP. Never used by production code.
# ---------------------------------------------------------------------------

const BODY := preload("res://scripts/physics/body_contacts.gd")

static var order_counter: int = 0

var damageable := true
# Never dies (the passive target search, EffectQueries.usable_target, asks).
var is_dead := false
var hits_taken: int = 0
var amounts: Array[float] = []
var kinds: Array[int] = []
var hit_order: Array[int] = []


func _init(can_be_damaged: bool = true, thickness: float = 0.3) -> void:
	damageable = can_be_damaged
	collision_layer = BODY.ENEMY_HIT
	collision_mask = 0
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(thickness, 1.8, thickness)
	shape.shape = box
	shape.position = Vector3.UP * 0.9
	add_child(shape)
	add_to_group(&"enemies")


func can_take_damage() -> bool:
	return damageable


func get_health_fraction() -> float:
	return 1.0


func take_hit(damage: float = 1.0, _from_bleed: bool = false) -> bool:
	return take_attributed_hit(damage, 0)


func take_attributed_hit(damage: float, kind: int) -> bool:
	hits_taken += 1
	order_counter += 1
	hit_order.append(order_counter)
	amounts.append(damage)
	kinds.append(kind)
	return false
