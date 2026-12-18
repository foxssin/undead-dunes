extends Node

# ---------------------------------------------------------------------------
# PassiveController: the run-owned owner of the EQUIPPED passives
# (docs/ARCHITECTURE.md "Passives"). Composed by the Arena in _compose_controllers()
# right after the UltimateController, from the passive list FROZEN in the
# run's SkillTreeBuild (never the live profile); freed with the scene.
#
# OWNS (each at most ONCE: the frozen list is unique and setup() runs once)
#   warden          one WardenBladesEffect when Warden Blades is equipped
#   warden_view     its ONE WardenBladesView (fixed sprite pools)
#   sentinel        one SentinelRevolversEffect when Sentinel Revolvers is
#                   equipped (Gunslinger passive)
#   sentinel_view   its ONE SentinelRevolversView (fixed sprite pools)
#   scrap           one ScrapGuardiansEffect when Scrap Guardians is equipped
#                   (Scattergunner passive): the shared block-charge pool and the swept
#                   shield geometry; it is also the run's PROJECTILE
#                   INTERCEPTOR (projectile_interceptor(), handed by the Arena
#                   to CombatController's hostile projectile pool)
#   scrap_view      its ONE ScrapGuardiansView (fixed sprite pools)
#   totem           one ThunderTotemEffect when Thunder Totem is equipped
#                   (bought on the SHARED page): stationary totems planted
#                   near the player (pooled, at most two), chain lightning
#   totem_view      its ONE ThunderTotemView (fixed sprite pools)
#   phantom         one PhantomExecutionerEffect when Phantom Executioner is
#                   equipped (the Reaper's second tree passive): a strike
#                   every few seconds on the most wounded visible enemy; no
#                   idle follower
#   phantom_view    its ONE PhantomExecutionerView (fixed sprite pools)
#   swarm           one CarrionSwarmEffect when Carrion Swarm is equipped
#                   (granted by the achievement Grounded): waves of undead
#                   vultures diving through a nearby visible group every few
#                   seconds; no idle or orbiting follower
#   swarm_view      its ONE CarrionSwarmView (fixed sprite pools)
#   A cardless TRAIT (PassiveCatalog KIND_TRAIT) composes no effect or view
#   here: it stays in `equipped` (has_passive, loadout order) and shows in
#   hud_state() with its kind and modifiers but no rank; its numbers live
#   in the run's frozen PassiveTraitSet (SkillTreeBuild.traits()) and act
#   through SkillTreeBuild.run_max_hp() / run_armour() and the Player's
#   PassiveTraitRuntime (walking, basic attack rate, direct weapon damage
#   incl. the elite-and-boss part), never here.
#   Any three may be equipped together (Shared Passive Slots III):
#   independent effects, independent run ranks (their own level-up cards),
#   independent query / ray / projectile / audio budgets. A Warden-only or
#   Warden + Sentinel build composes exactly what it composed before.
# READS
#   the Player's UpgradeState run rank of each passive card (level-ups);
#   restoring the same run (pause, choices, travel) reuses the same effects
#   and views, so no second set of blades / revolvers can ever appear
# DOES NOT OWN
#   kills/XP/drops (the Arena's ONE kill pipeline through Enemy.defeated),
#   input (passives need NO new gameplay input), progression policy, audio
#   (an injected SFX sink, GameAudio.play_sfx in a real run)
#
# FLOW AND LIFECYCLE
#   advance()            the Arena's PLAYING physics step only (after the
#                        Ultimate step): pause, every choice, travel, SECURED
#                        and RESULT freeze every passive; no catch-up
#   cancel_for_travel()  AREA_TRAVEL entry: everything hidden; blade ledger,
#                        pulse charge, live revolver shots and flashes,
#                        every live totem / arc, a pending phantom
#                        follow-up with its drawn phantom and every vulture
#                        in flight with a pending second wave are dropped; they reappear at
#                        the player on the first PLAYING step of the new area
#                        (same ranks; totems with their next wave)
#   cancel_for_result()  SECURED finale, RESULT (death included): closes for
#                        good, every shot and totem removed, everything hidden
#   _exit_tree()         Restart/Title/teardown: closed; the views are freed
#                        with this node
# ---------------------------------------------------------------------------

signal changed

const PassiveCatalog := preload("res://scripts/progression/passives/passive_catalog.gd")
const PassiveTraits := preload("res://scripts/progression/passives/passive_traits.gd")
const WardenRules := preload("res://scripts/passives/warden_blades_rules.gd")
const WardenEffect := preload("res://scripts/passives/warden_blades_effect.gd")
const WardenView := preload("res://scripts/passives/warden_blades_view.gd")
const SentinelRules := preload("res://scripts/passives/sentinel_revolvers_rules.gd")
const SentinelEffect := preload("res://scripts/passives/sentinel_revolvers_effect.gd")
const SentinelView := preload("res://scripts/passives/sentinel_revolvers_view.gd")
const ScrapRules := preload("res://scripts/passives/scrap_guardians_rules.gd")
const ScrapEffect := preload("res://scripts/passives/scrap_guardians_effect.gd")
const ScrapView := preload("res://scripts/passives/scrap_guardians_view.gd")
const TotemRules := preload("res://scripts/passives/thunder_totem_rules.gd")
const TotemEffect := preload("res://scripts/passives/thunder_totem_effect.gd")
const TotemView := preload("res://scripts/passives/thunder_totem_view.gd")
const PhantomRules := preload("res://scripts/passives/phantom_executioner_rules.gd")
const PhantomEffect := preload("res://scripts/passives/phantom_executioner_effect.gd")
const PhantomView := preload("res://scripts/passives/phantom_executioner_view.gd")
const SwarmRules := preload("res://scripts/passives/carrion_swarm_rules.gd")
const SwarmEffect := preload("res://scripts/passives/carrion_swarm_effect.gd")
const SwarmView := preload("res://scripts/passives/carrion_swarm_view.gd")
const RANK_NUMERALS: Array[String] = ["", " I", " II", " III"]

var flow: RunFlow
var player: Node3D
var equipped: Array[StringName] = []
var warden: WardenEffect = null
var warden_view: Node3D = null
var sentinel: SentinelEffect = null
var sentinel_view: Node3D = null
var scrap: ScrapEffect = null
var scrap_view: Node3D = null
var totem: TotemEffect = null
var totem_view: Node3D = null
var phantom: PhantomEffect = null
var phantom_view: Node3D = null
var swarm: SwarmEffect = null
var swarm_view: Node3D = null
var closed := false
var _setup_done := false
# Diagnostics.
var travel_cancels: int = 0
var result_cancels: int = 0
var setups_refused: int = 0


func setup(run_flow: RunFlow, actor: Node3D, frozen_passives: Array, sfx_sink: Callable) -> bool:
	# ONCE per run; a second call is refused (no duplicate blades/revolvers).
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
	if equipped.has(SentinelRules.ID):
		sentinel_view = SentinelView.new()
		add_child(sentinel_view)
		sentinel = SentinelEffect.new()
		sentinel.setup(run_flow, actor, sfx_sink, sentinel_view)
	if equipped.has(ScrapRules.ID):
		scrap_view = ScrapView.new()
		add_child(scrap_view)
		scrap = ScrapEffect.new()
		scrap.setup(run_flow, actor, sfx_sink, scrap_view)
	if equipped.has(TotemRules.ID):
		totem_view = TotemView.new()
		add_child(totem_view)
		totem = TotemEffect.new()
		totem.setup(run_flow, actor, sfx_sink, totem_view)
	if equipped.has(PhantomRules.ID):
		phantom_view = PhantomView.new()
		add_child(phantom_view)
		phantom = PhantomEffect.new()
		phantom.setup(run_flow, actor, sfx_sink, phantom_view)
	if equipped.has(SwarmRules.ID):
		swarm_view = SwarmView.new()
		add_child(swarm_view)
		swarm = SwarmEffect.new()
		swarm.setup(run_flow, actor, sfx_sink, swarm_view)
	return true


func projectile_interceptor() -> RefCounted:
	# The run's hostile projectile interceptor (Scrap Guardians) or null.
	return scrap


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
	var space := _space()
	if warden != null:
		warden.advance(delta, passive_rank(WardenRules.ID), space)
	# The Warden's cut may have ended the run in this very step.
	if sentinel != null and not closed and flow.is_playing() and not flow.secured:
		sentinel.advance(delta, passive_rank(SentinelRules.ID), space)
	# The shields queries nothing; their swept geometry of THIS step is read
	# by the hostile projectile pool right after (Arena PHYSICS ORDER).
	if scrap != null and not closed and flow.is_playing() and not flow.secured:
		scrap.advance(delta, passive_rank(ScrapRules.ID))
	# The totems' chains may end the run themselves; the effect stops at once.
	if totem != null and not closed and flow.is_playing() and not flow.secured:
		totem.advance(delta, passive_rank(TotemRules.ID), space)
	# The phantom's cut may end the run itself; the effect stops at once.
	if phantom != null and not closed and flow.is_playing() and not flow.secured:
		phantom.advance(delta, passive_rank(PhantomRules.ID), space)
	# A vulture's strike may end the run itself; the effect stops at once.
	if swarm != null and not closed and flow.is_playing() and not flow.secured:
		swarm.advance(delta, passive_rank(SwarmRules.ID), space)


func _space() -> PhysicsDirectSpaceState3D:
	if player == null or not is_instance_valid(player) or not player.is_inside_tree():
		return null
	return player.get_world_3d().direct_space_state


func cancel_for_travel() -> void:
	if warden == null and sentinel == null and scrap == null and totem == null and phantom == null and swarm == null:
		return
	travel_cancels += 1
	if warden != null:
		warden.reset_transient()
	if sentinel != null:
		sentinel.reset_transient()
	if scrap != null:
		# Sparks and drawn shields are hidden; charges, countdown and rank stay.
		scrap.reset_transient()
	if totem != null:
		# Every totem, arc and spark is dropped; rank and spawn countdown stay.
		totem.reset_transient()
	if phantom != null:
		# The pending follow-up and the drawn phantom are dropped; rank and
		# strike countdown stay.
		phantom.reset_transient()
	if swarm != null:
		# Every vulture in flight and a pending second wave are dropped; rank
		# and wave countdown stay.
		swarm.reset_transient()
	changed.emit()


func cancel_for_result() -> void:
	# Idempotent; nothing runs afterwards, not even in the same frame.
	if closed:
		return
	closed = true
	result_cancels += 1
	if sentinel != null:
		sentinel.close()
	if scrap != null:
		scrap.close()
	if totem != null:
		totem.close()
	if phantom != null:
		phantom.close()
	if swarm != null:
		swarm.close()
	for view: Node3D in _views():
		view.call("clear")
	changed.emit()


func _exit_tree() -> void:
	closed = true
	if sentinel != null:
		sentinel.close()
	if scrap != null:
		scrap.close()
	if totem != null:
		totem.close()
	if phantom != null:
		phantom.close()
	if swarm != null:
		swarm.close()


func owned_visuals() -> Array[Node3D]:
	var nodes: Array[Node3D] = []
	for view: Node3D in _views():
		var shown: Array[Node3D] = []
		shown.assign(view.call("visible_nodes"))
		nodes.append_array(shown)
	return nodes


func _views() -> Array[Node3D]:
	# The live views in a fixed order (never a freed one).
	var result: Array[Node3D] = []
	if warden_view != null and is_instance_valid(warden_view):
		result.append(warden_view)
	if sentinel_view != null and is_instance_valid(sentinel_view):
		result.append(sentinel_view)
	if scrap_view != null and is_instance_valid(scrap_view):
		result.append(scrap_view)
	if totem_view != null and is_instance_valid(totem_view):
		result.append(totem_view)
	if phantom_view != null and is_instance_valid(phantom_view):
		result.append(phantom_view)
	if swarm_view != null and is_instance_valid(swarm_view):
		result.append(swarm_view)
	return result


func hud_state() -> Dictionary:
	# Plain data for a compact HUD/inspector line ({} = no passive equipped).
	# "passives" lists every equipped passive in loadout order; the top-level
	# keys repeat the FIRST entry (the single-passive key shape).
	var entries: Array[Dictionary] = []
	for passive_id in equipped:
		if passive_id == WardenRules.ID and warden != null:
			var warden_rank := passive_rank(WardenRules.ID)
			entries.append({"id": WardenRules.ID, "name": PassiveCatalog.display_name(WardenRules.ID), "rank": warden_rank,
				"charge": warden.charge, "pulse": WardenRules.has_pulse(warden_rank), "closed": closed})
		elif passive_id == SentinelRules.ID and sentinel != null:
			var sentinel_rank := passive_rank(SentinelRules.ID)
			entries.append({"id": SentinelRules.ID, "name": PassiveCatalog.display_name(SentinelRules.ID),
				"rank": sentinel_rank, "range": SentinelRules.shot_range(sentinel_rank),
				"interval": SentinelRules.interval(sentinel_rank), "shots": SentinelRules.shots_per_tick(sentinel_rank),
				"live_shots": sentinel.active_count(), "closed": closed})
		elif passive_id == ScrapRules.ID and scrap != null:
			var scrap_rank := passive_rank(ScrapRules.ID)
			entries.append({"id": ScrapRules.ID, "name": PassiveCatalog.display_name(ScrapRules.ID), "rank": scrap_rank,
				"shields": ScrapRules.shield_count(scrap_rank), "charges": scrap.charges,
				"capacity": ScrapRules.capacity(scrap_rank), "recharge_left": scrap.recharge_left, "closed": closed})
		elif passive_id == TotemRules.ID and totem != null:
			var totem_rank := passive_rank(TotemRules.ID)
			entries.append({"id": TotemRules.ID, "name": PassiveCatalog.display_name(TotemRules.ID), "rank": totem_rank,
				"targets": TotemRules.chain_targets(totem_rank), "interval": TotemRules.spawn_interval(totem_rank),
				"totems": TotemRules.totems_per_wave(totem_rank), "live_totems": totem.live_count(),
				"next_wave": totem.cooldown, "closed": closed})
		elif passive_id == PhantomRules.ID and phantom != null:
			var phantom_rank := passive_rank(PhantomRules.ID)
			entries.append({"id": PhantomRules.ID, "name": PassiveCatalog.display_name(PhantomRules.ID),
				"rank": phantom_rank, "damage": PhantomRules.hit_damage(phantom_rank),
				"hits": PhantomRules.hits_per_strike(phantom_rank), "execute": PhantomRules.executes(phantom_rank),
				"next_strike": phantom.cooldown, "pending": phantom.pending_count(), "closed": closed})
		elif passive_id == SwarmRules.ID and swarm != null:
			var swarm_rank := passive_rank(SwarmRules.ID)
			entries.append({"id": SwarmRules.ID, "name": PassiveCatalog.display_name(SwarmRules.ID),
				"rank": swarm_rank, "damage": SwarmRules.DAMAGE, "birds": SwarmRules.birds_per_wave(swarm_rank),
				"targets": SwarmRules.targets_per_bird(swarm_rank), "waves": SwarmRules.waves_per_volley(swarm_rank),
				"next_wave": swarm.cooldown, "live_birds": swarm.live_count(), "closed": closed})
		elif PassiveCatalog.is_trait(passive_id):
			# A cardless trait: name, kind and modifiers, never a rank.
			entries.append(PassiveTraits.hud_entry(PassiveCatalog.PASSIVES, passive_id, closed))
	if entries.is_empty():
		return {}
	var result: Dictionary = entries[0].duplicate()
	result["passives"] = entries
	result["line"] = hud_line(entries)
	return result


static func hud_line(entries: Array[Dictionary]) -> String:
	# "Warden Blades I · Sentinel Revolvers" in the current language (rank 0 =
	# the base form shows no numeral; a trait never shows one).
	var parts := PackedStringArray()
	for entry in entries:
		var rank_value := clampi(int(entry.get("rank", 0)), 0, RANK_NUMERALS.size() - 1)
		if StringName(entry.get("kind", &"")) == PassiveCatalog.KIND_TRAIT:
			rank_value = 0
		parts.append(LocText.translate(String(entry.get("name", ""))) + RANK_NUMERALS[rank_value])
	return LocText.tr_format("shared.passives_passives", {"passives": ", ".join(parts)})


func snapshot() -> Dictionary:
	return {"equipped": equipped.duplicate(), "closed": closed, "travel_cancels": travel_cancels,
		"result_cancels": result_cancels, "setups_refused": setups_refused,
		"warden": warden.snapshot() if warden != null else {},
		"sentinel": sentinel.snapshot() if sentinel != null else {},
		"scrap": scrap.snapshot() if scrap != null else {},
		"totem": totem.snapshot() if totem != null else {},
		"phantom": phantom.snapshot() if phantom != null else {},
		"swarm": swarm.snapshot() if swarm != null else {},
		"views": get_child_count()}
