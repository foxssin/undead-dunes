class_name HunterBossController
extends Node

# ---------------------------------------------------------------------------
# HunterBossController: the RUN-level policy around the guaranteed hunter (the
# Gravebound Pursuer). The BossDirector owns the event itself (schedule slot,
# pending, warning, spawn, music, pressure, HUD, travel block, relocation,
# its own hazards); this controller owns what the RUN does at its end:
#   - recognising the hunter kill in the Arena's ONE kill pipeline (only the
#     node the director spawned for the hunter event: is_hunter_boss)
#   - the reward boundary, exactly once per run: ONE special reward chest
#     (key "hunter:<instance id>", source hunter_boss) holding ONE bonus level
#     (an ordinary upgrade choice on opening, boss-chest provenance) and ONE
#     Cure through the existing chest / CureController caps (a full pouch
#     leaves it as an ordinary ground pickup, never a refund). That Cure IS
#     the boss's earned guaranteed Cure: no second generic boss chest/Cure.
#     Coin Rewards: a currency-eligible hunter kill's 100 boss Coins ride in
#     the SAME chest as a verified claim (never a second chest or payout).
#   - the progression fact: victory_committed(boss_id, event_token) is
#     emitted ONCE, right after the director accepted the genuine death, so
#     the Arena reports it to ProgressRun.record_hunter_victory, which
#     requires that same accepted scheduled-boss token (see ProgressRun).
#   - player-facing toasts for the hunter's status (presentation only)
#
# SURVIVE 15 MIN FINALE (Survival15 package; RunModePolicy.hunter_finale)
#   The SAME recognition and the SAME verified fact, split so the Arena can
#   secure the victory BEFORE any reward or modal:
#     accept_finale(enemy)   the director accepts the genuine death of THE
#                            finale actor; records the victory token. NO
#                            special chest, NO bonus level (the Arena's ONE
#                            finale chest carries the earned Cure).
#     commit_finale_fact()   emits victory_committed ONCE (-> ProgressRun.
#                            record_hunter_victory, mode-checked there), after
#                            the Arena secured the victory and reserved its
#                            finale chest. There is no second Cure/XP owner.
#   on_defeated() (Endless) is unchanged.
#
# INVARIANTS
#   A lost actor, failed spawn, configuration failure, debug/summoned copy,
#   distance removal (never emits `defeated`), result/Restart/Title, a
#   duplicated death signal or a second call grant nothing. The chest model
#   also refuses a repeated key (defence in depth).
# ---------------------------------------------------------------------------

signal victory_committed(boss_id: StringName, event_token: int)

const BOSS_DIRECTOR := preload("res://scripts/boss/boss_director.gd")
const CHEST_SOURCE := &"hunter_boss"
const CHEST_KEY_PREFIX := "hunter:"

var flow: RunFlow
var bosses: Node3D
var hud: Control
# The run's chest service, assigned by the Arena right after composition.
var reward_chests: RewardChestController
var clock: Callable

# Diagnostics (validation; never read by gameplay).
var kills: int = 0
var victories: int = 0
var chest_id: int = 0
var reward_rejections: int = 0
var toasts_shown: int = 0
# SURVIVE 15 MIN FINALE facts emitted (0 or 1).
var finale_facts: int = 0
var _victory_token: int = 0


func setup(run_flow: RunFlow, boss_director: Node3D, run_hud: Control, run_clock: Callable) -> void:
	flow = run_flow
	bosses = boss_director
	hud = run_hud
	clock = run_clock
	bosses.hunter_status_changed.connect(_on_status_changed)


func is_hunter_kill(enemy: Node) -> bool:
	return is_instance_valid(enemy) and bool(bosses.is_hunter_boss(enemy))


func on_defeated(enemy: Node3D, origin: Vector3, reward_cures: int, fallen_name: String,
		boss_coin_token: int = 0) -> bool:
	# Called by the Arena kill pipeline for the hunter node (after its XP shard
	# and the scheduled-boss fact). Returns true when THIS call committed the
	# victory. The director accepts only the CURRENT, genuinely dead hunter.
	# `boss_coin_token` (Coin Rewards): this kill's token when the run holds a
	# currency-eligible boss-Coin entitlement for it, else 0. The special
	# chest then also owes that claim (RewardChestModel BOSS COIN CLAIM).
	kills += 1
	if victories > 0 or not bosses.on_boss_defeated(enemy, float(clock.call())):
		reward_rejections += 1
		return false
	victories += 1
	_victory_token = enemy.get_instance_id()
	# The boss's earned Cure (CureController rolled it; the hunter's data says
	# 1.0) goes into THIS chest; the generic boss chest is never requested.
	var cures := 1 if reward_cures > 0 else 0
	if reward_chests != null:
		# CHANGED CONTRACT (package 2b): an ordinary level, never
		# Insight-eligible (Insight is the permanent shared node).
		var reward := {"levels": 1, "cures": cures, "cure_source": CureEconomyModel.SOURCE_BOSS,
			"level_source": RunState.CHOICE_SOURCE_BOSS_CHEST}
		if boss_coin_token != 0 and boss_coin_token == _victory_token:
			reward["boss_coins"] = boss_coin_token
		chest_id = reward_chests.request_chest({"key": CHEST_KEY_PREFIX + str(_victory_token),
			"source": CHEST_SOURCE, "origin": origin, "reward": reward})
	if chest_id > 0:
		_toast(LocText.msg("{boss} has fallen! The hunter becomes the hunted. A special chest appeared.",
			{"boss": LocText.msg(fallen_name)}))
	else:
		reward_rejections += 1
		_toast(LocText.msg("{boss} has fallen!", {"boss": LocText.msg(fallen_name)}))
	victory_committed.emit(hunter_boss_id(), _victory_token)
	return true


func accept_finale(enemy: Node3D) -> bool:
	# See SURVIVE 15 MIN FINALE. True exactly once, for the genuine death of
	# the node the director spawned for this finale event.
	kills += 1
	if victories > 0 or not bosses.on_boss_defeated(enemy, float(clock.call())):
		reward_rejections += 1
		return false
	victories += 1
	_victory_token = enemy.get_instance_id()
	return true


func commit_finale_fact() -> bool:
	# Emits the verified fact once, only after accept_finale succeeded.
	if victories != 1 or _victory_token == 0 or finale_facts > 0:
		reward_rejections += 1
		return false
	finale_facts += 1
	victory_committed.emit(hunter_boss_id(), _victory_token)
	return true


func hunter_boss_id() -> StringName:
	var definition: Variant = bosses.get(&"hunter_boss")
	return (definition as BossDefinition).id if definition is BossDefinition else &""


func _on_status_changed(status: int) -> void:
	# Presentation only; nothing is ever paid here.
	if flow == null or flow.state == RunFlow.State.RESULT:
		return
	var params := {"boss": LocText.msg(String(bosses.get_hunter_display_name()))}
	if status == BOSS_DIRECTOR.HunterStatus.WARNING:
		_toast(LocText.msg("{boss} has found your trail.", params))
	elif status == BOSS_DIRECTOR.HunterStatus.RETRY:
		_toast(LocText.msg("{boss} lost your trail. It will hunt you again.", params))
	elif status == BOSS_DIRECTOR.HunterStatus.FAILED:
		_toast(LocText.msg("{boss} cannot rise this run. No reward.", params))


func _toast(message: Variant) -> void:
	toasts_shown += 1
	if hud != null and hud.has_method(&"show_toast"):
		hud.call(&"show_toast", message)


func snapshot() -> Dictionary:
	return {"kills": kills, "victories": victories, "chest_id": chest_id, "rejections": reward_rejections,
		"toasts": toasts_shown, "token": _victory_token, "finale_facts": finale_facts}
