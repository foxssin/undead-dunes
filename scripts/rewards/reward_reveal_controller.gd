class_name RewardRevealController
extends RunModal

# ---------------------------------------------------------------------------
# RewardRevealController: owner of the REVEAL modal (RunFlow.State.REVEAL,
# appended = 11) of one Arena (Reward Presentation). It PRESENTS outcomes
# that already happened; it never grants, pays, saves or equips anything.
#
# WHAT IT OWNS
#   queue   RewardPresentationQueue (bounded; run-local chest summaries of
#           this Arena's epoch + permanent unlock notices; see its header)
#   view    RewardRevealView (one node under GameUI)
#   the timeline (modal-owned seconds), the cue schedule and the input
#   semantics (Skip / Continue)
#
# CHEST TRANSACTION (atomic; see RewardChestController OPENING ORDER)
#   1. the chest controller takes the payout out of RewardChestModel
#      (begin_open: THE ledger, exactly once)
#   2. it calls reserve_chest(id) BEFORE any effect: a pending summary is
#      queued and the flow enters REVEAL synchronously, so a healing Cure
#      cannot open MUTATION mid-transaction (Arena.notify_infection_cleared
#      only opens it from PLAYING/SECURED) and the level-up request stays
#      queued (Arena.check_level_up only opens from PLAYING/SECURED)
#   3. it pays slot / levels / Cures / blessing and emits `opened` with the
#      ACTUAL outcome -> on_chest_opened() completes the pending summary
#   4. the deferred RunModal opening pauses the tree and shows the summary;
#      Continue -> `resolved` -> Arena._resume_after_modal: further reveals,
#      then the pending mutation, then queued level-ups, else PLAYING /
#      SECURED. No combat frame runs in between.
#   If reserve_chest() refuses (queue bound, flow), the chest controller
#   keeps its old compact toast path: nothing is lost or paid twice.
#
# PERMANENT NOTICES
#   GameProgress (the only grant owner) offers a notice through the
#   presenter registered here (offer_notice) only for grants of THIS Arena's
#   own live ProgressRun, AFTER the grant was recorded and its save queued.
#   Refused (RESULT, closed, overflow) -> GameProgress announces the compact
#   banner itself. Unshown notices at RESULT or scene exit are handed back
#   (GameProgress.release_notices -> banner). Shown ones mark their banner
#   ids as announced (no duplicate legacy banner for the same notice).
#
# INPUT POLICY (RewardRevealView ARMING)
#   Confirm (button / Enter / Space / pad A / a fresh E press)
#     while revealing  -> Skip: completes the VISUAL reveal only; no queued
#                         cue is played afterwards (no backlog); re-arms, so
#                         a fresh press after release is needed to Continue
#     revealed         -> Continue (exactly once per entry)
#   Cancel (Escape / pad B / Start)
#     while revealing  -> Skip (as above)
#     revealed         -> ignored (no pause, no exit; nothing is lost)
#
# TIMELINE: advanced only in _process while this modal owns the flow and the
# view is visible (Always mode under the paused tree); a hitch is clamped to
# MAX_STEP. Resize / locale re-render the same entry without restarting it.
# ---------------------------------------------------------------------------

signal resolved

const Queue := preload("res://scripts/rewards/reward_presentation_queue.gd")
const Model := preload("res://scripts/rewards/reward_presentation_model.gd")

const MAX_STEP := 0.1
const MAX_PAYOUT_KEYS := 64

static var _epoch_counter: int = 0

var queue: Queue
var view: RewardRevealView
var progress_run: ProgressRun
# func() -> StringName (Model.NEXT_*): what follows the reveals (Arena).
var next_step_provider: Callable
# func(id: StringName) -> bool: the cue sink (GameAudio.play_sfx).
var play_cue: Callable
var current: Dictionary = {}
var current_view: Dictionary = {}
var elapsed: float = 0.0
var reveal_total: float = 0.0

var _cue_plan: Array[Dictionary] = []
var _cue_index: int = 0
var _closed := false
var _pending_key := ""
var _payout_counts: Dictionary = {}
var _presenter_token: int = -1

# Diagnostics (validation and the debug inspector; never read by gameplay).
var chests_presented: int = 0
var notices_presented: int = 0
var chest_reservations: int = 0
var chest_refusals: int = 0
var notices_offered: int = 0
var notices_refused: int = 0
var skips: int = 0
var continues: int = 0
var cancel_ignored: int = 0
var cues_played: int = 0
var cues_refused: int = 0
var cues_skipped: int = 0
var notices_released: int = 0
var run_entries_discarded: int = 0
var last_entry: Dictionary = {}
var last_text: String = ""


func setup(run_flow: RunFlow, run_progress: ProgressRun, ui_parent: Node, next_step: Callable,
		cue_sink: Callable) -> void:
	flow = run_flow
	modal_state = RunFlow.State.REVEAL
	progress_run = run_progress
	next_step_provider = next_step
	play_cue = cue_sink
	process_mode = Node.PROCESS_MODE_ALWAYS
	_epoch_counter += 1
	queue = Queue.new(_epoch_counter)
	view = RewardRevealView.new()
	ui_parent.add_child(view)
	view.primary_pressed.connect(_on_primary)
	view.cancel_pressed.connect(_on_cancel)
	_presenter_token = GameProgress.register_notice_presenter(offer_notice, progress_run)


func _exit_tree() -> void:
	# Scene exit (Restart, Title, scene replacement): no run summary survives;
	# unshown permanent notices fall back to the compact banner; the
	# presenter registration and every texture reference are released.
	_shutdown()
	GameProgress.unregister_notice_presenter(_presenter_token)
	_presenter_token = -1


# ---------------------------------------------------------------- chests --

func reserve_chest(chest_id: int) -> bool:
	# See CHEST TRANSACTION step 2. True = REVEAL was entered and the chest
	# controller must not show its own toast/claim chime.
	if _closed or flow == null or queue == null or not flow.can_enter(RunFlow.State.REVEAL) or not _pending_key.is_empty():
		chest_refusals += 1
		return false
	var index := int(_payout_counts.get(chest_id, 0)) + 1
	var entry := Model.chest_entry(chest_id, queue.epoch, index)
	if queue.offer(entry) != Queue.OFFER_ACCEPTED:
		chest_refusals += 1
		return false
	if _payout_counts.size() < MAX_PAYOUT_KEYS or _payout_counts.has(chest_id):
		_payout_counts[chest_id] = index
	_pending_key = String(entry.key)
	if not flow.request(RunFlow.State.REVEAL):
		queue.cancel(_pending_key)
		_pending_key = ""
		chest_refusals += 1
		return false
	chest_reservations += 1
	return true


func on_chest_opened(chest_id: int, outcome: Dictionary) -> void:
	# CHEST TRANSACTION step 3 (RewardChestController.opened). Only the chest
	# this controller reserved; a legacy (unreserved) opening is ignored.
	if _pending_key.is_empty() or int(outcome.get("id", chest_id)) != chest_id:
		return
	var key := _pending_key
	if not key.begins_with("chest:%d:%d:" % [queue.epoch, chest_id]):
		return
	_pending_key = ""
	queue.complete(key, {"outcome": outcome.duplicate(true)})


# ---------------------------------------------------------------- notices --

func offer_notice(notice: Dictionary) -> bool:
	# The GameProgress presenter (see PERMANENT NOTICES).
	notices_offered += 1
	if _closed or flow == null or queue == null:
		notices_refused += 1
		return false
	var state := int(flow.state)
	if state == RunFlow.State.RESULT or state == RunFlow.State.TRANSITION:
		notices_refused += 1
		return false
	if queue.offer(notice) != Queue.OFFER_ACCEPTED:
		notices_refused += 1
		return false
	_refresh_continue()
	return true


func has_pending() -> bool:
	# A ready entry waits (not the one on screen).
	return not _closed and queue != null and queue.has_ready()


# ------------------------------------------------------------------ modal --

func open_modal() -> void:
	# RunModal deferred opening (tree paused, cursor, duck). A programmatic
	# resolve may already have presented the entry in this frame.
	if not current.is_empty():
		if not view.visible:
			view.show()
		return
	present_next()


func present_next() -> void:
	# Show the next ready entry, or resolve when nothing is left (the Arena
	# then applies its single resume policy).
	current = {}
	current_view = {}
	queue.drop_head_if_pending()
	var entry: Dictionary = queue.pop_current()
	if entry.is_empty():
		view.close()
		resolved.emit()
		return
	current = entry
	last_entry = entry
	elapsed = 0.0
	current_view = Model.view_for(entry, _next_step())
	var kind := StringName(entry.get("kind", &""))
	var card_count := (current_view.get("cards", []) as Array).size()
	reveal_total = Model.reveal_seconds(kind, card_count)
	_cue_plan = Model.cue_plan(kind, card_count)
	_cue_index = 0
	_suppress_banner(true)
	view.present(current_view)
	last_text = view.rendered_text()
	if kind == Queue.KIND_CHEST:
		chests_presented += 1
	else:
		notices_presented += 1
		GameProgress.mark_notice_shown(entry)
	_play_due_cues()


func _suppress_banner(suppressed: bool) -> void:
	if GameProgress.banner != null:
		GameProgress.banner.set_presentation_suppressed(get_instance_id(), suppressed)


func hide_modal() -> void:
	# Another state took the flow (Arena._hide_modals). The entry on screen
	# was already shown; waiting entries stay queued.
	_suppress_banner(false)
	current = {}
	current_view = {}
	if view != null:
		view.close()


func cancel_for_result() -> void:
	# RESULT is terminal: run summaries are discarded, waiting permanent
	# notices fall back to the banner, nothing is accepted any more.
	_shutdown()


func resolve_current() -> bool:
	# Programmatic Continue (validation and debug fixtures; the same path as
	# the button without the input gate). Never grants anything.
	if _closed or not is_modal_active():
		return false
	if current.is_empty():
		present_next()
		if current.is_empty():
			return true
	if view.revealing:
		_complete_reveal(true)
	_continue()
	return true


func skip_reveal() -> bool:
	# Programmatic Skip (validation): completes only the visual reveal.
	if current.is_empty() or not view.revealing:
		return false
	_complete_reveal(true)
	return true


func is_revealing() -> bool:
	return not current.is_empty() and view != null and view.revealing


func snapshot() -> Dictionary:
	var data := queue.snapshot() if queue != null else {}
	data["current"] = String(current.get("key", ""))
	data["revealing"] = is_revealing()
	data["elapsed"] = elapsed
	data["reveal_total"] = reveal_total
	data["chests_presented"] = chests_presented
	data["notices_presented"] = notices_presented
	data["chest_reservations"] = chest_reservations
	data["chest_refusals"] = chest_refusals
	data["notices_offered"] = notices_offered
	data["notices_refused"] = notices_refused
	data["skips"] = skips
	data["continues"] = continues
	data["cancel_ignored"] = cancel_ignored
	data["cues_played"] = cues_played
	data["cues_refused"] = cues_refused
	data["cues_skipped"] = cues_skipped
	data["notices_released"] = notices_released
	data["run_entries_discarded"] = run_entries_discarded
	data["closed"] = _closed
	return data


# --------------------------------------------------------------- timeline --

func _process(delta: float) -> void:
	if _closed or current.is_empty() or view == null or not view.visible or not is_modal_active():
		return
	if not is_finite(delta) or delta < 0.0:
		return
	elapsed += minf(delta, MAX_STEP)
	if view.revealing:
		_play_due_cues()
		if elapsed >= reveal_total:
			_complete_reveal(false)
	view.apply_time(elapsed)


func _play_due_cues() -> void:
	while _cue_index < _cue_plan.size() and float(_cue_plan[_cue_index].get("at", 0.0)) <= elapsed + 0.0001:
		var id := StringName(_cue_plan[_cue_index].get("id", &""))
		_cue_index += 1
		if play_cue.is_valid() and bool(play_cue.call(id)):
			cues_played += 1
		else:
			cues_refused += 1


func _complete_reveal(skipped: bool) -> void:
	if not view.revealing:
		return
	if skipped:
		skips += 1
		# No backlog: cues that were not due yet are dropped, never replayed.
		cues_skipped += _cue_plan.size() - _cue_index
		_cue_index = _cue_plan.size()
	elapsed = maxf(elapsed, reveal_total)
	view.finish_reveal()
	view.apply_time(elapsed)
	_refresh_continue()
	if skipped:
		view.rearm()


func _continue() -> void:
	if current.is_empty():
		return
	continues += 1
	current = {}
	current_view = {}
	resolved.emit()


func _on_primary() -> void:
	if _closed or current.is_empty() or not is_modal_active():
		return
	if view.revealing:
		_complete_reveal(true)
	else:
		GameAudio.play_sfx(&"ui_confirm")
		_continue()


func _on_cancel() -> void:
	if _closed or current.is_empty() or not is_modal_active():
		return
	if view.revealing:
		_complete_reveal(true)
	else:
		cancel_ignored += 1


func _refresh_continue() -> void:
	if current.is_empty() or view == null or view.revealing:
		return
	view.set_continue_label(Model.continue_label(_next_step()))


func _next_step() -> StringName:
	if queue != null and queue.has_ready():
		return Model.NEXT_REVEAL
	if next_step_provider.is_valid():
		return StringName(next_step_provider.call())
	return Model.NEXT_RESUME


func _shutdown() -> void:
	_suppress_banner(false)
	if queue == null:
		return
	var released: Array[Dictionary] = queue.drain_permanent()
	if not released.is_empty():
		notices_released += released.size()
		GameProgress.release_notices(released)
	run_entries_discarded += queue.discard_run()
	queue.close()
	_closed = true
	_pending_key = ""
	_cue_plan.clear()
	_cue_index = 0
	current = {}
	current_view = {}
	if view != null and is_instance_valid(view):
		view.close()
