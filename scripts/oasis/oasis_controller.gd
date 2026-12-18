class_name OasisController
extends RunModal

# ---------------------------------------------------------------------------
# OasisController: owner of the OASIS modal (RunFlow.State.OASIS), the frozen
# three-card reward offer drawn from the oasis reward POOL, and the ONE
# temporary desert blessing slot of a run.
#
# OWNS
#   rewards    OasisRewardModel: availability, the weighted draw on the
#              reward stream, the FROZEN offer and the validated claim
#   blessings  BlessingState: the one blessing slot (time- or charge-based).
#              Its derived values are PUSHED to their consumers whenever the
#              slot changes (_apply_blessing_modifiers): Player walk/attack/
#              damage, RunState's accepted-hit immunity addition (Kept
#              Lantern), the shard ledger's collection bonus source; the run
#              loop asks infection_delta() (Steady Pulse) and the hit
#              pipeline calls on_hit_accepted() (Oasis Ward)
#   the oasis HUD rows, the oasis edge arrow and the claim counters
# USES (not owned) the OasisField node (placement, channel, visuals), the
# reward menu node, and three run controllers as narrow SERVICES of a claim:
#   shards     MutationShardController.deposit()      (Scavenge Supplies)
#   cures      CureController.place_oasis_cure()      (Cleansing Spring)
#   resonance  ResonanceGlandController.grant_reward_buff() (Resonant Water)
# Each service is also asked whether it CAN act (offer availability and the
# claim's re-check), so a card is never offered or claimed when its world
# effect could not happen.
#
# SEQUENCE
# The channel completes in the PHYSICS step, after cure pickups and before
# the contact poll -> the offer is drawn and frozen (PLAYING) -> OASIS
# disarms at once -> the modal opens deferred (RunModal) -> a valid claim
# applies ONE card, dries the oasis and emits `resolved`; the Arena continues
# to MUTATION/UPGRADE/PLAYING (a bonus level opens the normal upgrade choice
# there). Invalid, stale, duplicate or re-entrant clicks re-present the SAME
# offer and change nothing. A result preempts the modal and cancels the
# offer (cancel_for_result).
#
# BLESSING TIME
# advance_blessing() runs on PLAYING frames only (pause, every modal,
# travel, SECURED and RESULT freeze it); an invalid delta is refused for the
# whole step. Travel keeps this same slot; a new run starts empty.
#
# Area policy is data: AreaDefinition.oasis_allowed (set_area_presence).
# ---------------------------------------------------------------------------

signal infection_cleared
signal resolved
signal changed

const RESONANCE_SOUND := &"sand_step_ready"
const RESONANCE_PITCH := 0.8
# MEND WOUNDS feedback (player health): the existing oasis heal cue, raised so it is
# not mistaken for the infection cleanse.
const MEND_PITCH := 1.25
const HealthScale := preload("res://scripts/combat/health_scale.gd")

var run_state: RunState
var player: Node3D
var field: Node3D
var menu: Control
var hud: Control
var rewards: OasisRewardModel
var blessings: BlessingState
var shards: MutationShardController
var cures: CureController
var resonance: ResonanceGlandController

# Claimed cards by outcome and rejected/stale choices (diagnostics).
var heals: int = 0
var cures_stored: int = 0
var supplies: int = 0
var blessings_claimed: int = 0
var levels: int = 0
var resonance_grants: int = 0
var springs: int = 0
var offerings: int = 0
var claims: int = 0
# Player health: claimed Mend Wounds cards (diagnostic).
var mends: int = 0
var rejections: int = 0
var reentry_refused: int = 0
var ignored_deltas: int = 0
var ward_protections: int = 0
var ward_refused: int = 0
# See set_events_enabled().
var events_enabled := true

var _claiming := false
# OASIS WARD: the RunState.hits_taken value of the last hit the ward saw (or
# of the moment it was granted). Only a LATER accepted hit can consume a
# charge, so a replayed/stale callback of an older hit never does.
var _ward_hit_mark: int = 0


func setup(run_flow: RunFlow, state: RunState, actor: Node3D, oasis_field: Node3D, reward_menu: Control,
		run_hud: Control, reward_rules: OasisRewardRules, seed_value: int,
		shard_owner: MutationShardController = null, cure_owner: CureController = null,
		resonance_owner: ResonanceGlandController = null) -> void:
	flow = run_flow
	modal_state = RunFlow.State.OASIS
	run_state = state
	player = actor
	field = oasis_field
	menu = reward_menu
	hud = run_hud
	shards = shard_owner
	cures = cure_owner
	resonance = resonance_owner
	# The reward draw has its OWN stream derived from the oasis seed, so the
	# oasis appearance/placement sequence is independent of the reward draws
	# (and the Cure, gland and upgrade streams are never touched).
	rewards = OasisRewardModel.new(reward_rules, seed_value * 7919 + 13 if seed_value != 0 else 0)
	blessings = BlessingState.new()
	field.configure(player, seed_value)
	menu.reward_chosen.connect(choose)
	# A new Player starts neutral anyway; this makes the contract explicit.
	_apply_blessing_modifiers()


func can_reward() -> bool:
	# Every live run may drink: the pool always holds useful cards.
	return not run_state.expired


# --------------------------------------------------------------- per frame --

func advance_channel(delta: float) -> void:
	# Physics step, PLAYING only. A completed channel DRAWS and FREEZES the
	# offer and enters OASIS; the Arena re-checks the flow before the contact
	# poll, so a bite in this same step is postponed (never lost). Delta 0.0
	# (end of Sand Step protection) can never complete a channel.
	var event: StringName = field.advance_channel(delta, can_reward())
	if event != OasisModel.EVENT_CHANNEL_COMPLETE:
		return
	if not flow.can_enter(RunFlow.State.OASIS):
		# Defensive: only PLAYING reaches this point. Leave the oasis intact.
		field.resolve_reward(false)
		return
	rewards.create_offer(run_state, blessings, _live_context())
	if not rewards.has_offer():
		# Defensive (broken data, e.g. every weight 0): never open an empty,
		# unclosable choice. The oasis stays and nothing is consumed.
		rewards.cancel()
		field.resolve_reward(false)
		return
	flow.request(RunFlow.State.OASIS)


func advance_blessing(delta: float) -> void:
	# PLAYING frames only: menus freeze the blessing time. An invalid delta
	# is refused for the WHOLE step (no tick, no push, no toast).
	if not is_finite(delta) or delta < 0.0:
		ignored_deltas += 1
		return
	if blessings.advance(delta) == BlessingState.EVENT_EXPIRED:
		_apply_blessing_modifiers()
		hud.show_toast(LocText.msg("The desert blessing fades"))
		changed.emit()


func infection_delta(delta: float) -> float:
	# STEADY PULSE: the seconds the infected countdown loses in this valid
	# step, split exactly at the blessing's end (BlessingState). Asked BEFORE
	# advance_blessing() ticks the slot. Anything else returns `delta`.
	return blessings.infection_delta(delta)


func on_hit_accepted(result: StringName) -> bool:
	# OASIS WARD: called by the Arena's hit pipeline for every hit the combat
	# controller ACCEPTED, before any other reaction. Only a NON-FATAL outcome
	# of a NEW hit in PLAYING (damaged, cured, infected or worsened; the
	# damage-only hit is included, so the ward covers every accepted
	# non-fatal hit exactly once) consumes a charge and turns its immunity
	# into max(running, the ward's seconds) (it replaced the normal 2 s a
	# moment ago; never 2 + 4). A lethal or fatal hit stays final and
	# consumes nothing; immune contacts, dash/arrival protection and healing
	# never reach this. Returns true when a charge protected this hit.
	if result != RunState.HIT_DAMAGED and result != RunState.HIT_CURED and result != RunState.HIT_INFECTED \
			and result != RunState.HIT_WORSENED:
		return false
	var seconds := blessings.get_ward_immunity_seconds()
	if seconds <= 0.0:
		return false
	if flow == null or not flow.is_playing() or run_state.expired or run_state.hits_taken <= _ward_hit_mark:
		ward_refused += 1
		return false
	_ward_hit_mark = run_state.hits_taken
	run_state.extend_hit_immunity(seconds)
	ward_protections += 1
	if blessings.consume_ward_charge() == BlessingState.EVENT_WARD_SPENT:
		_apply_blessing_modifiers()
		hud.show_toast(LocText.msg("The Oasis Ward is spent"))
	changed.emit()
	return true


func advance_field(delta: float, elapsed: float) -> void:
	field.advance(delta, elapsed)


func interrupt_channel() -> void:
	field.interrupt()


func set_area_presence(allowed: bool) -> void:
	field.set_area_presence(allowed and events_enabled)


func set_events_enabled(enabled: bool) -> void:
	# RunModePolicy.optional_events, once by Arena._ready(). Disabled (Timed
	# Survival): the field is never present (no opportunity rolls, no site,
	# no debug spawn: OasisField.debug_spawn_now needs presence) and it stops
	# accepting (no channel can complete), so the OASIS modal can never open.
	# The blessing owner stays (no producer can grant one in that mode).
	events_enabled = enabled
	if not enabled:
		field.set_area_presence(false)
		field.shutdown()


# ----------------------------------------------------------------- modal --

func open_modal() -> void:
	GameAudio.play_sfx(&"oasis_reward_open")
	_present()


func hide_modal() -> void:
	menu.hide()


func cancel_for_result() -> void:
	# A result preempts an open (or queued) gift modal; the stale offer is
	# cancelled, so no late click can claim it, and the field stops.
	menu.hide()
	rewards.cancel()
	field.shutdown()


func shutdown() -> void:
	field.shutdown()


func choose(offer_token: int, option_id: StringName) -> void:
	# OasisRewardModel validates token/id/availability against the LIVE state
	# and applies the card; a rejection changes nothing and re-presents the
	# SAME offer. A re-entrant call (a listener of this claim clicking again)
	# is refused before any check.
	if _claiming:
		reentry_refused += 1
		rejections += 1
		return
	if not is_modal_active():
		rejections += 1
		return
	_claiming = true
	var result: Dictionary = rewards.claim(offer_token, option_id, run_state, blessings, _live_context(), _services())
	if not bool(result.get("ok", false)):
		_claiming = false
		rejections += 1
		if rewards.has_offer():
			menu.present(rewards.options, rewards.token)
		return
	# ONE card per oasis: it dries up only now, after a valid claim.
	field.resolve_reward(true)
	claims += 1
	_feedback(result)
	_claiming = false
	changed.emit()
	resolved.emit()


func _feedback(result: Dictionary) -> void:
	var outcome := StringName(result.get("outcome", &""))
	if outcome == OasisRewardModel.OUTCOME_HEALED:
		# Recovery through RunState.collect_cure(4 s): the identity choice
		# follows through the Arena's resume policy.
		heals += 1
		GameAudio.play_sfx(&"oasis_heal")
		hud.flash(&"cure")
		hud.show_toast(LocText.msg("The oasis cleansed the infection!"))
		infection_cleared.emit()
	elif outcome == OasisRewardModel.OUTCOME_STORED:
		cures_stored += 1
		GameAudio.play_sfx(&"oasis_heal")
		hud.show_toast(LocText.msg("The oasis filled a cure flask (+1 cure)"))
	elif outcome == OasisRewardModel.OUTCOME_SUPPLIES:
		supplies += 1
		# ui_confirm (UI group), not upgrade_choose: an upgrade modal may
		# follow and its jingle shares the upgrade group's throttle.
		GameAudio.play_sfx(&"ui_confirm")
		hud.show_toast(LocText.msg("Mutation Shards worth {xp} XP wait at the oasis",
			{"xp": int(result.get("xp", 0))}))
	elif outcome == OasisRewardModel.OUTCOME_LEVEL:
		levels += 1
		GameAudio.play_sfx(&"ui_confirm")
		hud.show_toast(LocText.msg("Fresh inspiration: +1 level"))
	elif outcome == OasisRewardModel.OUTCOME_RESONANCE:
		resonance_grants += 1
		GameAudio.play_sfx(RESONANCE_SOUND, RESONANCE_PITCH)
		hud.show_toast(LocText.msg("Resonance: Shards, usable Cures and Glands fly to you for {seconds}s",
			{"seconds": roundi(OasisRewardModel.RESONANCE_SECONDS)}))
	elif outcome == OasisRewardModel.OUTCOME_SPRING:
		springs += 1
		GameAudio.play_sfx(&"oasis_heal")
		if StringName(result.get("pickup", &"")) == OasisRewardModel.OUTCOME_HEALED:
			heals += 1
			hud.flash(&"cure")
			hud.show_toast(LocText.msg("The spring cleansed the infection. A Cure waits at the oasis."))
			infection_cleared.emit()
		else:
			hud.show_toast(LocText.msg("A Cure waits at the oasis."))
	elif outcome == OasisRewardModel.OUTCOME_OFFERING:
		offerings += 1
		levels += 1
		GameAudio.play_sfx(&"ui_confirm")
		hud.show_toast(LocText.msg("Offering accepted: +1 level"))
	elif outcome == OasisRewardModel.OUTCOME_MENDED:
		# Player health: an HP heal (never an infection heal: no infection_cleared,
		# no Cure cue); the warm heal flash, not the Cure flash.
		mends += 1
		GameAudio.play_sfx(&"oasis_heal", MEND_PITCH)
		hud.flash(&"heal")
		hud.show_toast(LocText.msg("The oasis mended your wounds (+{heal} health)",
			{"heal": HealthScale.display_amount(float(result.get("healed", 0.0)))}))
	elif outcome == OasisRewardModel.OUTCOME_BLESSING:
		blessings_claimed += 1
		_on_blessing_changed()
		GameAudio.play_sfx(&"blessing_gain")
		var blessing: BlessingDefinition = result.get("blessing", null)
		if blessing != null:
			hud.show_toast(LocText.msg("{blessing}: {effect}", {"blessing": LocText.msg(blessing.display_name),
				"effect": blessing.describe_effect_msg()}))


func apply_blessing(definition: BlessingDefinition) -> void:
	# Developer fixture entry: the real BlessingState rules, then the push.
	if blessings.apply(definition) != BlessingState.RESULT_REJECTED:
		_on_blessing_changed()
		changed.emit()


func grant_blessing(definition: BlessingDefinition) -> StringName:
	# Production entry for authored encounters (EncounterContext.grant_blessing):
	# the SAME BlessingState rules as an oasis blessing (one slot; the same id
	# refreshes, another replaces everything; time frozen by menus) and the
	# same push. No new inventory, stacking or permanent effect.
	var result := blessings.apply(definition)
	if result != BlessingState.RESULT_REJECTED:
		_on_blessing_changed()
		changed.emit()
	return result


func restore_blessing_snapshot(data: Dictionary, extra_pool: Array[BlessingDefinition] = []) -> bool:
	# Snapshot/debug entry: BlessingState validates every field first (a
	# malformed snapshot changes nothing), then the derived values are pushed
	# again so the consumers match the slot exactly (no ghost modifier).
	var pool: Array[BlessingDefinition] = rewards.rules.blessings.duplicate()
	pool.append_array(extra_pool)
	var ok := blessings.restore_snapshot(data, pool)
	if ok:
		_on_blessing_changed()
		changed.emit()
	return ok


func get_blessing_snapshot() -> Dictionary:
	return blessings.to_snapshot()


func _on_blessing_changed() -> void:
	# A grant/refresh/replace: push the new values and start the ward's hit
	# baseline now (only LATER accepted hits can consume its charges).
	_ward_hit_mark = run_state.hits_taken
	_apply_blessing_modifiers()


func _present() -> void:
	# create_offer() returns the pending offer if it exists, so a redraw can
	# never reroll it or consume a random number.
	rewards.create_offer(run_state, blessings, _live_context())
	menu.present(rewards.options, rewards.token)


func _live_context() -> Dictionary:
	# Live facts for availability, previews and the claim's re-check. Every
	# "before" number is UNBLESSED, so a running blessing never compounds.
	var stats: WeaponStats = player.get_unblessed_stats()
	return {
		"interval": stats.interval,
		"interval_floor": player.get_attack_interval_floor(),
		# Permanent base (character x skill tree, Player.get_base_walk_speed).
		"walk_speed": player.get_base_walk_speed() * run_state.mutations.multiplier(&"move_multiplier"),
		# The shown direct per-hit damage (an unconditional trait included).
		"damage": stats.shown_damage(),
		"hit_immunity": run_state.get_unblessed_hit_immunity(),
		"site": field.get_site_position(),
		"can_deposit": shards != null and shards.can_deposit(),
		"ground_cure_room": cures != null and cures.can_place_oasis_cure(),
		"resonance_ready": resonance != null and resonance.can_grant_reward_buff(),
		"resonance_remaining": resonance.remaining_seconds() if resonance != null else 0.0,
	}


func _services() -> Dictionary:
	return {
		"deposit_shards": _deposit_shards,
		"place_cure": _place_cure,
		"grant_resonance": _grant_resonance,
	}


func _deposit_shards(xp: int, site: Vector3) -> int:
	return shards.deposit(site, xp) if shards != null else 0


func _place_cure(site: Vector3) -> bool:
	return cures != null and cures.place_oasis_cure(site) != null


func _grant_resonance() -> bool:
	return resonance != null and resonance.grant_reward_buff()


func _apply_blessing_modifiers() -> void:
	# Push the CURRENT derived values (neutral when no blessing is active).
	player.set_blessing_modifiers(blessings.get_move_multiplier(), blessings.get_attack_rate_multiplier(),
		blessings.get_damage_multiplier())
	# Kept Lantern: the accepted-hit immunity addition RunState composes once.
	run_state.set_blessing_hit_immunity_add(blessings.get_hit_immunity_add())
	if shards != null:
		shards.set_xp_bonus_source(MutationShardController.OASIS_BONUS_SOURCE, blessings.get_shard_xp_bonus_percent())


# ---------------------------------------------------------- presentation --

func refresh_hud() -> void:
	if field.model != null:
		hud.update_oasis(field.is_active(), field.get_distance_to_player(), field.get_channel_ratio(),
			field.is_player_inside(), can_reward(), field.get_lifetime_remaining(),
			run_state.cures, run_state.get_capacity())
	hud.update_blessing(blessings.describe_active(), blessings.get_ratio())


func update_locator(camera: Camera3D) -> void:
	var point: Variant = field.get_site_position() if camera.is_inside_tree() else null
	if point is Vector3:
		hud.update_oasis_locator(true, camera.unproject_position(point + Vector3.UP),
			field.get_distance_to_player())
	else:
		hud.update_oasis_locator(false, Vector2.ZERO, -1.0)


func get_use_count() -> int:
	# Every claimed oasis card.
	return claims


func snapshot() -> Dictionary:
	return {"heals": heals, "stored": cures_stored, "supplies": supplies, "levels": levels,
		"resonance": resonance_grants, "springs": springs, "offerings": offerings,
		"blessings": blessings_claimed, "claims": claims, "rejections": rejections,
		"reentry_refused": reentry_refused, "ignored_deltas": ignored_deltas,
		"ward_protections": ward_protections, "ward_refused": ward_refused,
		"state": field.model.state if field.model != null else -1,
		"blessing": blessings.to_snapshot(), "blessing_remaining": blessings.remaining,
		"blessing_charges": blessings.charges, "offer": rewards.snapshot()}
