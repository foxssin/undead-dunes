extends Node

# ---------------------------------------------------------------------------
# PassiveController: the run-owned owner of the EQUIPPED passives (package
# 3a, docs/PASSIVES.md). Composed by the Arena in _compose_controllers()
# right after the UltimateController, from the passive list FROZEN in the
# run's SkillTreeBuild (never the live profile); freed with the scene.
#
# OWNS
#   warden      one WardenBladesEffect when Warden Blades is equipped (never
#               two: the frozen list is unique and setup() runs once)
#   view        its ONE WardenBladesView (fixed sprite pools)
# READS
#   the Player's UpgradeState run rank of each passive card (level-ups);
#   restoring the same run (pause, choices, travel) reuses the same effect
#   and view, so no second set of blades can ever appear
# DOES NOT OWN
#   kills/XP/drops (the Arena's ONE kill pipeline through Enemy.defeated),
#   input (passives need NO new gameplay input), progression policy, audio
#   (an injected SFX sink, GameAudio.play_sfx in a real run)
#
# FLOW AND LIFECYCLE
#   advance()            the Arena's PLAYING physics step only (after the
#                        Ultimate step): pause, every choice, travel, SECURED
#                        and RESULT freeze the blades; no catch-up afterwards
#   cancel_for_travel()  AREA_TRAVEL entry: blades hidden, ledger and pulse
#                        charge forgotten; they reappear at the player on the
#                        first PLAYING step of the new area (same rank)
#   cancel_for_result()  SECURED finale, RESULT (death included): closes for
#                        good, everything hidden
#   _exit_tree()         Restart/Title/teardown: closed; the view is freed
#                        with this node
# ---------------------------------------------------------------------------

signal changed

const PassiveCatalog := preload("res://scripts/progression/passives/passive_catalog.gd")
const WardenRules := preload("res://scripts/passives/warden_blades_rules.gd")
const WardenEffect := preload("res://scripts/passives/warden_blades_effect.gd")
const WardenView := preload("res://scripts/passives/warden_blades_view.gd")

var flow: RunFlow
var player: Node3D
var equipped: Array[StringName] = []
var warden: WardenEffect = null
var warden_view: Node3D = null
var closed := false
var _setup_done := false
# Diagnostics.
var travel_cancels: int = 0
var result_cancels: int = 0
var setups_refused: int = 0


func setup(run_flow: RunFlow, actor: Node3D, frozen_passives: Array, sfx_sink: Callable) -> bool:
	# ONCE per run; a second call is refused (no duplicate blades).
	if _setup_done:
		setups_refused += 1
		return false
	_setup_done = true
	flow = run_flow
	player = actor
	for value: Variant in frozen_passives:
		var passive_id := StringName(value) if (value is StringName or value is String) else &""
		if PassiveCatalog.has(passive_id) and not equipped.has(passive_id):
			equipped.append(passive_id)
	if equipped.has(WardenRules.ID):
		warden_view = WardenView.new()
		add_child(warden_view)
		warden = WardenEffect.new()
		warden.setup(run_flow, actor, sfx_sink, warden_view)
	return true


func has_passive(passive_id: StringName) -> bool:
	return equipped.has(passive_id)


func is_equipped() -> bool:
	return not equipped.is_empty()


func passive_rank(passive_id: StringName) -> int:
	if player == null or not is_instance_valid(player) or not has_passive(passive_id):
		return 0
	var upgrades: Variant = player.get("upgrades")
	if upgrades is UpgradeState:
		return (upgrades as UpgradeState).passive_rank(passive_id)
	return 0


func advance(delta: float) -> void:
	# One PLAYING physics step (Arena PHYSICS ORDER, after the Ultimate).
	if closed or flow == null or not flow.is_playing() or flow.secured:
		return
	if warden != null:
		warden.advance(delta, passive_rank(WardenRules.ID), _space())


func _space() -> PhysicsDirectSpaceState3D:
	if player == null or not is_instance_valid(player) or not player.is_inside_tree():
		return null
	return player.get_world_3d().direct_space_state


func cancel_for_travel() -> void:
	if warden != null:
		travel_cancels += 1
		warden.reset_transient()
		changed.emit()


func cancel_for_result() -> void:
	# Idempotent; nothing runs afterwards, not even in the same frame.
	if closed:
		return
	closed = true
	result_cancels += 1
	if warden_view != null and is_instance_valid(warden_view):
		warden_view.call("clear")
	changed.emit()


func _exit_tree() -> void:
	closed = true


func owned_visuals() -> Array[Node3D]:
	var nodes: Array[Node3D] = []
	if warden_view != null and is_instance_valid(warden_view):
		nodes.assign(warden_view.call("visible_nodes"))
	return nodes


func hud_state() -> Dictionary:
	# Plain data for a compact HUD/inspector line ({} = no passive equipped).
	if warden == null:
		return {}
	var rank := passive_rank(WardenRules.ID)
	return {"id": WardenRules.ID, "name": PassiveCatalog.display_name(WardenRules.ID), "rank": rank,
		"charge": warden.charge, "pulse": WardenRules.has_pulse(rank), "closed": closed}


func snapshot() -> Dictionary:
	return {"equipped": equipped.duplicate(), "closed": closed, "travel_cancels": travel_cancels,
		"result_cancels": result_cancels, "setups_refused": setups_refused,
		"warden": warden.snapshot() if warden != null else {},
		"views": get_child_count()}
