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
#   on_shot_spawned(bullet, origin, direction,    an ACCEPTED bullet / pellet
#       payload, ctx)                             right after it entered the
#                                                 tree (CombatController.
#                                                 spawn_bullet; Crossfire
#                                                 resolves it at once)
#   on_titan_swing(center, direction, reach,      a Titan Scythe swing with its
#       arc, whirlwind, ctx) -> bool              REAL enlarged shape; true =
#                                                 the effect drew it (no legacy
#                                                 MeleeSlash sector)
# Effects store enemy INSTANCE IDS only (never node references across steps)
# and bound every ledger, query and visual explicitly.
#
# PRESENTATION (Ultimate pixel effects): effects never own a node. They feed the run's ONE
# UltimatePixelFx (ctx.pixel(); scripts/presentation/ultimate_pixel_fx.gd)
# with their real records; _clear_visuals() empties it. owned_visuals() lists
# the nodes that currently show something of this effect. begin() also hands
# the player's cosmetic skin accent to it (UltimatePixelFx.set_accent).
# ---------------------------------------------------------------------------

const Catalog := preload("res://scripts/ultimates/ultimate_catalog.gd")
const DamageSource := preload("res://scripts/combat/damage_source.gd")
const EffectQueries := preload("res://scripts/combat/effect_queries.gd")
const UltimateContext := preload("res://scripts/ultimates/ultimate_context.gd")
const PixelFx := preload("res://scripts/presentation/ultimate_pixel_fx.gd")
const PixelArt := preload("res://scripts/presentation/ultimate_pixel_art.gd")

const MAX_VERTICAL_GAP := 1.5
const EYE_HEIGHT := 0.9

var id: StringName = &""
var tuning: Dictionary = {}
var active := false
var remaining: float = 0.0
var reference_damage: float = 0.0
# The presentation this effect feeds (set at begin; never a gameplay input).
var _fx: PixelFx = null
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
	_fx = ctx.pixel()
	# SKIN ACCENT (cosmetic only): the player's weapon look may tint THIS
	# Ultimate's art (Player.ultimate_accent; WHITE = the shipped palette).
	# Every one of the six effects reaches this line through super.begin.
	var fx := pixel()
	if fx != null:
		var accent := Color.WHITE
		if ctx.player != null and is_instance_valid(ctx.player) and ctx.player.has_method(&"ultimate_accent"):
			accent = WeaponLook.clean_accent(ctx.player.call(&"ultimate_accent", id))
		fx.set_accent(accent)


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


func on_shot_spawned(_bullet: Node3D, _origin: Vector3, _direction: Vector3, _payload: AttackPayload,
		_ctx: UltimateContext) -> void:
	pass


func on_titan_swing(_center: Vector3, _direction: Vector3, _reach: float, _arc: float, _whirlwind: bool,
		_ctx: UltimateContext) -> bool:
	return false


func pixel() -> PixelFx:
	# The live presentation node, or null (model tests, a freed scene).
	return _fx if _fx != null and is_instance_valid(_fx) and not _fx.is_queued_for_deletion() else null


func owned_visuals() -> Array[Node3D]:
	var fx := pixel()
	if fx == null or not is_busy():
		var none: Array[Node3D] = []
		return none
	return fx.visual_nodes()


func _clear_visuals() -> void:
	var fx := pixel()
	if fx != null:
		fx.clear()


func snapshot() -> Dictionary:
	return {"id": id, "active": active, "remaining": remaining, "reference_damage": reference_damage,
		"activations": activations, "cancels": cancels, "completions": completions, "queries": queries_issued}


static func live_enemy(instance_id: int) -> Node3D:
	# The enemy behind a stored instance id, or null when it left/died.
	var node := instance_from_id(instance_id) as Node3D
	if node == null or not node.is_inside_tree() or node.get("is_dead") == true:
		return null
	return node


static func usable(enemy: Node3D, floor_y: float) -> bool:
	return EffectQueries.usable_target(enemy, floor_y, MAX_VERTICAL_GAP)


static func body_radius(enemy: Node3D) -> float:
	return float(enemy.call("get_body_radius")) if enemy.has_method("get_body_radius") else 0.4


static func flat_distance(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()
