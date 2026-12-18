class_name UltimateController
extends Node

# ---------------------------------------------------------------------------
# UltimateController: the run-owned owner of the equipped Ultimate, its ONE
# charge, its ONE effect object and the shared ACTIVE COMBAT clock (also the
# qualified-time clock of the permanent economy). Created by the Arena in
# _compose_controllers() right after
# the CombatController; freed with the scene (Restart/Title).
#
# OWNS
#   loadout     the Ultimate id FROZEN at run start (Arena: RunSession choice
#               -> GameProgress.resolve_ultimate). NONE is valid and default:
#               then no charge, no effect, no HUD line, no behaviour change
#   charge      UltimateCharge (90 active s, +0.25 s per accepted regular
#               direct weapon kill up to 30 s per cycle, one charge max;
#               Overdrive's gain x1.25 is bound once by bind_charge_gain)
#   activity    UltimateCombatActivity (active combat time, qualified
#               combat seconds published to the run's ProgressRun through
#               the injected qualified-seconds sink; fed by reward-eligible
#               direct hits and the Player's real-input counter)
#   effect      one effect instance of the frozen loadout (effects/*.gd)
#   pixel_fx    the ONE UltimatePixelFx of an EQUIPPED run (pixel presentation; a child
#               of this node, created in setup(); a NONE run has none and sets
#               no CombatController sink, so it behaves exactly as before).
#               advance() steps its clock once per PLAYING physics step
# DOES NOT OWN
#   the flow (reads RunFlow only), kills/XP/drops (the Arena's ONE kill
#   pipeline; effects deal Enemy.take_attributed_hit with ULTIMATE kinds),
#   input (the Player emits ultimate_requested), progression policy
#   (GameProgress), audio (an injected SFX sink)
#
# FLOW AND LIFECYCLE
#   advance()            the Arena's PLAYING physics step only (after the
#                        weapon effects): pause, choices, travel, SECURED and
#                        RESULT freeze charge, effect and clock
#   request_activation() refused (charge kept, reason counted) unless an
#                        Ultimate is equipped, the run is PLAYING and not
#                        secured, the player armed and alive, the charge
#                        ready, no effect busy and the effect agrees
#                        (Last Harvest refuses during Sand Step)
#   cancel_for_travel()  AREA_TRAVEL entry: the running effect ends without
#                        hits or catch-up events; the reached charge progress
#                        stays (a spent charge is never refunded, nothing is
#                        granted)
#   cancel_for_result()  SECURED finale and RESULT: the effect ends and the
#                        controller CLOSES for good (no activation, charge or
#                        clock afterwards, not even in the same frame)
#   _exit_tree()         Restart/Title/teardown: the effect ends, the combat
#                        sink is released; nothing outlives the scene
# ---------------------------------------------------------------------------

signal changed

const Catalog := preload("res://scripts/ultimates/ultimate_catalog.gd")
const Charge := preload("res://scripts/ultimates/ultimate_charge.gd")
const Activity := preload("res://scripts/ultimates/combat_activity.gd")
const UltimateContext := preload("res://scripts/ultimates/ultimate_context.gd")
const EffectBase := preload("res://scripts/ultimates/effects/ultimate_effect.gd")
const PixelFx := preload("res://scripts/presentation/ultimate_pixel_fx.gd")
const EFFECT_SCRIPTS := {
	&"sun_lance": preload("res://scripts/ultimates/effects/sun_lance_effect.gd"),
	&"gravity_core": preload("res://scripts/ultimates/effects/gravity_core_effect.gd"),
	&"crossfire": preload("res://scripts/ultimates/effects/crossfire_effect.gd"),
	&"dragon_breath": preload("res://scripts/ultimates/effects/dragon_breath_effect.gd"),
	&"titan_scythe": preload("res://scripts/ultimates/effects/titan_scythe_effect.gd"),
	&"last_harvest": preload("res://scripts/ultimates/effects/last_harvest_effect.gd"),
}
const READY_SFX := &"ultimate_ready"

# Activation refusal reasons (diagnostics; never shown as product text).
const REJECT_NONE := &"none_equipped"
const REJECT_CLOSED := &"closed"
const REJECT_FLOW := &"not_playing"
const REJECT_DISARMED := &"disarmed"
const REJECT_BUSY := &"busy"
const REJECT_NOT_READY := &"not_ready"

var flow: RunFlow
var run_state: RunState
var player: Node3D
var enemies: Node3D
var combat: CombatController
var loadout: StringName = Catalog.NONE
var charge := Charge.new()
var activity := Activity.new()
var effect: EffectBase = null
var context := UltimateContext.new()
var pixel_fx: PixelFx = null
var closed := false
var _qualified_sink: Callable = Callable()
var _last_direct_hits: int = 0
var _last_input_steps: int = 0
var _published_seconds: int = 0
# Diagnostics (tests and the debug inspector; gameplay never reads them).
var activations: int = 0
var rejections: Dictionary = {}
var kills_reported: int = 0
var kills_charged: int = 0
var kills_refused: int = 0
var kills_forwarded: int = 0
var travel_cancels: int = 0
var result_cancels: int = 0
var ready_cues: int = 0


func setup(run_flow: RunFlow, state: RunState, actor: Node3D, enemy_root: Node3D, effect_root: Node3D,
		combat_controller: CombatController, frozen_loadout: StringName, sfx_sink: Callable,
		qualified_sink: Callable) -> void:
	flow = run_flow
	run_state = state
	player = actor
	enemies = enemy_root
	combat = combat_controller
	_qualified_sink = qualified_sink
	_last_input_steps = _player_input_steps()
	context.flow = run_flow
	context.player = actor
	context.enemies = enemy_root
	context.effects = effect_root
	context.sfx = sfx_sink
	# Defence in depth: the loadout must belong to THIS player's character.
	var character_id: StringName = &""
	var definition: Variant = actor.get("character")
	if definition is CharacterDefinition:
		character_id = (definition as CharacterDefinition).id
	if Catalog.has(frozen_loadout) and Catalog.character_of(frozen_loadout) == character_id:
		loadout = frozen_loadout
		effect = EFFECT_SCRIPTS[frozen_loadout].new()
		# Ultimate pixel effects: the ONE presentation node of this equipped run.
		pixel_fx = PixelFx.new()
		pixel_fx.name = "UltimatePixelFx"
		add_child(pixel_fx)
		pixel_fx.setup(actor, loadout)
		context.fx = pixel_fx
	if actor.has_signal(&"ultimate_requested"):
		actor.connect(&"ultimate_requested", request_activation)
	if actor.has_signal(&"trigger_fired"):
		actor.connect(&"trigger_fired", _on_trigger_fired)
	if actor.has_signal(&"ultimate_dash_step"):
		actor.connect(&"ultimate_dash_step", _on_dash_step)
	if combat != null:
		combat.direct_hit_sink = _on_direct_hit
		_last_direct_hits = combat.qualifying_direct_hits
		if is_equipped():
			# Presentation / Crossfire sinks (CombatController ULTIMATE
			# PRESENTATION SINKS); never set for a run without an Ultimate.
			combat.ultimate_shot_sink = _on_shot_spawned
			combat.titan_swing_sink = _on_titan_swing


func bind_charge_gain(factor: float) -> bool:
	# OVERDRIVE (UltimateCharge CHARGE GAIN): the Arena binds the frozen trait
	# set's ultimate_charge_factor() ONCE right after setup(), before the first
	# step. Only the charge's gain changes; what counts as active time or as a
	# chargeable kill, the busy rule and the caps stay exactly as above. A run
	# without an Ultimate never charges, so the factor changes nothing there.
	if closed:
		return false
	return charge.bind_gain(factor)


func is_equipped() -> bool:
	return loadout != Catalog.NONE and effect != null


func is_busy() -> bool:
	return effect != null and effect.is_busy()


# ------------------------------------------------------------------- step --

func advance(delta: float) -> void:
	# One PLAYING physics step (Arena PHYSICS ORDER, after the weapon effects).
	if closed or flow == null or not flow.is_playing() or flow.secured:
		return
	if combat != null and combat.qualifying_direct_hits != _last_direct_hits:
		_last_direct_hits = combat.qualifying_direct_hits
		activity.note_direct_hit()
	var input_steps := _player_input_steps()
	if input_steps != _last_input_steps:
		_last_input_steps = input_steps
		activity.note_input()
	var active := is_active_combat()
	activity.advance(delta, active)
	_publish_qualified()
	# The presentation's ONE clock (one-shot flipbooks age and end here even
	# after their effect window closed; frozen whenever this step is).
	if pixel_fx != null:
		pixel_fx.advance(delta)
	if is_busy():
		effect.advance(delta, context)
		if not effect.is_busy():
			changed.emit()
		return
	if is_equipped() and active and charge.add_active_time(delta):
		_on_charge_ready()


func is_active_combat() -> bool:
	# See UltimateCombatActivity ACTIVE COMBAT TIME. At most one early-exit
	# pass over the live enemy container per physics step (bounded by the
	# director's live cap; the first living targetable enemy ends it).
	if flow == null or not flow.is_playing() or flow.secured or run_state == null or run_state.expired:
		return false
	if enemies == null:
		return false
	for enemy in enemies.get_children():
		if enemy.get("is_dead") == true:
			continue
		if enemy.has_method("can_take_damage") and bool(enemy.call("can_take_damage")):
			return true
	return false


func _player_input_steps() -> int:
	# The Player's real-input counter (Player.input_activity_steps); a plain
	# integer read once per step, no polling of input devices here.
	if not is_instance_valid(player):
		return 0
	var value: Variant = player.get("input_activity_steps")
	return int(value) if value is int else 0


func _publish_qualified() -> void:
	var whole := activity.qualified_whole_seconds()
	if whole <= _published_seconds:
		return
	_published_seconds = whole
	if _qualified_sink.is_valid():
		_qualified_sink.call(whole)


# ------------------------------------------------------------------ kills --

func on_kill_accepted(enemy: Node3D, direct: bool, summoned: bool) -> void:
	# The Arena's ONE kill pipeline, once per accepted kill (after its dedupe).
	# Only a regular DIRECT weapon kill of a non-summoned enemy charges, never
	# while an effect is busy (no self-recharge from Ultimate kills either:
	# those are never direct).
	kills_reported += 1
	if not is_equipped() or closed:
		return
	if is_busy():
		# AUTHORITATIVE DEATH OWNERSHIP: the effect learns of every ACCEPTED
		# kill (after the Arena's dedupe, before XP/drops; the corpse is still
		# valid, so its position can be snapshotted). Dragon Breath's death
		# burst hangs off this, never off a raw `defeated` signal.
		kills_forwarded += 1
		effect.on_kill_accepted(enemy, context)
	if not direct or summoned or is_busy():
		kills_refused += 1
		return
	var was_ready := charge.is_ready()
	if charge.add_kill():
		kills_charged += 1
	if not was_ready and charge.is_ready():
		_on_charge_ready()


func _on_charge_ready() -> void:
	ready_cues += 1
	context.play(READY_SFX)
	changed.emit()


# ------------------------------------------------------------- activation --

func request_activation() -> bool:
	var reason := activation_block_reason()
	if reason == &"":
		context.reference_damage = reference_damage()
		reason = effect.can_begin(context)
	if reason != &"":
		rejections[reason] = int(rejections.get(reason, 0)) + 1
		return false
	charge.consume()
	activations += 1
	effect.begin(context)
	changed.emit()
	return true


func activation_block_reason() -> StringName:
	if not is_equipped():
		return REJECT_NONE
	if closed:
		return REJECT_CLOSED
	if flow == null or not flow.is_playing() or flow.secured or run_state == null or run_state.expired:
		return REJECT_FLOW
	if player == null or not bool(player.get("combat_enabled")):
		return REJECT_DISARMED
	if is_busy():
		return REJECT_BUSY
	if not charge.is_ready():
		return REJECT_NOT_READY
	return &""


func reference_damage() -> float:
	# D: the normal weapon budget of ONE trigger/swing right now (see
	# UltimateCatalog), frozen into the effect at activation.
	if player != null and player.has_method("get_stats"):
		var stats: WeaponStats = player.call("get_stats")
		if stats != null:
			return stats.reference_volley()
	return 0.0


# ------------------------------------------------------------------ hooks --

func _on_trigger_fired(origin: Vector3, direction: Vector3, payload: AttackPayload) -> void:
	if is_busy() and not closed:
		effect.on_trigger(origin, direction, payload, context)


func _on_direct_hit(enemy: Node3D, payload: AttackPayload, killed: bool) -> void:
	if is_busy() and not closed:
		effect.on_direct_hit(enemy, payload, killed, context)


func _on_dash_step(from: Vector3, to: Vector3) -> void:
	if is_busy() and not closed:
		effect.on_dash_step(from, to, context)


func _on_shot_spawned(bullet: Node3D, origin: Vector3, direction: Vector3, payload: AttackPayload) -> void:
	# CombatController.ultimate_shot_sink: one ACCEPTED bullet / pellet.
	if is_busy() and not closed:
		effect.on_shot_spawned(bullet, origin, direction, payload, context)


func _on_titan_swing(center: Vector3, direction: Vector3, reach: float, arc: float, whirlwind: bool) -> bool:
	# CombatController.titan_swing_sink: true = the effect drew this swing.
	if is_busy() and not closed:
		return effect.on_titan_swing(center, direction, reach, arc, whirlwind, context)
	return false


# -------------------------------------------------------------- lifecycle --

func cancel_for_travel() -> void:
	if effect != null and effect.is_busy():
		travel_cancels += 1
		effect.cancel(context)
		changed.emit()


func cancel_for_result() -> void:
	# SECURED finale or RESULT: idempotent; nothing can start afterwards.
	if closed:
		return
	closed = true
	result_cancels += 1
	if effect != null:
		effect.cancel(context)
	changed.emit()


func _exit_tree() -> void:
	closed = true
	if effect != null:
		effect.cancel(context)
	if combat != null and is_instance_valid(combat):
		if combat.direct_hit_sink.is_valid() and combat.direct_hit_sink.get_object() == self:
			combat.direct_hit_sink = Callable()
		if combat.ultimate_shot_sink.is_valid() and combat.ultimate_shot_sink.get_object() == self:
			combat.ultimate_shot_sink = Callable()
		if combat.titan_swing_sink.is_valid() and combat.titan_swing_sink.get_object() == self:
			combat.titan_swing_sink = Callable()


# ---------------------------------------------------------------- queries --

func hud_state() -> Dictionary:
	# Plain data for RunHUD.update_ultimate ({} = no Ultimate equipped).
	if not is_equipped():
		return {}
	return {"id": loadout, "name": Catalog.display_name(loadout), "ready": charge.is_ready(),
		"ratio": charge.ratio(), "active": is_busy(), "remaining": maxf(0.0, effect.remaining),
		"closed": closed}


func owned_visuals() -> Array[Node3D]:
	# The presentation nodes that currently show something of the running
	# effect (empty when idle; pixel presentation: batched views, not one node per record).
	if effect == null:
		var none: Array[Node3D] = []
		return none
	return effect.owned_visuals()


func snapshot() -> Dictionary:
	return {"loadout": loadout, "closed": closed, "activations": activations, "rejections": rejections.duplicate(),
		"kills_reported": kills_reported, "kills_charged": kills_charged, "kills_refused": kills_refused,
		"kills_forwarded": kills_forwarded,
		"travel_cancels": travel_cancels, "result_cancels": result_cancels, "ready_cues": ready_cues,
		"charge": charge.snapshot(), "activity": activity.snapshot(),
		"effect": effect.snapshot() if effect != null else {}, "context_hits": context.hits_dealt,
		"context_kills": context.kills_dealt}
