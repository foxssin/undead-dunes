extends RefCounted

# ---------------------------------------------------------------------------
# UltimateContext: the typed service bundle the UltimateController hands to
# its ONE effect object. Effects never receive the Arena or an autoload: the
# SFX sink is an injected Callable (GameAudio.play_sfx in a real run).
#
#   flow               the run's RunFlow (read only)
#   player             the run's Player (narrow ultimate hooks, see player.gd)
#   enemies / effects  the shared actor and effect roots of the Arena
#   queries            one bounded EffectQueries helper (physics broadphase,
#                      explicit max_results, reused parameter objects)
#   reference_damage   D, frozen at activation (UltimateCatalog "D")
#   sfx                func(id: StringName, pitch: float = 1.0)
#   fx                 the run's UltimatePixelFx (Paket F presentation; null
#                      in model tests and before setup). Effects only FEED it
#                      (pixel() returns it when it is still alive); it never
#                      feeds anything back.
# Nothing here keeps an enemy reference: effects store instance ids only.
# ---------------------------------------------------------------------------

const EffectQueries := preload("res://scripts/combat/effect_queries.gd")
const PixelFx := preload("res://scripts/presentation/ultimate_pixel_fx.gd")

var flow: RunFlow
var player: Node3D
var enemies: Node3D
var effects: Node3D
var queries := EffectQueries.new()
var reference_damage: float = 0.0
var sfx: Callable = Callable()
var fx: PixelFx = null
# Diagnostics: damaging calls issued by any effect of this run.
var hits_dealt: int = 0
var damage_dealt: float = 0.0
var kills_dealt: int = 0
# Diagnostics: cue REQUESTS per id (the sink may still throttle them).
var cue_requests: Dictionary = {}


func pixel() -> PixelFx:
	# The live presentation node, or null (never a freed instance).
	return fx if fx != null and is_instance_valid(fx) and not fx.is_queued_for_deletion() else null


func is_live() -> bool:
	# Damage, pulls and ignitions only while the run is in ordinary play. A
	# kill inside an effect step that secures the finale or opens a result
	# stops the rest of that step.
	return flow != null and flow.is_playing() and not flow.secured


func space() -> PhysicsDirectSpaceState3D:
	if effects == null or not effects.is_inside_tree():
		return null
	return effects.get_world_3d().direct_space_state


func aim() -> Vector3:
	# The player's live aim (mouse ray or stick), else its last movement.
	var direction := Vector3.ZERO
	if player != null and "current_aim_direction" in player:
		direction = player.get("current_aim_direction")
	direction.y = 0.0
	if direction.length_squared() < 0.0001 and player != null and "last_move_direction" in player:
		direction = player.get("last_move_direction")
		direction.y = 0.0
	return direction.normalized() if direction.length_squared() > 0.0001 else Vector3.FORWARD


func feet() -> Vector3:
	return player.global_position if player != null and player.is_inside_tree() else Vector3.ZERO


func play(id: StringName, pitch: float = 1.0) -> void:
	if sfx.is_valid() and id != &"":
		cue_requests[id] = int(cue_requests.get(id, 0)) + 1
		sfx.call(id, pitch)


func strike(enemy: Node3D, amount: float, kind: int) -> bool:
	# ONE attributed damaging call (Enemy.take_attributed_hit). Returns true
	# when it killed. Never called with a non-ultimate kind.
	if enemy == null or not is_instance_valid(enemy) or not (amount > 0.0) or not is_finite(amount):
		return false
	hits_dealt += 1
	damage_dealt += amount
	var killed := bool(enemy.call("take_attributed_hit", amount, kind))
	if killed:
		kills_dealt += 1
	return killed
