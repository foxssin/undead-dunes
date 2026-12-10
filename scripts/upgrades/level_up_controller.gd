class_name LevelUpController
extends RunModal

# ---------------------------------------------------------------------------
# LevelUpController: owner of the UPGRADE modal (RunFlow.State.UPGRADE).
#
# Endless character LEVELS: kills award XP at once (RunState) and every level
# gained grants one choice from up to OFFER_SIZE random upgrade cards.
#
# FROZEN OFFERS. current_offer holds the stable upgrade IDs shown for the
# level-up being resolved. It is generated ONCE when that level-up is
# presented and cleared only after a valid choice was accepted. Menu redraws,
# resizing, focus movement, language switches and rejected (invalid/stale)
# submissions reuse it as-is, so nothing can reroll the cards for free. The
# next queued level-up draws a fresh offer from the UPDATED ranks, without
# unpausing in between (present_next()). The ONLY other way the cards change
# is an explicit, budgeted reroll (below).
#
# OFFER IDENTITY (offer_version)
# Every time current_offer receives a new value (a fresh draw, a committed
# reroll, the clear after an accepted choice, or a fixture assigning it) the
# setter raises offer_version. The value only ever grows. The menu is given
# offer + version + reroll status in ONE present() call and binds its card
# and reroll callbacks to that version; the controller compares the version
# again. A late/old callback therefore can never pick or reroll the newly
# shown offer, even when a small-pool reroll kept the same ID in it: ID
# membership alone is never enough on the UI path.
#
# REROLL PERMISSION (package 2b, docs/SHARED_PROGRESSION.md; CHANGED
#   CONTRACT): rerolls are the shared node shared.rerolls. A fresh profile
#   does NOT own it. The Arena calls bind_reroll_permission(n) ONCE at run
#   start with the value its frozen SkillTreeBuild captured (3 = owned, also
#   a free retained right of an older profile; 0 = locked). Until/unless
#   bound with 3, every reroll path (the menu button, a raw keyboard /
#   controller press, a direct reroll(version) call) is refused with
#   REROLL_LOCKED BEFORE any RNG, budget, offer, version, XP or choice change
#   and without the select sound. A second bind is refused, so buying the
#   node or a respec during the run can never hot-swap the permission or
#   refill the budget; Restart builds a new controller and binds again; area
#   travel keeps this controller (same budget).
#
# FREE LEVEL-UP REROLLS (approved patch)
#   - REROLLS_PER_RUN (3) successful rerolls for the WHOLE run, shared by all
#     ordinary level-up choices, including bonus levels from reward chests
#     (they open this same modal). Not per level and not per chest. This
#     controller lives as long as the arena: travel, Cistern, queued levels,
#     redraws, language, resize and focus keep the budget; Restart/Title
#     create a new arena and so a fresh budget. Oasis, Mutation, Insight
#     discovery and Shelter choices have their own controllers and no reroll.
#   - reroll(version) is one validated operation: modal active, current
#     version, an offer and a pending level, budget left, and at least one
#     eligible ID outside the current offer. Any failure changes NOTHING (no
#     budget, no RNG, no offer, no XP/level/rank) and re-presents the same
#     offer to unlock the menu. Exhausted budget and "no alternative" (e.g.
#     the Mastery-only MAX LEVEL offer) are decided BEFORE any random draw.
#   - The draw is UpgradeState.generate_reroll() (bounded, weighted, offense
#     guarantee, prefers all-new cards; see its header) with reroll_rng, this
#     controller's OWN stream derived from the upgrade seed. It never touches
#     the normal offer stream (rng), the global RNG or any loot/drop stream,
#     so rerolling does not shift later level-up offers and a seed replays.
#   - The result is validated (same size as a normal draw, no duplicate, all
#     eligible, at least one new ID). Only then is it COMMITTED: new offer,
#     new version, budget - 1, accepted-only sound, and the menu re-presented
#     (re-armed: arming delay + held-input release gate). An invalid result
#     restores reroll_rng and is refused. A reroll never consumes XP, a
#     pending level, a rank or a skill slot; choosing afterwards is still the
#     only rank award.
#
# CHOICE PROVENANCE (Insight Rework)
#   Every offer belongs to the queued choice at the HEAD of RunState's
#   provenance queue (RunState CHOICE PROVENANCE). present_next() freezes
#   offer_context = {"source", "insight", "serial", "insight_rank",
#   "insight_max"} for that head and hands the SAME context to the offer
#   draw, every reroll (alternative scan, draw and validation) and the
#   acceptance check: rerolls keep the source and can never add or keep an
#   Insight card a non-qualifying choice could not get. The controller
#   re-validates independently of the menu:
#     - the head serial must still be the offer's (a consumed/replaced head
#       makes the offer stale: refused, and a fresh offer for the real head
#       is shown);
#     - CHANGED CONTRACT (package 2b): no head qualifies for the Insight card
#       any more (Insight is the permanent shared node). choice_context()
#       always reports insight = false, so offers, rerolls and the
#       alternative scan never contain it, and a stale / forged Insight
#       card is refused at acceptance (InsightState.grant_rank refuses
#       every source) without consuming the choice.
#
# SIGNALS
#   upgrade_applied(id)  an accepted card was resolved (a combat rank applied
#                        to the player, or the Insight card's rank grant)
#   resolved             one accepted choice (or an empty pool) finished; the
#                        Arena decides what follows (mutation, next level,
#                        PLAYING) through its single resume policy
#   changed              presentation data changed (HUD refresh)
# ---------------------------------------------------------------------------

signal upgrade_applied(id: StringName)
signal resolved
signal changed

const OFFER_SIZE := 3
# See FREE LEVEL-UP REROLLS.
const REROLLS_PER_RUN := 3
# Reroll status reasons (&"" = a reroll is possible now).
const REROLL_OK := &""
const REROLL_INACTIVE := &"inactive"
const REROLL_NO_OFFER := &"no_offer"
const REROLL_EXHAUSTED := &"exhausted"
const REROLL_NO_ALTERNATIVE := &"no_alternative"
const REROLL_STALE := &"stale"
const REROLL_INVALID := &"invalid"
# See REROLL PERMISSION.
const REROLL_LOCKED := &"locked"
# Salt of the reroll stream derived from the upgrade seed.
const REROLL_SEED_SALT := "level_up_reroll"

var player: Node3D
var run_state: RunState
var menu: Control
var rng := RandomNumberGenerator.new()
# The reroll draw stream (see FREE LEVEL-UP REROLLS).
var reroll_rng := RandomNumberGenerator.new()
# See OFFER IDENTITY. Declared before current_offer (its setter uses it).
var offer_version: int = 0
# The frozen provenance context of current_offer (see CHOICE PROVENANCE).
var offer_context: Dictionary = {}
# Diagnostics: Insight ranks granted through a qualifying choice, refused
# Insight acceptances and stale-head refusals.
var insight_grants: int = 0
var insight_refusals: int = 0
var stale_head_refusals: int = 0
var current_offer: Array[StringName] = []:
	set(value):
		current_offer = value
		offer_version += 1
var rerolls_left: int = 0
# See REROLL PERMISSION.
var rerolls_permitted := false
var _reroll_permission_bound := false
var locked_reroll_refusals: int = 0

# Diagnostics for validation: offers drawn, rejected submissions, accepted.
# offers_generated counts NORMAL draws only (one per level-up); rerolls are
# counted separately.
var offers_generated: int = 0
var rejected_choices: int = 0
var upgrades_claimed: int = 0
var rerolls_used: int = 0
var rejected_rerolls: int = 0
var last_reroll_rejection: StringName = REROLL_OK


func setup(run_flow: RunFlow, actor: Node3D, state: RunState, upgrade_menu: Control, seed_value: int) -> void:
	flow = run_flow
	modal_state = RunFlow.State.UPGRADE
	player = actor
	run_state = state
	menu = upgrade_menu
	if seed_value != 0:
		rng.seed = seed_value
		reroll_rng.seed = hash([seed_value, REROLL_SEED_SALT])
	else:
		rng.randomize()
		reroll_rng.randomize()
	# Locked until bind_reroll_permission() (see REROLL PERMISSION).
	rerolls_left = 0
	menu.upgrade_chosen.connect(_on_menu_choice)
	menu.reroll_requested.connect(reroll)


func bind_reroll_permission(rerolls_per_run: int) -> bool:
	# See REROLL PERMISSION. ONCE; anything but exactly REROLLS_PER_RUN binds
	# the locked state. Returns false (nothing changes) for a second call.
	if _reroll_permission_bound:
		return false
	_reroll_permission_bound = true
	rerolls_permitted = rerolls_per_run == REROLLS_PER_RUN
	rerolls_left = REROLLS_PER_RUN if rerolls_permitted else 0
	return true


func is_reroll_permission_bound() -> bool:
	return _reroll_permission_bound


func open_modal() -> void:
	# The level-up cue: once per opening, not per queued level and not on
	# redraws. GameAudio processes Always, so it plays under the paused tree.
	GameAudio.play_sfx(&"upgrade_unlock")
	present_next()


func hide_modal() -> void:
	menu.hide()


func present_next() -> void:
	# Draw an offer only if none is stored for this level-up yet; every later
	# call shows the SAME stored IDs. The loop only repeats in the defensive
	# "empty offer" case, bounded by the number of pending level-ups.
	_drop_stale_offer()
	while current_offer.is_empty() and run_state.pending_level_ups > 0:
		# Context BEFORE the offer: the offer setter raises the version.
		offer_context = choice_context()
		current_offer = player.upgrades.generate_offers(rng, OFFER_SIZE, offer_context)
		offers_generated += 1
		if current_offer.is_empty():
			# Unreachable with the shipped data (uncapped Mastery always has an
			# effect), but a broken pool must never soft-lock a paused run.
			push_warning("No eligible upgrade for this level-up; skipping it.")
			run_state.consume_level_up()
	if current_offer.is_empty():
		offer_context = {}
		resolved.emit()
		return
	_present()


func choice_context() -> Dictionary:
	# The provenance context of the CURRENT head choice (see CHOICE
	# PROVENANCE). {} fields fail closed: no head -> no Insight.
	# CHANGED CONTRACT (package 2b): "insight" is always false.
	var head := run_state.peek_choice()
	return {"source": head.get("source", &""), "insight": false,
		"serial": run_state.choice_serial(), "insight_rank": run_state.insight.get_rank(),
		"insight_max": InsightState.MAX_RANK}


func effective_context() -> Dictionary:
	# offer_context, or (an offer assigned directly by a fixture, without a
	# frozen context) the current head's context with Insight FORCED OFF:
	# an offer that was never drawn for a qualifying head never qualifies.
	if not offer_context.is_empty() or current_offer.is_empty():
		return offer_context
	var context := choice_context()
	context["insight"] = false
	return context


func _head_matches() -> bool:
	return int(effective_context().get("serial", -1)) == run_state.choice_serial()


func _drop_stale_offer() -> void:
	# A stored offer whose head choice was consumed or replaced underneath it
	# (fixture counter edit, snapshot restore) belongs to nobody any more.
	if current_offer.is_empty():
		return
	if _head_matches():
		return
	stale_head_refusals += 1
	var cleared: Array[StringName] = []
	offer_context = {}
	current_offer = cleared


func _present() -> void:
	# Offer + identity + reroll status in ONE call (see OFFER IDENTITY). The
	# frozen provenance context lets the cards explain an Insight choice.
	menu.present(player, current_offer, run_state.get_choice_level(), run_state.pending_level_ups - 1,
		offer_version, get_reroll_status(), effective_context().duplicate())


func choose(upgrade_id: StringName) -> void:
	# Programmatic API (debug hooks, tests): a choice from the CURRENT offer.
	# The menu path is versioned (_on_menu_choice).
	_resolve_choice(upgrade_id, offer_version)


func _on_menu_choice(upgrade_id: StringName, version: int = -1) -> void:
	# A menu emission without a version is not a current card: refused.
	_resolve_choice(upgrade_id, version)


func _resolve_choice(upgrade_id: StringName, version: int) -> bool:
	# Only meaningful while UPGRADE; a late emission is ignored. The version
	# and ID must belong to the stored offer and Player/UpgradeState re-check
	# pool, cap, prerequisites and effect.
	if not is_modal_active():
		return false
	if not current_offer.is_empty() and not _head_matches():
		# The head choice changed underneath this offer: refuse, then show a
		# fresh offer for the real head (see CHOICE PROVENANCE).
		rejected_choices += 1
		present_next()
		return false
	if version != offer_version or not current_offer.has(upgrade_id) or not _apply_choice(upgrade_id):
		# Invalid/stale/capped input cannot consume a level-up, reroll the
		# cards or lock the menu: re-present exactly the same stored offer.
		rejected_choices += 1
		_present()
		return false
	var cleared: Array[StringName] = []
	offer_context = {}
	current_offer = cleared
	upgrade_applied.emit(upgrade_id)
	run_state.consume_level_up()
	upgrades_claimed += 1
	# Confirm only accepted choices; a rejected/capped click stays silent.
	GameAudio.play_sfx(&"upgrade_choose")
	changed.emit()
	resolved.emit()
	return true


func _apply_choice(upgrade_id: StringName) -> bool:
	# The gameplay boundary of one accepted card (validated again here,
	# independently of the menu): an ordinary card through Player/
	# UpgradeState, the Insight card through the frozen provenance and
	# InsightState.grant_rank (see CHOICE PROVENANCE).
	var upgrades: UpgradeState = player.upgrades
	if not upgrades.is_insight_id(upgrade_id):
		return player.apply_upgrade(upgrade_id)
	var head := run_state.peek_choice()
	var live := choice_context()
	var frozen := effective_context()
	if head.is_empty() or int(head.get("serial", -1)) != int(frozen.get("serial", -2)) \
			or head.get("insight", false) != true or frozen.get("insight", false) != true \
			or upgrades.check_insight_offer(upgrade_id, live) != UpgradeState.OK_REASON \
			or not run_state.insight.grant_rank(InsightState.SOURCE_CHEST_CHOICE):
		insight_refusals += 1
		return false
	insight_grants += 1
	return true


# ------------------------------------------------------------------ reroll --

func reroll_block_reason() -> StringName:
	# Why a reroll of the CURRENT offer is impossible right now (&"" = it is
	# possible). Pure: no RNG, no state change. Budget is checked before the
	# alternative scan, so an exhausted budget never even looks at the pool.
	# The scan uses the offer's FROZEN provenance context (same source).
	if not is_modal_active():
		return REROLL_INACTIVE
	if not rerolls_permitted:
		return REROLL_LOCKED
	if current_offer.is_empty() or run_state.pending_level_ups <= 0:
		return REROLL_NO_OFFER
	if not _head_matches():
		return REROLL_STALE
	if rerolls_left <= 0:
		return REROLL_EXHAUSTED
	if not player.upgrades.has_reroll_alternative(current_offer, effective_context()):
		return REROLL_NO_ALTERNATIVE
	return REROLL_OK


func get_reroll_status() -> Dictionary:
	# What the menu shows: {"remaining", "max", "available", "reason",
	# "version"} for the current offer identity.
	# "locked": the run has no reroll permission (REROLL PERMISSION).
	var reason := reroll_block_reason()
	return {"remaining": rerolls_left, "max": REROLLS_PER_RUN, "available": reason == REROLL_OK,
		"reason": reason, "version": offer_version, "locked": not rerolls_permitted}


func reroll(version: int) -> bool:
	# See FREE LEVEL-UP REROLLS. Returns true only for a committed reroll.
	if not is_modal_active():
		_refuse_reroll(REROLL_INACTIVE, false)
		return false
	if not rerolls_permitted:
		# REROLL PERMISSION: refused FIRST, before the stale-head redraw path,
		# any RNG, budget, offer or version change and without a sound. The
		# same offer is re-presented only to unlock a menu that submitted.
		locked_reroll_refusals += 1
		_refuse_reroll(REROLL_LOCKED, true)
		return false
	if not current_offer.is_empty() and not _head_matches():
		# The offer's head choice is gone: no budget/RNG, a fresh offer for
		# the real head instead (see CHOICE PROVENANCE).
		rejected_rerolls += 1
		last_reroll_rejection = REROLL_STALE
		present_next()
		return false
	var reason := reroll_block_reason()
	if reason == REROLL_OK and version != offer_version:
		reason = REROLL_STALE
	if reason != REROLL_OK:
		_refuse_reroll(reason, true)
		return false
	var previous: Array[StringName] = current_offer.duplicate()
	var rng_before := reroll_rng.state
	var drawn: Array[StringName] = player.upgrades.generate_reroll(reroll_rng, previous, OFFER_SIZE, effective_context())
	if not is_valid_reroll(drawn, previous):
		# Defensive (unreachable with a correct UpgradeState): nothing of the
		# failed draw survives, the RNG included.
		reroll_rng.state = rng_before
		push_warning("Level-up reroll produced an invalid offer; refused.")
		_refuse_reroll(REROLL_INVALID, true)
		return false
	# COMMIT: new offer and identity, then the budget.
	current_offer = drawn
	rerolls_left -= 1
	rerolls_used += 1
	last_reroll_rejection = REROLL_OK
	GameAudio.play_sfx(&"ui_select")
	_present()
	return true


func is_valid_reroll(drawn: Array[StringName], previous: Array[StringName]) -> bool:
	# Same size as a normal draw, no duplicate, every ID eligible now and at
	# least one ID outside the previous offer.
	var upgrades: UpgradeState = player.upgrades
	var context := effective_context()
	var expected := mini(OFFER_SIZE, upgrades.get_offer_candidates(context).size())
	if drawn.is_empty() or drawn.size() != expected:
		return false
	var seen := {}
	var has_new := false
	for id in drawn:
		if seen.has(id) or not upgrades.is_offer_eligible(id, context):
			return false
		seen[id] = true
		if not previous.has(id):
			has_new = true
	return has_new


func _refuse_reroll(reason: StringName, re_present: bool) -> void:
	# No budget, RNG, offer, XP or rank change. Re-presenting the SAME offer
	# and version unlocks a menu that submitted the request.
	rejected_rerolls += 1
	last_reroll_rejection = reason
	if re_present and not current_offer.is_empty():
		_present()


func snapshot() -> Dictionary:
	return {"offer": current_offer.duplicate(), "generated": offers_generated,
		"rejected": rejected_choices, "claimed": upgrades_claimed, "version": offer_version,
		"rerolls_left": rerolls_left, "rerolls_used": rerolls_used, "rerolls_rejected": rejected_rerolls,
		"rerolls_permitted": rerolls_permitted, "locked_reroll_refusals": locked_reroll_refusals,
		"context": offer_context.duplicate(), "insight_grants": insight_grants,
		"insight_refusals": insight_refusals, "stale_head_refusals": stale_head_refusals}
