class_name DiscoveryController
extends RunModal

# ---------------------------------------------------------------------------
# DiscoveryController: owner of the DISCOVERY modal (RunFlow.State.DISCOVERY)
# and of the live Insight quest stations of one run.
#
# OWNS
#   field  InsightDiscoveryField (child node): surface-only station visuals,
#          bounded heading/placement probes and progress sampling; never
#          reward claims
#   model  InsightDiscoveryModel: the ONE pending offer token; validates
#          token, proximity, area, rank, identity, terminal state and ledger
#          capacity before completing anything (RunState.insight is the
#          ledger; RunState.insight.quest the quest state)
#   menu   the discovery card view (created here, added to GameUI)
#   the deliberate `interact` input and the QUEST REWARD PAYOUT
# DELEGATES the optional boss summon to OptionalBossController and every
# run-level blocker to the Arena-provided callables, so this module names no
# boss, trial or area.
#
# INSIGHT RANK (Insight quest): never follows a weapon/upgrade stat. The
# rank lives in RunState.insight and rises only through InsightState
# .grant_rank (qualifying chest choice, Oasis card). on_upgrade_applied() is
# kept as a harmless hook for older callers.
#
# FLOW
#   interact (PLAYING, not blocked, not typing) -> model.create_offer() ->
#   DISCOVERY (disarm, interrupt the oasis/portal channels) -> deferred open
#   (RunModal) -> choose(): Leave consumes nothing; Accept completes the
#   quest station once (its Shard reward is frozen and RESERVED by the
#   quest) or starts the voluntary summon. Then `resolved`; the Arena's
#   single resume policy continues with MUTATION/UPGRADE/PLAYING.
#   A same-frame result cancels the pending offer (cancel_for_result).
#
# QUEST REWARD PAYOUT (exact once)
#   pay_owed_rewards(): every reward the quest RESERVED but has not paid is
#   deposited as ONE collectible Mutation Shard bundle at its station
#   (MutationShardController.deposit: the same ledger, merging, carry,
#   finale sweep, Resonance pull and collection bonuses as any kill drop;
#   never a direct XP grant). The quest marks it paid only with the shard
#   record id, so a refused deposit (closed ledger after a result) stays owed
#   and is retried on later PLAYING surface frames, never duplicated.
#
# INSIGHT TIMING (InsightQuestState TIMING)
#   advance() is the only clock: on each frame the Arena runs it (PLAYING),
#   while the current area is the quest area and the run is not over, it
#   ticks the quest's timers with the run-level interaction blocker (boss
#   event, trial) BEFORE the field's placement step, so a station accepted
#   on this frame may be placed on this frame. Pause, menus, travel and
#   other areas never reach it. The timers' RNG streams are seeded from the
#   field's area seed (no extra draw from any other stream).
# ---------------------------------------------------------------------------

signal resolved
signal changed

const MENU_SCRIPT := preload("res://scripts/ui/menus/insight_discovery_menu.gd")
const DEFAULT_RULES := preload("res://data/insight/insight_quest_rules.tres")

var run_state: RunState
var player: Node3D
var areas: AreaController
var hud: Control
var optional_boss: OptionalBossController
var field: InsightDiscoveryField
var model := InsightDiscoveryModel.new()
var menu: Control
# The run's collectible XP owner (Arena): quest rewards are Shard deposits.
var shards: MutationShardController
# func() -> String: why interactions are blocked right now ("" = allowed).
var interaction_blocker: Callable
# func() -> bool: decides a due Survival victory (it may END the run).
var victory_check: Callable
# Channels interrupted on entry, so closing the menu never activates an oasis
# or portal under the player by accident.
var channel_interrupts: Array[Callable] = []
# Only an authorized debug fixture enables debug_visit().
var debug_enabled := false
# RunModePolicy.optional_events (set once by the Arena). False (Timed
# Survival): no Insight station is ever built, hinted or interacted with,
# even if a debug edit raised the Insight rank; the optional summon therefore
# cannot be reached either.
var events_enabled := true

# Diagnostics: quest rewards deposited / deposit attempts refused.
var rewards_paid: int = 0
var deposit_refusals: int = 0


func setup(run_flow: RunFlow, state: RunState, actor: Node3D, area_controller: AreaController,
		run_hud: Control, boss_controller: OptionalBossController, ui_parent: Node, seed_value: int,
		blocker: Callable, survival_check: Callable) -> void:
	flow = run_flow
	modal_state = RunFlow.State.DISCOVERY
	run_state = state
	player = actor
	areas = area_controller
	hud = run_hud
	optional_boss = boss_controller
	interaction_blocker = blocker
	victory_check = survival_check
	run_state.insight.quest.configure(DEFAULT_RULES)
	field = InsightDiscoveryField.new()
	field.name = "InsightDiscoveries"
	add_child(field)
	field.configure(run_state, player, seed_value)
	run_state.insight.quest.configure_timing_seed(field.seed_value)
	field.notice.connect(_on_notice)
	menu = MENU_SCRIPT.new()
	menu.name = "InsightDiscoveryMenu"
	ui_parent.add_child(menu)
	menu.reward_chosen.connect(choose)


func configure_quest(rules: InsightQuestRules) -> void:
	# Arena export (data/insight/insight_quest_rules.tres by default). The
	# quest works on a sanitized copy; call before the first frame.
	run_state.insight.quest.configure(rules if rules != null else DEFAULT_RULES)


func add_channel_interrupt(interrupt: Callable) -> void:
	channel_interrupts.append(interrupt)


func set_area_context(area_id: StringName, bounds: Rect2) -> void:
	field.set_area_context(area_id, bounds)


func advance(delta: float = 0.0) -> void:
	# Every PLAYING frame, after the HUD refresh (site hints follow blockers).
	if not events_enabled:
		return
	var reason := _block_reason()
	field.block_hint = reason
	if field.is_quest_area() and not run_state.expired:
		run_state.insight.quest.advance_timing(delta, run_state.insight.get_rank(), reason)
	field.advance(delta)
	pay_owed_rewards()


func objective() -> Variant:
	# The HUD's short quest line (LocText descriptor) or null.
	if not events_enabled or run_state.expired:
		return null
	return field.objective()


func on_upgrade_applied(_upgrade_id: StringName) -> void:
	# Kept for older callers. The Insight rank no longer follows an upgrade
	# stat (see INSIGHT RANK); nothing to sync.
	pass


func sync_rank() -> void:
	# Kept for older callers: a no-op (the Insight rank lives in InsightState).
	pass


# ------------------------------------------------------------------ payout --

func pay_owed_rewards() -> int:
	# See QUEST REWARD PAYOUT. Bounded: at most the three quest rewards.
	if shards == null or run_state.expired or not field.is_quest_area():
		return 0
	var quest := run_state.insight.quest
	var paid := 0
	for id in quest.owed_rewards():
		var entry := quest.get_reward(id)
		var point: Vector3 = entry.get("point", player.global_position)
		var record := shards.deposit(point, int(entry.get("xp", 0)))
		if record <= 0:
			deposit_refusals += 1
			continue
		if quest.mark_paid(id, record):
			paid += 1
			rewards_paid += 1
	if paid > 0:
		changed.emit()
	return paid


# ------------------------------------------------------------ interaction --

func _unhandled_input(event: InputEvent) -> void:
	# The `interact` action (E, pad A by default; rebindable) is deliberate,
	# never automatic on contact. GUI controls receive the event first;
	# echoes and a button still held from closing a modal cannot reopen one.
	if event.is_echo() or not event.is_action_pressed(&"interact"):
		return
	if GameInput.is_suppressed(&"interact"):
		return
	if try_interaction():
		get_viewport().set_input_as_handled()


func try_interaction(id: StringName = &"", from_debug: bool = false) -> bool:
	if not events_enabled or not flow.is_playing() or run_state.expired:
		return false
	if from_debug and not debug_enabled:
		return false
	if not from_debug and (player.debug_pointer_blocked or player.debug_typing \
			or get_viewport().gui_get_focus_owner() != null):
		return false
	if victory_check.is_valid() and bool(victory_check.call()):
		return false
	field.ensure_sites()
	var selected := id if id != &"" else field.nearest()
	if selected == &"":
		return false
	var reason := _block_reason()
	if not reason.is_empty():
		hud.show_toast(LocText.msg(reason))
		return false
	var point: Variant = field.get_point(selected)
	if not (point is Vector3):
		return false
	if not model.create_offer(InsightDiscoveryField.get_definition(selected),
			areas.get_current_id(), point, run_state, player.global_position):
		return false
	return flow.request(RunFlow.State.DISCOVERY)


func debug_visit(id: StringName) -> bool:
	# Explicit fixture-only convenience: move to an EXISTING available
	# station, then use the real proximity/offer/claim pipeline. Never fakes a
	# claim. The teleport is a discontinuity: it adds no trail progress.
	if not events_enabled or not debug_enabled or not flow.is_playing() or not _block_reason().is_empty():
		return false
	field.ensure_sites()
	var point: Variant = field.get_point(id)
	if not (point is Vector3):
		return false
	player.cancel_transient_actions()
	player.global_position = point + Vector3(0, 0, 1.4)
	field.mark_discontinuity()
	return try_interaction(id, true)


func debug_arrive_segment() -> bool:
	# Fixture-only: skip the physical walk of the CURRENT frozen segment
	# (InsightQuestState.debug_arrive). The station still needs its rank,
	# placement and real claim; rewards are paid by the real pipeline.
	if not debug_enabled:
		return false
	return run_state.insight.quest.debug_arrive()


func _block_reason() -> String:
	return String(interaction_blocker.call()) if interaction_blocker.is_valid() else ""


func _on_notice(message: Dictionary) -> void:
	if flow.is_playing():
		hud.show_toast(message)


# ----------------------------------------------------------------- modal --

func enter_modal(previous: int) -> void:
	for interrupt in channel_interrupts:
		interrupt.call()
	super.enter_modal(previous)


func open_modal() -> void:
	GameAudio.stop_gameplay_sfx()
	GameAudio.play_sfx(&"insight_open")
	_present()


func hide_modal() -> void:
	menu.hide()


func cancel_for_result() -> void:
	menu.hide()
	model.cancel()


func _present() -> void:
	# A summon offer also shows the live block reason (if any) on its
	# disabled Summon card. Other discoveries pass an empty permission.
	var permission := optional_boss.summon_block_reason() if model.is_summon() else ""
	menu.present_discovery(model, run_state, areas.get_current_id(), player.global_position, permission)


func choose(token: int, kind: StringName) -> void:
	if not is_modal_active():
		return
	# The summon permission is computed in this SAME call, right before the
	# model's ledger write, and handed to the director without a frame between.
	var summon := model.is_summon()
	var permission := optional_boss.summon_block_reason() if summon else ""
	var result := model.claim(token, kind, run_state, areas.get_current_id(),
		player.global_position, permission)
	if not bool(result.get("ok", false)):
		if summon and kind == InsightDiscoveryModel.ACCEPT:
			optional_boss.record_refused_summon()
		if bool(result.get("consumed", false)):
			# Defensive (unreachable: every check runs in the same call before
			# the ledger write). Close the modal instead of showing a dead offer.
			if summon:
				hud.show_toast(LocText.msg("The reflection shattered."))
			_resolve()
			return
		# Redraw the same frozen token/reward; Leave always remains available.
		_present()
		return
	if bool(result.get("left", false)):
		GameAudio.play_sfx(&"ui_back")
	elif bool(result.get("summon", false)):
		optional_boss.begin(result.get("point", player.global_position), StringName(result.get("id", &"")))
	else:
		GameAudio.play_sfx(&"insight_claim")
		# The reserved Shard bundle appears at once (exactly once).
		pay_owed_rewards()
		_toast_completion(StringName(result.get("station", &"")), int(result.get("xp", 0)))
	_resolve()


func _toast_completion(station: StringName, xp: int) -> void:
	if station == InsightQuestState.STATION_TRACE_3:
		hud.show_toast(LocText.msg("Lost Tracks complete: Shards worth {xp} XP lie at the tracks",
			{"xp": LocText.number(xp, 0, 0)}))
	elif station == InsightQuestState.STATION_CACHE:
		hud.show_toast(LocText.msg("Memory recovered: Shards worth {xp} XP lie at the cache",
			{"xp": LocText.number(xp, 0, 0)}))
	elif station == InsightQuestState.STATION_SHRINE:
		hud.show_toast(LocText.msg("The echo answers: Shards worth {xp} XP. The Mirrored Oasis is revealed.",
			{"xp": LocText.number(xp, 0, 0)}))
	else:
		hud.show_toast(LocText.msg("The tracks lead on. Follow the direction they point."))


func _resolve() -> void:
	changed.emit()
	resolved.emit()


func snapshot() -> Dictionary:
	return {"sites": field.snapshot(), "offer": model.pending.duplicate(),
		"quest": run_state.insight.quest.snapshot(), "rewards_paid": rewards_paid,
		"deposit_refusals": deposit_refusals}
