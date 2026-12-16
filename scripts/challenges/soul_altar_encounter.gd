extends "res://scripts/challenges/necropolis_site_encounter.gd"

# ---------------------------------------------------------------------------
# SoulAltarEncounter: the Necropolis SOUL ALTAR (Endless, optional;
# scenes/encounters/soul_altar_encounter.tscn with the authored
# scenes/areas/necropolis/soul_altar.tscn). The shared site life (timing,
# spacing, placement on the loops, guidance, interaction) is
# NecropolisSiteEncounter; this script adds the offer and the pact.
#
# TIMING: ODDS on the run clock from 240 s, one roll per 30 eligible s,
# 30 % + 15 points per miss, certain at 450 s. Its own stream and the shared
# EncounterSpacing keep it apart from the Cursed Sarcophagus.
#
# OFFER (interact, free): a paused ENCOUNTER card (SoulAltarModal) with three
# options, keyboard / mouse / controller, Back = Leave:
#   Pact of Fury     pay hp_cost HP: +damage_bonus outgoing weapon damage
#   Pact of Warding  pay hp_cost HP: damage_reduction less HP damage taken
#   Leave            nothing is paid; the altar stays and may be reopened
# Each card is frozen with a token; choose() re-checks everything in the
# same call (token, open card, phase, blockers, HP). The payment is STRICTLY
# NONLETHAL (RunState.pay_hp: at least 1 HP remains); without enough HP both
# pacts are shown disabled with the reason and nothing can be paid.
#
# PACT: pact_seconds of ACTIVE time (PLAYING frames only: pause, level-ups,
# every modal and the result freeze it), shown as a HUD status line with the
# remaining seconds and a bar. Effects are ABSOLUTE values on the run's own
# temporary slots (UpgradeState.set_pact_damage_multiplier,
# RunState.set_temporary_damage_reduction), restored to neutral on expiry,
# on the result and on teardown: no stat drift, no profile edit, no blessing
# slot used. A bought pact is the altar's one successful use of the run.
# ---------------------------------------------------------------------------

const MODAL_SCRIPT := preload("res://scripts/challenges/soul_altar_modal.gd")
const PACT_OWNER := &"soul_pact"
const KIND_FURY := &"fury"
const KIND_WARD := &"ward"
# The card's Back/Escape chooses the option of this kind (IdentityEncounterMenu).
const KIND_LEAVE := &"leave"
const PAY_SOUND := &"gravekeeper_soul_burst"
const PACT_SOUND := &"blessing_gain"
const PACT_COLOR := Color(1.0, 0.55, 0.35)

@export var hp_cost: float = 20.0
@export var damage_bonus: float = 0.25
@export var damage_reduction: float = 0.25
@export var pact_seconds: float = 45.0

var modal: EncounterModal
var offer_token: int = 0
var offer_open := false
var pact_kind: StringName = &""
var pact_left: float = 0.0

# Diagnostics.
var offers_opened: int = 0
var pacts_bought: int = 0
var pacts_expired: int = 0
var leaves: int = 0
var hp_refusals: int = 0
var choice_rejections: int = 0


func default_timing() -> EncounterTimingPolicy:
	return caller_odds(240.0, 30.0, 0.3, 0.15, 450.0)


func _on_site_bound() -> void:
	var ui_parent: Node = context.hud.get_parent() if context.hud.get_parent() != null else context.hud
	var card := MODAL_SCRIPT.new()
	card.name = "SoulAltarModal"
	add_child(card)
	card.setup(context.flow, ui_parent, get_offer_view, choose, cancel_offer, interrupt_channels)
	modal = card


func get_modal() -> EncounterModal:
	return modal


# ------------------------------------------------------------------ offer --

func _interact() -> bool:
	offer_token += 1
	offer_open = true
	if not bool(context.request_modal.call(modal)):
		offer_open = false
		return false
	offers_opened += 1
	return true


func interrupt_channels() -> void:
	if context.interrupt_channels.is_valid():
		context.interrupt_channels.call()


func cancel_offer() -> void:
	offer_open = false


func can_pay() -> bool:
	return context.run_state.can_pay_hp(hp_cost)


func get_offer_view() -> Dictionary:
	# The frozen card as LocText descriptors (rendered in the current language).
	if not offer_open:
		return {}
	var info: Array = [LocText.msg("Trade {hp} HP for a pact of {seconds} seconds. Opening this offer is free.",
		{"hp": roundi(hp_cost), "seconds": roundi(pact_seconds)}), LocText.msg("The run is paused.")]
	return {"heading": LocText.mark("Soul Altar"), "info": info, "options": _options(), "token": offer_token}


func _options() -> Array:
	var params := {"hp": roundi(hp_cost), "seconds": roundi(pact_seconds)}
	var permission := use_block_reason()
	var paying := can_pay()
	var fury: Array = [LocText.msg("+{percent}% damage for {seconds} s",
		{"percent": roundi(damage_bonus * 100.0), "seconds": roundi(pact_seconds)})]
	var ward: Array = [LocText.msg("Take {percent}% less damage for {seconds} s",
		{"percent": roundi(damage_reduction * 100.0), "seconds": roundi(pact_seconds)})]
	var cost := LocText.msg("Costs {hp} HP. It never takes your last HP.", params)
	var once := LocText.msg("Once per run.")
	var enabled := paying and permission.is_empty() and phase == Phase.REVEALED
	if not paying:
		var shortage := LocText.msg("Not enough HP: you need more than {hp} HP (you have {current}).",
			{"hp": roundi(hp_cost), "current": floori(context.run_state.hp)})
		fury.append(shortage)
		ward.append(shortage)
	elif not permission.is_empty():
		fury.append(LocText.msg(permission))
		ward.append(LocText.msg(permission))
	else:
		fury.append_array([cost, once])
		ward.append_array([cost, once])
	return [
		{"kind": KIND_FURY, "title": LocText.msg("Pact of Fury"), "lines": fury, "enabled": enabled},
		{"kind": KIND_WARD, "title": LocText.msg("Pact of Warding"), "lines": ward, "enabled": enabled},
		{"kind": KIND_LEAVE, "title": LocText.msg("Leave"),
			"lines": [LocText.msg("Nothing is paid. The altar stays.")], "enabled": true},
	]


func choose(token: int, kind: StringName) -> void:
	# The card's single submission; every rule is checked again here.
	if modal == null or not modal.is_modal_active() or not offer_open or token != offer_token:
		choice_rejections += 1
		return
	if kind == KIND_LEAVE:
		offer_open = false
		leaves += 1
		GameAudio.play_sfx(&"ui_back")
		modal.finish_choice()
		return
	if kind != KIND_FURY and kind != KIND_WARD:
		choice_rejections += 1
		_present()
		return
	if phase != Phase.REVEALED or not use_block_reason().is_empty() or not can_pay():
		choice_rejections += 1
		if not can_pay():
			hp_refusals += 1
		_present()
		return
	if not context.run_state.pay_hp(hp_cost):
		choice_rejections += 1
		hp_refusals += 1
		_present()
		return
	offer_open = false
	pacts_bought += 1
	_begin_pact(kind)
	_mark_spent(context.elapsed())
	GameAudio.play_sfx(PAY_SOUND)
	GameAudio.play_sfx(PACT_SOUND)
	if kind == KIND_FURY:
		context.hud.show_toast(LocText.msg("Pact of Fury sealed: +{percent}% damage for {seconds} s.",
			{"percent": roundi(damage_bonus * 100.0), "seconds": roundi(pact_seconds)}))
	else:
		context.hud.show_toast(LocText.msg("Pact of Warding sealed: {percent}% less damage for {seconds} s.",
			{"percent": roundi(damage_reduction * 100.0), "seconds": roundi(pact_seconds)}))
	modal.finish_choice()


func _present() -> void:
	if modal != null and modal.has_method(&"present"):
		modal.call(&"present")


# ------------------------------------------------------------------ pact --

func _player_upgrades() -> UpgradeState:
	if context == null or not is_instance_valid(context.player):
		return null
	var value: Variant = context.player.get(&"upgrades")
	return value as UpgradeState if value is UpgradeState else null


func _begin_pact(kind: StringName) -> void:
	pact_kind = kind
	pact_left = pact_seconds
	if kind == KIND_FURY:
		var upgrades := _player_upgrades()
		if upgrades != null:
			upgrades.set_pact_damage_multiplier(1.0 + damage_bonus)
	else:
		context.run_state.set_temporary_damage_reduction(damage_reduction)
	_update_pact_line()


func is_pact_active() -> bool:
	return pact_kind != &""


func _advance_owned(delta: float, _now: float) -> void:
	if pact_kind == &"":
		return
	pact_left -= delta
	if pact_left <= 0.0:
		pacts_expired += 1
		_end_pact()
		context.hud.show_toast(LocText.msg("The Soul Pact fades."))
		return
	_update_pact_line()


func _update_pact_line() -> void:
	var seconds := ceili(maxf(0.0, pact_left))
	var line: Dictionary
	if pact_kind == KIND_FURY:
		line = LocText.msg("Pact of Fury: +{percent}% damage ({seconds}s)",
			{"percent": roundi(damage_bonus * 100.0), "seconds": seconds})
	else:
		line = LocText.msg("Pact of Warding: {percent}% less damage taken ({seconds}s)",
			{"percent": roundi(damage_reduction * 100.0), "seconds": seconds})
	context.hud.update_status_line(PACT_OWNER, line, clampf(pact_left / maxf(pact_seconds, 0.001), 0.0, 1.0),
		PACT_COLOR)


func _end_pact() -> void:
	# Back to neutral, whatever was active (absolute values, never divided).
	pact_kind = &""
	pact_left = 0.0
	if context == null:
		return
	var upgrades := _player_upgrades()
	if upgrades != null:
		upgrades.set_pact_damage_multiplier(1.0)
	if context.run_state != null:
		context.run_state.set_temporary_damage_reduction(0.0)
	if context.hud != null and is_instance_valid(context.hud):
		context.hud.update_status_line(PACT_OWNER, null)


func _on_result() -> void:
	offer_open = false
	_end_pact()


func _on_teardown() -> void:
	_closed = true
	offer_open = false
	if pact_kind != &"":
		_end_pact()


# ---------------------------------------------------------- presentation --

func _hint_detail() -> Variant:
	return LocText.msg("Trade {hp} HP for a {seconds} s pact.", {"hp": roundi(hp_cost), "seconds": roundi(pact_seconds)})


func _reveal_message() -> String:
	return LocText.mark("A Soul Altar has kindled. Follow its beam.")


func _expire_message() -> String:
	return LocText.mark("The Soul Altar's flame gutters out.")


func snapshot() -> Dictionary:
	var data := super.snapshot()
	data.merge({"offer_open": offer_open, "token": offer_token, "pact": pact_kind, "pact_left": pact_left,
		"offers": offers_opened, "bought": pacts_bought, "expired": pacts_expired, "leaves": leaves,
		"hp_refusals": hp_refusals, "rejections": choice_rejections})
	return data
