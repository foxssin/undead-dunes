class_name MutationController
extends RunModal

# ---------------------------------------------------------------------------
# MutationController: owner of the MUTATION modal (RunFlow.State.MUTATION) of
# the mutation pool. RunState.mutations (MutationState) owns ownership,
# milestones and the frozen offers; this controller owns the menu, supplies
# the LIVE usefulness rule and previews, and validates every submission at
# commit time (token + ID + usefulness, all again).
#
# WHEN the modal opens is decided by the Arena's single resume policy
# (Arena._try_open_mutation): a pending choice wins over queued level-ups,
# and a same-frame Survival victory still wins over the choice.
#
# OFFER IDENTITY
# The menu receives the frozen offer's PER-OFFER token (MutationState
# offer_token(); the hardcoded token 1 of the single-choice design is gone).
# A stale/duplicate submission (an older token, an ID outside THIS offer,
# even an ID that was also in an earlier offer) is rejected, counted and the
# SAME offer is re-presented: never a reroll, never another milestone.
# Redraws (locale, resize, focus) re-render the same options without a new
# present(), so the 350 ms arming/release gate is never bypassed.
#
# SIGNALS
#   resolved  a valid choice was applied; the Arena resumes (level-up/PLAYING)
#   changed   ownership changed (HUD; the Arena re-applies Shard bonuses)
# ---------------------------------------------------------------------------

signal resolved
signal changed

const MENU_SCRIPT := preload("res://scripts/ui/menus/mutation_menu.gd")

var player: Node3D
var run_state: RunState
var menu: Control
var rejections: int = 0
var accepted: int = 0
var declined: int = 0
# Optional func() -> int: the run's TOTAL collected-Shard XP bonus percent
# (Arena: MutationShardController.get_xp_bonus_percent), for the preview of
# Crystal Veins on top of a running Oasis XP perk. Read-only.
var total_shard_bonus: Callable


func setup(run_flow: RunFlow, actor: Node3D, state: RunState, ui_parent: Node, seed_value: int = 0) -> void:
	flow = run_flow
	modal_state = RunFlow.State.MUTATION
	player = actor
	run_state = state
	run_state.mutations.configure_seed(seed_value)
	menu = MENU_SCRIPT.new()
	menu.name = "MutationMenu"
	ui_parent.add_child(menu)
	menu.reward_chosen.connect(choose)


func has_pending_choice() -> bool:
	# Freezes the next due milestone's offer (pure, own RNG) the first time
	# it is asked; a milestone without a useful candidate resolves silently
	# (no blank modal, no soft lock).
	if run_state.expired:
		return false
	return run_state.mutations.prepare_offer(is_useful)


func get_offer_token() -> int:
	return run_state.mutations.offer_token()


func open_modal() -> void:
	GameAudio.stop_gameplay_sfx()
	GameAudio.play_sfx(&"upgrade_unlock")
	_present()


func hide_modal() -> void:
	menu.hide()


func choose(token: int, id: StringName) -> void:
	# Revalidate everything at commit time; a rejected submission keeps the
	# pending offer unchanged (no automatic reroll) and unlocks the same cards.
	# (A late click after a result finds the modal inactive and does nothing.)
	if not is_modal_active():
		return
	if not run_state.mutations.commit(token, id, is_useful):
		rejections += 1
		_present()
		return
	GameAudio.play_sfx(&"upgrade_choose")
	if id == MutationState.DECLINE:
		declined += 1
	else:
		# The stats were already rebuilt by MutationState.modifiers_changed
		# (UpgradeState); the Arena re-applies the Shard bonus and the HUD.
		accepted += 1
		changed.emit()
	resolved.emit()


func is_useful(id: StringName) -> bool:
	# USEFULNESS (MutationState header): a card whose ONLY benefit is attack
	# RATE must really shorten the UNBLESSED, floored interval in at least one
	# infection condition with the owned set; a temporary Oasis blessing never
	# hides a permanent gain. Every other real benefit is always meaningful.
	return MutationState.is_useful_with(id, run_state.mutations.get_owned(), _stats_for)


func _present() -> void:
	var mutations := run_state.mutations
	menu.heading_source = mutations.heading()
	menu.info_source = mutations.info()
	menu.present(mutations.options(presentation_context()), mutations.offer_token())


func refresh_previews() -> bool:
	# Re-render the SAME frozen offer with fresh live values (e.g. after a
	# blessing ended or was replaced): no present(), no re-arming, no new
	# token, no draw, no RNG. Returns false when no mutation modal is shown.
	if not is_modal_active() or not run_state.mutations.has_offer() or not menu.visible:
		return false
	menu.call("update_options", run_state.mutations.options(presentation_context()))
	return true


func presentation_context() -> Dictionary:
	# Live, read-only values for the cards' combined before/after lines (see
	# MutationState.options, TRUTHFUL PREVIEWS). The shown values are the
	# ACTUAL current ones of each hypothetical set, composed by the same code
	# gameplay uses: UpgradeState.build_stats_with_mutations(..., true) adds
	# an active Desert Hunter exactly like the live rebuild, Player.
	# get_attack_interval() applies an active rate blessing with the floor, and
	# Player.walk_speed_for() applies Swift Sands and the Soul Harvest walking
	# cap. The UNBLESSED builder stays for the durable usefulness rule and the
	# explicitly labelled "after the temporary bonuses end" comparison.
	# Nothing here grants, arms, draws or changes any state.
	var talisman := 0
	if total_shard_bonus.is_valid():
		talisman = maxi(0, int(total_shard_bonus.call()) - run_state.mutations.shard_xp_percent())
	return {
		"stats_for": _stats_for,
		"current_stats_for": _current_stats_for,
		"current_interval_for": _current_interval_for,
		"walk_for": _current_walk_for,
		# Permanent base walking speed (character x skill tree).
		"walk_speed": float(player.get_base_walk_speed()),
		"next_infection_base": run_state.base_episode_duration(run_state.infection_episode + 1),
		"minimum_infection": run_state.rules.minimum_infection_seconds,
		"base_hit_penalty": run_state.rules.extra_hit_penalty_seconds,
		"base_immunity": run_state.rules.hit_immunity_seconds,
		"shard_bonus_other": talisman,
		"useful": is_useful,
	}


func _stats_for(ids: Array, condition: bool) -> WeaponStats:
	# UNBLESSED hypothetical build (durable usefulness, permanent comparison).
	return player.upgrades.build_stats_with_mutations(ids, condition)


func _current_stats_for(ids: Array, condition: bool) -> WeaponStats:
	# The same hypothetical build WITH the active Desert Hunter factor, i.e.
	# exactly what the live rebuild would give for that set and condition.
	return player.upgrades.build_stats_with_mutations(ids, condition, true)


func _current_interval_for(stats: WeaponStats) -> float:
	# The cooldown an attack would start with these stats right now (active
	# rate blessing, weapon floor): the live Player formula.
	return float(player.get_attack_interval(stats))


func _current_walk_for(mutation_move: float) -> float:
	# Current walking speed with that mutation walking factor (Swift Sands,
	# Soul Harvest under its cap): the live Player composition.
	return float(player.walk_speed_for(mutation_move))
