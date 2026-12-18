extends StaticBody3D

# ---------------------------------------------------------------------------
# QA-ONLY target body for the Phantom Executioner model regression
# (tests/regression/phantom_executioner.gd). A slim STATIC box on the enemy hit
# layer only (BodyContacts.ENEMY_HIT = 4), standing on its origin (0 .. 1.8 m,
# like an enemy capsule), exposing the damage interface the effect reads on a
# real Enemy (is_dead, health, max_health, can_take_damage, get_body_radius,
# take_attributed_hit, an optional `definition` with is_boss). It records
# every hit (kind, amount, order) and DIES when its health reaches 0.
#   shielded  accepts the call but takes no damage (a status reducing it to 0)
#   gated     a boss PHASE GATE (e.g. underground): can_take_damage() is false
#             and every hit is refused, exactly like a gated real boss
#   boss      mark_boss_group() joins group "bosses"; mark_boss_definition()
#             sets a definition whose is_boss is true
# Never used by production code.
# ---------------------------------------------------------------------------

const BODY := preload("res://scripts/physics/body_contacts.gd")


# Named so it never shadows the global BossDefinition class (class_name in
# scripts/definitions/boss_definition.gd).
class PhantomFixtureBossDefinition extends Resource:
	var is_boss := true


static var hit_order: Array[int] = []

var max_health: float = 1.0e6
var health: float = 1.0e6
var is_dead := false
var shielded := false
var gated := false
var definition: Resource = null
var hits_taken: int = 0
var damage_taken: float = 0.0
var amounts: Array[float] = []
var kinds: Array[int] = []
var deaths: int = 0
# Called inside take_attributed_hit after the damage (the model uses it to
# end the run from within a hit, like the Arena's kill pipeline would).
var on_hit: Callable = Callable()


func _init(start_health: float = 1.0e6, fraction: float = 1.0) -> void:
	max_health = start_health
	health = start_health * clampf(fraction, 0.0, 1.0)
	collision_layer = BODY.ENEMY_HIT
	collision_mask = 0
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(0.3, 1.8, 0.3)
	shape.shape = box
	shape.position = Vector3.UP * 0.9
	add_child(shape)


func mark_boss_group() -> void:
	add_to_group(&"bosses")


func mark_boss_definition() -> void:
	definition = PhantomFixtureBossDefinition.new()


func fraction() -> float:
	return health / maxf(max_health, 0.001)


func get_body_radius() -> float:
	return 0.15


func can_take_damage() -> bool:
	return not is_dead and not gated


func take_attributed_hit(damage: float, kind: int) -> bool:
	hits_taken += 1
	if kinds.size() < 64:
		kinds.append(kind)
		amounts.append(damage)
	if hit_order.size() < 256:
		hit_order.append(get_instance_id())
	if is_dead or shielded or gated:
		return false
	var dealt := minf(maxf(damage, 0.0), health)
	damage_taken += dealt
	health -= dealt
	var killed := false
	if health <= 0.0:
		health = 0.0
		is_dead = true
		deaths += 1
		killed = true
	if on_hit.is_valid():
		on_hit.call()
	return killed
