extends StaticBody3D

# ---------------------------------------------------------------------------
# QA-ONLY target body for the Thunder Totem model regression
# (tests/regression/thunder_totem.gd). A slim STATIC box on the enemy hit
# layer only (BodyContacts.ENEMY_HIT = 4), standing on its origin (0 .. 1.8 m,
# like an enemy capsule), exposing the damage interface the effect uses on a
# real Enemy (is_dead, health, can_take_damage, get_body_radius,
# take_attributed_hit). It records every hit (kind, amount, order) and DIES
# when its health reaches 0 (is_dead, can_take_damage false; a dead body
# refuses every later hit). `shielded` accepts the call but takes no damage
# (an enemy status that reduces the hit to 0). Never used by production code.
# ---------------------------------------------------------------------------

const BODY := preload("res://scripts/physics/body_contacts.gd")

static var hit_order: Array[int] = []

var max_health: float = 1.0e6
var health: float = 1.0e6
var is_dead := false
var shielded := false
var hits_taken: int = 0
var damage_taken: float = 0.0
var kinds: Array[int] = []
var deaths: int = 0
# Called inside take_attributed_hit after the damage (the model uses it to
# end the run from within a chain, like the Arena's kill pipeline would).
var on_hit: Callable = Callable()


func _init(start_health: float = 1.0e6) -> void:
	max_health = start_health
	health = start_health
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
	return not is_dead


func take_attributed_hit(damage: float, kind: int) -> bool:
	hits_taken += 1
	if kinds.size() < 64:
		kinds.append(kind)
	if hit_order.size() < 256:
		hit_order.append(get_instance_id())
	if is_dead or shielded:
		return false
	var dealt := minf(maxf(damage, 0.0), health)
	damage_taken += dealt
	health -= dealt
	var killed := false
	if health <= 0.0:
		is_dead = true
		deaths += 1
		killed = true
	if on_hit.is_valid():
		on_hit.call()
	return killed
