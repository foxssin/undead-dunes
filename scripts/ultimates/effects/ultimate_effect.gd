extends RefCounted

# ---------------------------------------------------------------------------
# UltimateEffect: the common contract of the six Ultimate effects. One
# instance per run, created by the UltimateController for the FROZEN loadout
# and reused for every activation of that run.
#
# LIFECYCLE (driven only by the controller)
#   can_begin(ctx)   "" when an activation may start now, else a reason id
#                    (the charge is NOT spent on a refusal)
#   begin(ctx)       starts the effect with ctx.reference_damage = D frozen
#   advance(d, ctx)  one PLAYING physics step (pause, choices, travel, SECURED
#                    and RESULT never call it, so they freeze the effect)
#   cancel(ctx)      ends everything at once WITHOUT damage or catch-up
#                    events (travel, secured finale, result, Restart/Title)
#   is_busy()        true while the effect (or its bounded lingering part,
#                    e.g. Dragon Breath burns) still runs: no recharge then
# HOOKS (forwarded by the controller while busy)
#   on_trigger(origin, direction, payload, ctx)   a REGULAR projectile trigger
#   on_direct_hit(enemy, payload, killed, ctx)    a real bullet's direct hit
#   on_dash_step(from, to, ctx)                   an Ultimate dash step
#   on_kill_accepted(enemy, ctx)                  an ACCEPTED kill of the
#                                                 Arena's ONE pipeline (after
#                                                 its dedupe; any kind/source)
# Effects store enemy INSTANCE IDS only (never node references across steps)
# and bound every ledger, query and visual explicitly.
# ---------------------------------------------------------------------------

const Catalog := preload("res://scripts/ultimates/ultimate_catalog.gd")
const Visuals := preload("res://scripts/ultimates/ultimate_visuals.gd")
const DamageSource := preload("res://scripts/combat/damage_source.gd")
const EffectQueries := preload("res://scripts/combat/effect_queries.gd")
const UltimateContext := preload("res://scripts/ultimates/ultimate_context.gd")

const MAX_VERTICAL_GAP := 1.5
const EYE_HEIGHT := 0.9

var id: StringName = &""
var tuning: Dictionary = {}
var active := false
var remaining: float = 0.0
var reference_damage: float = 0.0
var _order: int = 0
# Diagnostics shared by every effect.
var activations: int = 0
var cancels: int = 0
var completions: int = 0
var queries_issued: int = 0


func _init(effect_id: StringName = &"") -> void:
	id = effect_id
	tuning = Catalog.tuning(effect_id)


func can_begin(_ctx: UltimateContext) -> StringName:
	return &""


func begin(ctx: UltimateContext) -> void:
	active = true
	activations += 1
	reference_damage = maxf(0.0, ctx.reference_damage)
	remaining = Catalog.duration(id)


func advance(_delta: float, _ctx: UltimateContext) -> void:
	pass


func cancel(_ctx: UltimateContext) -> void:
	if active:
		cancels += 1
	active = false
	remaining = 0.0
	_clear_visuals()


func finish(_ctx: UltimateContext) -> void:
	# Natural end of the effect window.
	if active:
		completions += 1
	active = false
	remaining = 0.0


func is_busy() -> bool:
	return active


func on_trigger(_origin: Vector3, _direction: Vector3, _payload: AttackPayload, _ctx: UltimateContext) -> void:
	pass


func on_direct_hit(_enemy: Node3D, _payload: AttackPayload, _killed: bool, _ctx: UltimateContext) -> void:
	pass


func on_dash_step(_from: Vector3, _to: Vector3, _ctx: UltimateContext) -> void:
	pass


func on_kill_accepted(_enemy: Node3D, _ctx: UltimateContext) -> void:
	pass


func owned_visuals() -> Array[MeshInstance3D]:
	var none: Array[MeshInstance3D] = []
	return none


func _clear_visuals() -> void:
	pass


func snapshot() -> Dictionary:
	return {"id": id, "active": active, "remaining": remaining, "reference_damage": reference_damage,
		"activations": activations, "cancels": cancels, "completions": completions, "queries": queries_issued}


func _next_order() -> int:
	_order += 1
	return _order


static func live_enemy(instance_id: int) -> Node3D:
	# The enemy behind a stored instance id, or null when it left/died.
	var node := instance_from_id(instance_id) as Node3D
	if node == null or not node.is_inside_tree() or node.get("is_dead") == true:
		return null
	return node


static func usable(enemy: Node3D, floor_y: float) -> bool:
	return EffectQueries.usable_target(enemy, floor_y, MAX_VERTICAL_GAP)


static func collect_visuals(nodes: Array) -> Array[MeshInstance3D]:
	var result: Array[MeshInstance3D] = []
	for node: Variant in nodes:
		if Visuals.alive(node):
			result.append(node as MeshInstance3D)
	return result
