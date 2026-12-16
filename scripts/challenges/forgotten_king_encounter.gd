extends RunEncounter

# ---------------------------------------------------------------------------
# ForgottenKingEncounter: THE FORGOTTEN KING, the exclusive optional Insight
# quest of the Necropolis (scenes/encounters/forgotten_king_encounter.tscn,
# appended to MapDefinition.encounters of data/maps/necropolis.tres). Like
# every authored encounter it is bound only in Endless (modes with optional
# events) and only acts in its area_id, the Necropolis home area. It needs the
# run's permanent Insight rank (shared node, at least
# RoyalTombQuest.REQUIRED_RANK); without it nothing ever appears or shows.
#
# THE QUEST (state: scripts/challenges/royal_tomb_quest.gd, see its header)
#   1. Insight reveals ONE royal tomb at a time (supplied
#      scenes/areas/necropolis/royal_seal.tscn) at one of three fixed places:
#      the west loop, the east loop and the central yard (TOMB_SPOTS). Each
#      tomb keeps the point it was first shown at while that point stays open
#      floor; a fresh one is searched otherwise.
#   2. The player walks there and breaks its seal IN PERSON (`interact`
#      within interact_radius). Each tomb counts once; the opened seal stays
#      cracked for orientation, without beam or prompt.
#   3. After the third unique tomb the King's seal (the same supplied scene,
#      larger, violet beam) is sighted in the central yard (THRONE_SPOTS).
#   4. AWAKENING is deliberate: a first `interact` only arms it for
#      confirm_window_seconds ("press again"); the second press begins the
#      BossDirector's OPTIONAL event with this encounter's private ledger (no
#      run Insight ledger, so no Desert discovery is touched). The director
#      owns the marked arrival, the fight, the Gravekeeper theme, the area
#      music restore and the waiting scheduled slots (never lost or advanced).
#   5. The genuine kill reaches the Arena's kill pipeline: OptionalBossController
#      reserves ONE chest (one bonus level + one Cure) under the completion id,
#      with the world profile (no milestone). The quest is DONE.
#
# SIGHTING GATES (appearance_block_reason; no roll while blocked, an accepted
#   chance waits): run over, a boss event or live boss, boss_relief_seconds
#   after it, a boss due within boss_lookahead_seconds, another encounter's
#   scripted activity or the procession horde, a live event-protected elite
#   (a guardian), and the run's EncounterSpacing (another site holds it, or
#   its gap after the last release has not passed). Travel, other areas,
#   pause and every modal simply do not tick (advance runs on PLAYING frames
#   in the area only). On top of that the quest's own timer waits at least
#   RoyalTombQuest.MIN_SPACING_SECONDS after the previous sighting, longer
#   than the shared gap, so other events always get a fair chance first.
#
# ONE SITE AT A TIME: a revealed tomb or seal CLAIMS the shared spacing until
#   it is used or fades. It stays tomb_lifetime_seconds / throne_lifetime_
#   seconds of active time (frozen while its use is blocked, and the seal also
#   while a boss due soon would refuse the awakening), then fades: the
#   spacing is released (the gap runs) and progress is kept, so ignoring a
#   site never locks out anything else. Opening a tomb releases it at once.
#   The King's seal keeps holding it through the fight, while the seal and
#   the cracked tombs themselves are hidden (see _update_sites).
#
# RETRY: a refused begin changes nothing (toast). A fight that ends without a
#   kill (the director gave up a blocked spawn, the actor was removed) returns
#   to the revealed seal on the next PLAYING frame (BossDirector.
#   rearm_optional), with at least retry_lifetime_seconds before it fades.
#
# GUIDANCE: toasts, a tall beam over the revealed site, the name and next
#   step beside it, the `interact` prompt in reach, a HUD status line (tomb
#   number, place, distance and the remaining time as a bar), a gold edge
#   arrow while it is off-screen, and the Insight line's quest progress
#   (insight_objective).
#
# RESULT / RESTART: on_run_result() closes everything (death, victory, quit);
#   Restart builds a new arena and a new, empty quest.
# ---------------------------------------------------------------------------

const RoyalTombQuest := preload("res://scripts/challenges/royal_tomb_quest.gd")
const BossDirectorScript := preload("res://scripts/boss/boss_director.gd")

const OWNER := &"forgotten_king"
const ACTIVATION_ID := &"necropolis.forgotten_king"
# The three royal tombs: the west loop, the east loop and the central yard
# (necropolis_area.gd LAYOUT: outer roads x +-29, cross roads z +-20, the
# central lane x 0 and the star plaza at (0, -20)).
const TOMB_SPOTS := [
	[Vector3(-29.0, 0.0, -5.0), Vector3(-29.0, 0.0, 5.0), Vector3(-29.0, 0.0, -15.0), Vector3(-22.0, 0.0, -20.0),
		Vector3(-22.0, 0.0, 20.0)],
	[Vector3(29.0, 0.0, 5.0), Vector3(29.0, 0.0, -5.0), Vector3(29.0, 0.0, 15.0), Vector3(22.0, 0.0, 20.0),
		Vector3(22.0, 0.0, -20.0)],
	[Vector3(0.0, 0.0, -2.0), Vector3(0.0, 0.0, 6.0), Vector3(0.0, 0.0, -10.0), Vector3(-5.0, 0.0, -20.0)],
]
const TOMB_PLACES := ["West loop", "East loop", "Central yard"]
const THRONE_SPOTS: Array[Vector3] = [Vector3(0.0, 0.0, -20.0), Vector3(0.0, 0.0, -12.0), Vector3(0.0, 0.0, -4.0),
	Vector3(0.0, 0.0, 6.0)]
const THRONE_PLACE := "Central yard"
const RESERVED_CLEARANCE := 6.0
const HINT_RANGE := 10.0
const PROMPT_HEIGHT := 2.6
const LABEL_PIXEL_SIZE := 0.008
const LABEL_GAP := 0.08
const BEAM_HEIGHT := 14.0
const THRONE_SCALE := 1.6
const MAX_STEP_SECONDS := 1.0
const ELITE_SCAN_SECONDS := 0.5
const REVEAL_SOUND := &"royal_tomb_reveal"
const BREAK_SOUND := &"royal_tomb_break"
const TOMB_BEAM := Color(1.0, 0.82, 0.36, 0.5)
const THRONE_BEAM := Color(0.8, 0.55, 1.0, 0.55)
const STATUS_COLOR := Color(1.0, 0.84, 0.36)
const TOMB_LOCATOR := "ROYAL TOMB"
const THRONE_LOCATOR := "KING'S SEAL"
const THRONE_INDEX := 3
# Lid parts of the supplied seal that crack aside once a tomb is opened.
const BROKEN_PARTS: Array[String] = ["Cap", "Eye"]

@export var tomb_scene: PackedScene
@export var throne_scene: PackedScene
# Null = RoyalTombQuest.policy_for_rank() of the run's Insight rank.
@export var timing: EncounterTimingPolicy
@export var tomb_lifetime_seconds: float = 100.0
@export var throne_lifetime_seconds: float = 120.0
@export var retry_lifetime_seconds: float = 45.0
@export var interact_radius: float = 2.8
@export var footprint_margin: float = 2.4
@export var min_player_distance: float = 9.0
@export var boss_lookahead_seconds: float = 60.0
@export var boss_relief_seconds: float = 20.0
@export var confirm_window_seconds: float = 4.0

var quest: RoyalTombQuest
var rng := RandomNumberGenerator.new()
# The private optional-boss ledger (activation + one reserved completion).
var ledger := InsightState.new()
var tomb_points: Array[Vector3] = [Vector3.INF, Vector3.INF, Vector3.INF]
var throne_point := Vector3.INF
var site_left: float = 0.0
var confirm_left: float = 0.0
var last_block := &""
# Index -> {"root", "visual", "beam", "hint", "prompt"} (tombs 0..2, seal 3).
var _sites: Dictionary = {}
var _closed := false
var _relief_until: float = -INF
var _fight_started := false
var _retry_pending := false
var _elite_scan_left: float = 0.0
var _elite_seen := false

# Diagnostics (tests and inspectors; gameplay never reads them).
var placement_failures: int = 0
var interactions: int = 0
var interactions_refused: int = 0
var awaken_prompts: int = 0
var awakenings: int = 0
var begin_refusals: int = 0
var retries: int = 0
var victories: int = 0


# ---------------------------------------------------------------- binding --

func _on_bound() -> void:
	var salt := String(OWNER).hash()
	var timer_seed := 0
	if context.seed_value != 0:
		rng.seed = context.seed_value ^ (salt * 13)
		timer_seed = (context.seed_value * 6151 + 977) ^ (salt * 37)
	else:
		rng.randomize()
		timer_seed = rng.randi()
	quest = RoyalTombQuest.new(timer_seed, timing)
	if context.bosses != null and context.bosses.has_signal(&"optional_status_changed"):
		context.bosses.connect(&"optional_status_changed", _on_optional_status_changed)


func insight_rank() -> int:
	return context.run_state.insight.get_rank() if context != null and context.run_state != null else 0


# ------------------------------------------------------------- lifecycle --

func advance(delta: float) -> void:
	# Arena: every PLAYING frame (pause, modals, travel and results never tick).
	if _closed or context == null or quest == null or not is_finite(delta) or delta <= 0.0 \
			or not context.flow.is_playing():
		return
	var now := context.elapsed()
	var step := minf(delta, MAX_STEP_SECONDS)
	_elite_scan_left -= step
	if _retry_pending:
		_process_retry(now)
	if is_in_bound_area():
		var stage := quest.stage
		if stage == RoyalTombQuest.Stage.SEEKING or stage == RoyalTombQuest.Stage.THRONE:
			if quest.revealed == RoyalTombQuest.NONE:
				var rank := insight_rank()
				var block := appearance_block_reason(now) if quest.is_eligible(rank) else &"ineligible"
				if quest.tick(now, step, rank, block != &"" and block != &"ineligible"):
					_try_reveal(now)
			else:
				# The lifetime waits while the site cannot be used (the seal also
				# while a boss due soon would refuse the awakening).
				var frozen := not use_block_reason().is_empty() \
					or (quest.revealed == THRONE_INDEX and boss_due_within(now, boss_lookahead_seconds))
				if not frozen:
					site_left -= step
				confirm_left = maxf(0.0, confirm_left - step)
				if site_left <= 0.0:
					_fade(now)
	_update_sites()
	_update_guidance()


func on_area_entered(_area: StringName) -> void:
	_update_sites()
	_update_guidance()


func on_run_result() -> void:
	_closed = true
	if quest != null:
		quest.close()
	_retry_pending = false
	_hide_all()
	if context != null and context.hud != null:
		context.hud.update_status_line(OWNER, null)
		_set_locator(false, Vector2.ZERO, 0.0, "")
	if context != null and context.spacing != null:
		context.spacing.release(OWNER, context.elapsed())


func reserved_points() -> Array[Vector3]:
	var points: Array[Vector3] = []
	var point := current_point()
	if point.is_finite() and is_in_bound_area() and not _closed:
		points.append(point)
	return points


func insight_objective() -> Variant:
	# The Insight line's quest progress (see GUIDANCE); null when not shown.
	if _closed or quest == null or insight_rank() < RoyalTombQuest.REQUIRED_RANK:
		return null
	if quest.stage == RoyalTombQuest.Stage.SEEKING:
		return LocText.msg("Royal tombs opened: {count}/{total}",
			{"count": quest.opened_count(), "total": RoyalTombQuest.TOMB_COUNT})
	if quest.stage == RoyalTombQuest.Stage.THRONE:
		return LocText.msg("All royal tombs opened. Awaken the Forgotten King.")
	if quest.stage == RoyalTombQuest.Stage.FIGHT:
		return LocText.msg("Defeat the Forgotten King.")
	return null


func debug_force_ready() -> bool:
	# ISOLATED DEBUG FIXTURE ONLY (EncounterContext.debug_enabled): accept the
	# next sighting without a roll or the minimum spacing. Placement, the
	# blockers and the shared spacing still apply. Ordinary runs refuse.
	if context == null or not context.debug_enabled or quest == null:
		return false
	if quest.timer == null:
		quest.tick(context.elapsed(), 0.0, insight_rank(), true)
	return quest.force_accept()


# DEBUG SHORTCUTS (isolated debug fixture only, EncounterContext.debug_enabled;
# ordinary runs refuse). They skip only TIME gates: the roll, the quest's
# minimum spacing, the shared spacing gap, the boss relief and look-ahead.
# Another site's spacing claim, a boss fight, other activity, a marked elite,
# placement and the real open / awaken / fight paths still apply. Each returns
# "" on success, otherwise a developer reason.

func debug_reveal(place: int = RoyalTombQuest.NONE) -> String:
	# Reveal the next royal site now: a chosen unopened tomb (0 west loop,
	# 1 east loop, 2 central yard; NONE = the quest's own order) or, after the
	# third tomb, the King's seal.
	if context == null or not context.debug_enabled or quest == null:
		return "debug fixture only"
	if _closed or not is_in_bound_area():
		return "not available here (the Necropolis home area of a live run)"
	if quest.stage != RoyalTombQuest.Stage.SEEKING and quest.stage != RoyalTombQuest.Stage.THRONE:
		return "the King's fight is running or done; Reset to retest"
	if quest.revealed != RoyalTombQuest.NONE:
		return "%s is already revealed; use it or let it fade" % place_name()
	if insight_rank() < RoyalTombQuest.REQUIRED_RANK:
		return "needs Insight %d" % RoyalTombQuest.REQUIRED_RANK
	var holder := context.spacing.holder() if context.spacing != null else &""
	if holder != &"" and holder != OWNER:
		return "the shared event spacing is held by %s; use it or let it expire first" % holder
	var now := context.elapsed()
	var block := appearance_block_reason(now)
	if block in [&"ended", &"boss", &"activity", &"elite"]:
		return "blocked (%s): finish the boss, the running activity or the marked elite first" % block
	var forced := {}
	if quest.stage == RoyalTombQuest.Stage.THRONE:
		var seal: Variant = _valid_point(throne_point, THRONE_SPOTS)
		if seal is Vector3:
			forced = {"index": THRONE_INDEX, "point": seal}
	elif place != RoyalTombQuest.NONE:
		if place < 0 or place >= RoyalTombQuest.TOMB_COUNT or quest.is_opened(place):
			return "that tomb is unknown or already open; pick another place"
		var spots: Array[Vector3] = []
		for spot: Vector3 in TOMB_SPOTS[place]:
			spots.append(spot)
		var point: Variant = _valid_point(tomb_points[place], spots)
		if point is Vector3:
			forced = {"index": place, "point": point}
	else:
		forced = find_reveal()
	if forced.is_empty():
		return "no open spot there now; step 9 m away from that place and retry"
	_relief_until = -INF
	if context.spacing != null:
		context.spacing.debug_skip_gap()
	if quest.timer == null:
		quest.tick(now, 0.0, insight_rank(), true)
	if not quest.is_pending() and not quest.force_accept():
		return "the quest could not accept a sighting now"
	if not _try_reveal(now, forced):
		return "the reveal was refused (spacing or quest state)"
	return ""


func debug_use() -> String:
	# Walk the player beside the revealed site and use it through the real
	# handlers: break a tomb's seal, or press twice at the King's seal.
	if context == null or not context.debug_enabled or quest == null:
		return "debug fixture only"
	var point := current_point()
	if _closed or not point.is_finite():
		return "reveal a royal tomb or the King's seal first"
	var reason := use_block_reason()
	if not reason.is_empty():
		return reason
	context.player.global_position = Vector3(point.x, context.player.global_position.y, point.z + 1.5)
	var now := context.elapsed()
	if quest.revealed == THRONE_INDEX:
		if confirm_left <= 0.0:
			_awaken(now, true)
		return "" if _awaken(now, true) else "the awakening was refused (see the toast)"
	return "" if _open_tomb(quest.revealed, now) else "the tomb refused the use"


func debug_quick_fight() -> String:
	# Every remaining tomb, then the seal: the real King fight without the
	# long quest wait.
	for _step in range(RoyalTombQuest.TOMB_COUNT + 2):
		if quest == null or quest.stage == RoyalTombQuest.Stage.FIGHT:
			break
		if quest.stage == RoyalTombQuest.Stage.DONE:
			return "the King was already defeated this run; Reset to retest"
		if quest.revealed == RoyalTombQuest.NONE:
			var refused := debug_reveal()
			if not refused.is_empty():
				return refused
		var used := debug_use()
		if not used.is_empty():
			return used
	return "" if quest != null and quest.stage == RoyalTombQuest.Stage.FIGHT else "the quest did not reach the fight"


# --------------------------------------------------------------- blockers --

func appearance_block_reason(now: float) -> StringName:
	# See SIGHTING GATES. Internal ids, never shown.
	var reason := &""
	if context.run_state.expired:
		reason = &"ended"
	elif _boss_holds():
		_relief_until = now + boss_relief_seconds
		reason = &"boss"
	elif now < _relief_until:
		reason = &"boss_relief"
	elif boss_due_within(now, boss_lookahead_seconds):
		reason = &"boss_due"
	elif not context.activity_block_reason(self).is_empty():
		reason = &"activity"
	elif _elite_active():
		reason = &"elite"
	elif context.spacing != null and not context.spacing.is_free_for(OWNER, now):
		reason = &"spacing"
	last_block = reason
	return reason


func use_block_reason() -> String:
	# The live permission of a use ("" = allowed); source messages.
	if context.run_state.expired:
		return LocText.mark("The run is over.")
	var reason := context.interaction_block_reason()
	if not reason.is_empty():
		return reason
	var activity := context.activity_block_reason(self)
	if not activity.is_empty():
		return activity
	if _elite_active():
		return LocText.mark("A marked elite still prowls. Defeat it first.")
	return ""


func _awaken_block_reason(now: float, skip_lookahead: bool = false) -> String:
	# The awakening needs a boss-free stretch ahead and the director's leave.
	# Only the isolated debug fixture skips the look-ahead (a time gate).
	if not skip_lookahead and boss_due_within(now, boss_lookahead_seconds):
		return LocText.mark("A boss is coming. The King can wait.")
	if context.bosses != null and context.bosses.has_method(&"optional_block_reason"):
		return String(context.bosses.call(&"optional_block_reason", now))
	return LocText.mark("Not available in this mode.")


func _boss_holds() -> bool:
	return bool(context.bosses.is_event_active()) or bool(context.bosses.is_boss_alive())


func boss_due_within(now: float, seconds: float) -> bool:
	if context.bosses == null or not context.bosses.has_method(&"next_boss_time"):
		return false
	var next_at := float(context.bosses.call(&"next_boss_time", now))
	return is_finite(next_at) and next_at - now < seconds


func _elite_active() -> bool:
	# A live, event-protected elite (a site guardian, a scripted cohort);
	# scanned at most every ELITE_SCAN_SECONDS (bounded by the live cap).
	if _elite_scan_left > 0.0:
		return _elite_seen
	_elite_scan_left = ELITE_SCAN_SECONDS
	_elite_seen = false
	if not is_inside_tree():
		return false
	for node in get_tree().get_nodes_in_group(&"enemies"):
		if node.is_queued_for_deletion() or node.get(&"is_dead") == true:
			continue
		if node.get(&"is_elite") == true and node.get(&"is_event_protected") == true:
			_elite_seen = true
			break
	return _elite_seen


# -------------------------------------------------------------- placement --

func _try_reveal(now: float, forced: Dictionary = {}) -> bool:
	# `forced` ({"index", "point"}, debug fixture only) replaces the search.
	var choice := forced if not forced.is_empty() else find_reveal()
	if choice.is_empty():
		placement_failures += 1
		return false
	if context.spacing != null and not context.spacing.claim(OWNER, now):
		return false
	var index := int(choice.index)
	if not quest.record_reveal(index):
		if context.spacing != null:
			context.spacing.release(OWNER, now)
		return false
	var point: Vector3 = choice.point
	if index == THRONE_INDEX:
		throne_point = point
		site_left = throne_lifetime_seconds
	else:
		tomb_points[index] = point
		site_left = tomb_lifetime_seconds
	confirm_left = 0.0
	var site := _site(index)
	(site.root as Node3D).global_position = point
	GameAudio.play_sfx(REVEAL_SOUND)
	if index == THRONE_INDEX:
		context.hud.show_toast(LocText.msg("Insight reveals the Forgotten King's seal. Follow its beam."))
	else:
		context.hud.show_toast(LocText.msg("Insight reveals a royal tomb ({number}/{total}). Follow its golden beam.",
			{"number": quest.opened_count() + 1, "total": RoyalTombQuest.TOMB_COUNT}))
	_update_sites()
	return true


func find_reveal() -> Dictionary:
	# {"index", "point"} of the next sighting, or {} (no valid point this
	# frame; the accepted chance waits). Tombs in a stream-shuffled order.
	if not is_instance_valid(context.player):
		return {}
	if quest.stage == RoyalTombQuest.Stage.THRONE:
		var seal: Variant = _valid_point(throne_point, THRONE_SPOTS)
		return {"index": THRONE_INDEX, "point": seal} if seal is Vector3 else {}
	var candidates := quest.unopened()
	for swap in range(candidates.size() - 1, 0, -1):
		var other := rng.randi_range(0, swap)
		var held := candidates[swap]
		candidates[swap] = candidates[other]
		candidates[other] = held
	for index in candidates:
		var spots: Array[Vector3] = []
		for spot: Vector3 in TOMB_SPOTS[index]:
			spots.append(spot)
		var point: Variant = _valid_point(tomb_points[index], spots)
		if point is Vector3:
			return {"index": index, "point": point}
	return {}


func _valid_point(kept: Vector3, spots: Array[Vector3]) -> Variant:
	# The kept point while it is still valid, otherwise a valid spot.
	if kept.is_finite() and is_spot_valid(kept):
		return kept
	var order: Array[Vector3] = spots.duplicate()
	for swap in range(order.size() - 1, 0, -1):
		var other := rng.randi_range(0, swap)
		var held := order[swap]
		order[swap] = order[other]
		order[other] = held
	for spot in order:
		if is_spot_valid(spot):
			return spot
	return null


func is_spot_valid(point: Vector3) -> bool:
	# Open floor inside the walls, away from the player and every reserved
	# event space (portal, boss marker, chests, other sites).
	if not AreaBounds.is_placeable(context.areas.get_bounds(), context.areas.get_blocked_zones(), point, footprint_margin):
		return false
	if _flat(point, context.player.global_position) < min_player_distance:
		return false
	for other: Variant in context.get_reserved_points():
		if other is Vector3 and _flat(point, other as Vector3) < RESERVED_CLEARANCE:
			return false
	return true


static func _flat(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()


func current_point() -> Vector3:
	# The revealed site's point (a tomb or the seal), INF when none.
	if quest == null:
		return Vector3.INF
	if quest.revealed == THRONE_INDEX:
		return throne_point
	if quest.revealed >= 0 and quest.revealed < RoyalTombQuest.TOMB_COUNT:
		return tomb_points[quest.revealed]
	return Vector3.INF


func place_name() -> String:
	# Source message naming where the revealed site stands.
	if quest == null or quest.revealed == RoyalTombQuest.NONE:
		return ""
	if quest.revealed == THRONE_INDEX:
		return THRONE_PLACE
	return String(TOMB_PLACES[quest.revealed])


func _fade(now: float) -> void:
	# Unused: the site fades, progress is kept, the spacing is released.
	var was_throne := quest.revealed == THRONE_INDEX
	if not quest.record_fade(now):
		return
	confirm_left = 0.0
	if context.spacing != null:
		context.spacing.release(OWNER, now)
	_update_sites()
	if was_throne:
		context.hud.show_toast(LocText.msg("The King's seal sinks into the dark. It will rise again."))
	else:
		context.hud.show_toast(LocText.msg("The royal tomb fades. Insight will find it again."))


# ------------------------------------------------------------ interaction --

func _unhandled_input(event: InputEvent) -> void:
	# The deliberate `interact` action (echoes and a button still held from a
	# closed modal never count; reward chests receive the press first).
	if event.is_echo() or not event.is_action_pressed(&"interact"):
		return
	if GameInput.is_suppressed(&"interact"):
		return
	if try_interaction():
		get_viewport().set_input_as_handled()


func is_player_in_reach() -> bool:
	var point := current_point()
	if not point.is_finite() or not is_instance_valid(context.player):
		return false
	return _flat(context.player.global_position, point) <= interact_radius


func try_interaction() -> bool:
	# One deliberate press at the revealed site (see THE QUEST).
	if _closed or context == null or quest == null or not context.flow.is_playing() or not is_in_bound_area():
		return false
	if quest.stage != RoyalTombQuest.Stage.SEEKING and quest.stage != RoyalTombQuest.Stage.THRONE:
		return false
	if quest.revealed == RoyalTombQuest.NONE or not is_player_in_reach():
		return false
	var actor := context.player
	if actor.get(&"debug_pointer_blocked") == true or actor.get(&"debug_typing") == true \
			or get_viewport().gui_get_focus_owner() != null:
		return false
	var reason := use_block_reason()
	if not reason.is_empty():
		interactions_refused += 1
		context.hud.show_toast(LocText.msg(reason))
		return false
	var now := context.elapsed()
	if quest.revealed == THRONE_INDEX:
		return _awaken(now)
	return _open_tomb(quest.revealed, now)


func _open_tomb(index: int, now: float) -> bool:
	if not quest.record_open(index, now):
		return false
	interactions += 1
	if context.spacing != null:
		context.spacing.release(OWNER, now)
	GameAudio.play_sfx(BREAK_SOUND)
	if quest.stage == RoyalTombQuest.Stage.THRONE:
		context.hud.show_toast(LocText.msg("All three royal seals are broken. The Forgotten King stirs..."))
	else:
		context.hud.show_toast(LocText.msg("Royal seal broken ({count}/{total}). Insight will reveal the next tomb.",
			{"count": quest.opened_count(), "total": RoyalTombQuest.TOMB_COUNT}))
	_update_sites()
	return true


func _awaken(now: float, skip_lookahead: bool = false) -> bool:
	# Deliberate: the first press only arms the awakening.
	if confirm_left <= 0.0:
		confirm_left = confirm_window_seconds
		awaken_prompts += 1
		context.hud.show_toast(LocText.msg("Press again to awaken the Forgotten King."))
		return true
	confirm_left = 0.0
	var reason := _awaken_block_reason(now, skip_lookahead)
	if not reason.is_empty():
		interactions_refused += 1
		context.hud.show_toast(LocText.msg(reason))
		return false
	if not ledger.has_discovered(ACTIVATION_ID):
		ledger.try_discover(ACTIVATION_ID, 0)
	if ledger.get_reserved_count() <= 0 and not ledger.reserve_slot():
		begin_refusals += 1
		context.hud.show_toast(LocText.msg("The King's seal flickers. Try again in a moment."))
		return false
	if not bool(context.bosses.call(&"begin_optional_event", now, throne_point, ACTIVATION_ID, ledger)):
		ledger.release_slot()
		begin_refusals += 1
		context.hud.show_toast(LocText.msg("The King's seal flickers. Try again in a moment."))
		return false
	quest.record_awakening()
	_fight_started = true
	interactions += 1
	awakenings += 1
	context.hud.show_toast(LocText.msg("The Forgotten King awakens!"))
	_update_sites()
	return true


# -------------------------------------------------------------------- fight --

func _on_optional_status_changed(status: int) -> void:
	# Only the event THIS encounter began; a result closes everything first.
	if _closed or not _fight_started or quest == null:
		return
	if status == BossDirectorScript.OptionalStatus.VICTORY:
		_fight_started = false
		quest.record_victory()
		victories += 1
		if context.spacing != null:
			context.spacing.release(OWNER, context.elapsed())
		_update_sites()
		_update_guidance()
	elif status == BossDirectorScript.OptionalStatus.LOST or status == BossDirectorScript.OptionalStatus.ABORTED:
		# A result shuts the director down first (accepting false): no retry.
		if bool(context.bosses.get(&"accepting")):
			_retry_pending = true


func _process_retry(now: float) -> void:
	# See RETRY: on a PLAYING frame, outside the director's own callback.
	if not bool(context.bosses.call(&"rearm_optional")):
		return
	_retry_pending = false
	_fight_started = false
	if not quest.record_retry():
		return
	retries += 1
	site_left = maxf(site_left, retry_lifetime_seconds)
	confirm_left = 0.0
	if context.spacing != null:
		context.spacing.claim(OWNER, now)
	context.hud.show_toast(LocText.msg("The King did not rise. His seal awaits you again."))
	_update_sites()


# ----------------------------------------------------------- presentation --

func _site(index: int) -> Dictionary:
	# Built once per site and reused (a returning sighting moves it).
	if _sites.has(index):
		return _sites[index]
	var throne := index == THRONE_INDEX
	var root := Node3D.new()
	root.name = "KingSeal" if throne else "RoyalTomb%d" % index
	root.top_level = true
	root.visible = false
	add_child(root)
	var packed := throne_scene if throne else tomb_scene
	var instance: Node = packed.instantiate() if packed != null else null
	var visual: Node3D
	if instance is Node3D:
		visual = instance as Node3D
	else:
		if instance != null:
			instance.free()
		visual = Node3D.new()
	visual.name = "Visual"
	if throne:
		visual.scale = Vector3.ONE * THRONE_SCALE
	root.add_child(visual)
	var beam := MeshInstance3D.new()
	beam.name = "Beam"
	var column := CylinderMesh.new()
	column.top_radius = 0.08
	column.bottom_radius = 0.18
	column.height = BEAM_HEIGHT
	column.radial_segments = 6
	column.rings = 1
	beam.mesh = column
	var beam_material := StandardMaterial3D.new()
	beam_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	beam_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	beam_material.albedo_color = THRONE_BEAM if throne else TOMB_BEAM
	beam.material_override = beam_material
	beam.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	beam.position.y = BEAM_HEIGHT * 0.5
	root.add_child(beam)
	var height := PROMPT_HEIGHT * (THRONE_SCALE if throne else 1.0)
	var hint := Label3D.new()
	hint.name = "Hint"
	hint.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	hint.position.y = height
	hint.pixel_size = LABEL_PIXEL_SIZE
	hint.vertical_alignment = VERTICAL_ALIGNMENT_BOTTOM
	hint.offset = Vector2(0.0, (WorldPrompt.half_height() + LABEL_GAP) / LABEL_PIXEL_SIZE)
	hint.font_size = 28
	hint.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	hint.modulate = Color(1.0, 0.92, 0.7)
	hint.visible = false
	root.add_child(hint)
	var prompt := WorldPrompt.new()
	prompt.name = "InteractionPrompt"
	prompt.verb = LocText.mark("Awaken") if throne else LocText.mark("Break seal")
	prompt.position.y = height
	prompt.visible = false
	root.add_child(prompt)
	var site := {"root": root, "visual": visual, "beam": beam, "hint": hint, "prompt": prompt}
	_sites[index] = site
	return site


func _hide_all() -> void:
	for index: int in _sites:
		var site: Dictionary = _sites[index]
		if is_instance_valid(site.root):
			(site.root as Node3D).visible = false


func _update_sites() -> void:
	# Tombs: opened ones stay cracked (no beam/prompt), the revealed one is
	# lit. The seal shows while revealed and awaiting its awakening.
	# FIGHT CLEARANCE: the quest props are decorative and nonblocking, yet the
	# large seal and the cracked tombs stand on the King's marked safe wedge
	# and seal corridor and would cover the player there, so all of them hide
	# for the whole fight (the King's own attack effects are separate nodes).
	# A retry shows the lit seal and the cracked tombs again; a victory shows
	# the cracked tombs only (the finished seal never returns).
	if quest == null:
		return
	var fighting := quest.stage == RoyalTombQuest.Stage.FIGHT
	var here := is_in_bound_area() and not _closed and not fighting
	for index in range(RoyalTombQuest.TOMB_COUNT):
		var opened := quest.is_opened(index)
		var revealed := quest.revealed == index
		if not (opened or revealed) and not _sites.has(index):
			continue
		var site := _site(index)
		var root: Node3D = site.root
		root.visible = here and (opened or revealed) and tomb_points[index].is_finite()
		if root.visible:
			root.global_position = tomb_points[index]
		_set_broken(site.visual, opened)
		(site.beam as Node3D).visible = root.visible and revealed
		_update_label(site, revealed and root.visible, false)
	var seal_shown := quest.revealed == THRONE_INDEX and quest.stage == RoyalTombQuest.Stage.THRONE
	if seal_shown or _sites.has(THRONE_INDEX):
		var site := _site(THRONE_INDEX)
		var root: Node3D = site.root
		root.visible = here and seal_shown and throne_point.is_finite()
		if root.visible:
			root.global_position = throne_point
		var awaiting := root.visible and quest.revealed == THRONE_INDEX and quest.stage == RoyalTombQuest.Stage.THRONE
		(site.beam as Node3D).visible = awaiting
		_update_label(site, awaiting, true)


func _update_label(site: Dictionary, active: bool, throne: bool) -> void:
	var hint: Label3D = site.hint
	var prompt: WorldPrompt = site.prompt
	if not active or not is_instance_valid(context.player):
		hint.visible = false
		prompt.visible = false
		return
	var point := current_point()
	var distance := _flat(context.player.global_position, point)
	hint.visible = distance <= HINT_RANGE and context.flow.is_playing()
	var title := LocText.translate("The King's Seal" if throne else "Royal Tomb")
	var detail := ""
	if throne:
		detail = LocText.translate("Press again to awaken him.") if confirm_left > 0.0 \
			else LocText.translate("Awaken the Forgotten King. Defeat him for a reward chest.")
	else:
		detail = LocText.tr_format("Break its seal ({count}/{total} opened).",
			{"count": quest.opened_count(), "total": RoyalTombQuest.TOMB_COUNT})
	var actionable := false
	if distance <= interact_radius:
		var reason := use_block_reason()
		if reason.is_empty():
			actionable = true
		else:
			detail = LocText.translate(reason)
	var text := title + "\n" + detail
	if hint.text != text:
		hint.text = text
	prompt.visible = actionable and hint.visible


func _set_broken(visual: Variant, broken: bool) -> void:
	# The opened seal: its cap slides aside and its eye goes dark.
	if not (visual is Node3D) or not is_instance_valid(visual):
		return
	var model := visual as Node3D
	for part_name in BROKEN_PARTS:
		var part := model.get_node_or_null(NodePath(part_name)) as Node3D
		if part == null:
			continue
		if not part.has_meta(&"sealed_position"):
			part.set_meta(&"sealed_position", part.position)
		var sealed: Vector3 = part.get_meta(&"sealed_position")
		if part_name == "Eye":
			part.visible = not broken
		else:
			part.position = sealed + (Vector3(0.7, -0.9, 0.2) if broken else Vector3.ZERO)
			part.rotation.z = -0.5 if broken else 0.0


func _update_guidance() -> void:
	# The HUD status line and edge arrow of the revealed site (GUIDANCE).
	if context == null or context.hud == null or quest == null:
		return
	var point := current_point()
	var shown := not _closed and point.is_finite() and is_in_bound_area() and is_instance_valid(context.player) \
		and (quest.stage == RoyalTombQuest.Stage.SEEKING or quest.stage == RoyalTombQuest.Stage.THRONE)
	if not shown:
		context.hud.update_status_line(OWNER, null)
		_set_locator(false, Vector2.ZERO, 0.0, "")
		return
	var distance := roundi(_flat(context.player.global_position, point))
	var throne := quest.revealed == THRONE_INDEX
	var lifetime := throne_lifetime_seconds if throne else tomb_lifetime_seconds
	var message: Dictionary
	if throne:
		message = LocText.msg("The King's Seal: {place}, {distance}m - awaken him",
			{"place": LocText.msg(place_name()), "distance": distance})
	else:
		message = LocText.msg("Royal tomb {number}/{total}: {place}, {distance}m",
			{"number": quest.opened_count() + 1, "total": RoyalTombQuest.TOMB_COUNT,
				"place": LocText.msg(place_name()), "distance": distance})
	context.hud.update_status_line(OWNER, message, clampf(site_left / maxf(lifetime, 0.001), 0.0, 1.0), STATUS_COLOR)
	var camera := get_viewport().get_camera_3d() if is_inside_tree() else null
	if camera != null and camera.is_inside_tree() and not camera.is_position_behind(point + Vector3.UP):
		_set_locator(true, camera.unproject_position(point + Vector3.UP), _flat(context.player.global_position, point),
			THRONE_LOCATOR if throne else TOMB_LOCATOR)
	else:
		_set_locator(false, Vector2.ZERO, 0.0, "")


func _set_locator(active: bool, screen_position: Vector2, distance: float, label: String) -> void:
	# The HUD's encounter site arrow (RunHUD.update_site_locator), when present.
	if context != null and context.hud != null and context.hud.has_method(&"update_site_locator"):
		context.hud.call(&"update_site_locator", active, screen_position, distance, label)


# ------------------------------------------------------------------ queries --

func is_site_visible(index: int) -> bool:
	if not _sites.has(index):
		return false
	var root: Node3D = (_sites[index] as Dictionary).root
	return is_instance_valid(root) and root.visible


func is_beam_visible(index: int) -> bool:
	if not _sites.has(index):
		return false
	var beam: Node3D = (_sites[index] as Dictionary).beam
	return is_instance_valid(beam) and beam.visible and is_site_visible(index)


func get_prompt(index: int) -> WorldPrompt:
	return (_sites[index] as Dictionary).prompt if _sites.has(index) else null


func get_hint_text(index: int) -> String:
	if not _sites.has(index):
		return ""
	var hint: Label3D = (_sites[index] as Dictionary).hint
	return hint.text if is_instance_valid(hint) and hint.visible else ""


func snapshot() -> Dictionary:
	var data := quest.snapshot() if quest != null else {}
	data.merge({"site_left": site_left, "confirm_left": confirm_left, "point": current_point(),
		"tomb_points": tomb_points.duplicate(), "throne_point": throne_point, "last_block": last_block,
		"placement_failures": placement_failures, "interactions": interactions, "refused": interactions_refused,
		"awaken_prompts": awaken_prompts, "awakenings": awakenings, "begin_refusals": begin_refusals,
		"retries": retries, "victories": victories, "fight_started": _fight_started,
		"retry_pending": _retry_pending, "closed": _closed})
	return data
