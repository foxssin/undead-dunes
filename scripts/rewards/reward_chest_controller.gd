class_name RewardChestController
extends Node

# ---------------------------------------------------------------------------
# RewardChestController: collectible REWARD chests of one run.
#
# A producer that completed something genuine (today: the scheduled Endless
# boss, the optional Thirsting Saint and the cistern trial) RESERVES a chest
# with request_chest(); the player OPENS it later with the existing
# `interact` action. The producer keeps its own facts (kills, milestones,
# achievements, unlocks, return gates) at completion; only the transferable
# benefits (bonus levels, Cures, the run-only second Cure slot) live in the
# chest. See docs in scripts/rewards/reward_chest_model.gd for the ledger.
#
# OWNS
#   model    RewardChestModel: reservation keys, reward snapshots, states
#   nodes    one visual per placed chest under "Chests" (the SAME Memory
#            Cache placeholder geometry, InsightDiscoveryField.CACHE_MODEL,
#            with meshes/materials shared by every chest of the run and never
#            mutated), one Label3D each, and ONE WorldPrompt (live interact
#            glyph + "Open") that is moved to the current target only
# USES (not owned): RunFlow, RunState (bonus levels, the second slot),
#   CureController (the Cure policy), AreaController (area id, bounds,
#   portal), the HUD (toasts), and two Arena callables: request_level_up and
#   reserved_points (portal, boss marker, oasis, Insight sites, chests).
#
# PRODUCER API (generic; future elite/finale rewards use the same call)
#   request_chest({"key": String, unique per genuine completion,
#                  "source": StringName, diagnostics only,
#                  "origin": Vector3, where the completion happened,
#                  "area": StringName (optional, default: current area),
#                  "reward": {"levels": int, "cures": int,
#                             "cure_source": StringName,
#                             "level_source": StringName (optional),
#                             "trial_claim": StringName (optional; see
#                             RewardChestModel TRIAL CLAIM),
#                             "boss_coins": int boss kill token (optional;
#                             see RewardChestModel BOSS COIN CLAIM)}})
#                  -> chest id or 0
#   Shared progression: a legacy "cure_slot" flag is dropped (no
#   run slot exists) and a legacy "insight_eligible" flag never qualifies a
#   level (Insight is the permanent shared node, docs/ARCHITECTURE.md "Shared progression").
#   The reward dictionary is validated and copied at once (per-chest owed
#   snapshot); a repeated key or an invalid/empty reward is refused. At the
#   per-area chest bound a reward is merged EXACTLY into the oldest unopened
#   chest (see RewardChestModel OVERFLOW): accepted benefits are never lost.
#
# PLACEMENT (bounded; no per-frame world scans; every READY chest is safe)
#   A reserved chest is placed on a later PLAYING frame while its area is the
#   current one: at most ONE chest and at most SAMPLES_PER_FRAME candidates
#   per frame. Pending chests of the area take turns (round robin by id), so
#   one hard-to-place chest never starves the others. One placement CYCLE:
#     preferred  MAX_PLACEMENT_FRAMES frames over deterministic rings
#                (PLACEMENT_RADII x PLACEMENT_ANGLES, start angle from the
#                chest id) around the completion point pulled to within
#                MAX_DROP_DISTANCE of the player, also KEEP_CLEAR from every
#                reserved point (portal, boss marker, oasis, Insight sites,
#                chests): the cosmetic spacing
#     relaxed    RELAXED_FRAMES frames over rings (RELAXED_RADII) around the
#                player's CURRENT position, without the cosmetic spacing
#                (only CHEST_SEPARATION from other chests)
#   Both phases require the SAME hard safety for every candidate: inside the
#   area bounds (WALL_MARGIN), PLAYER_CLEARANCE from the player, every spot
#   from which the chest opens outside the portal ring (portal radius +
#   INTERACT_RANGE + PORTAL_MARGIN), world floor at the expected height (one
#   ray, normal up) and no world obstacle such as a cactus or wall (one
#   sphere query on world layer 1). A cycle without a safe spot keeps the
#   reward RESERVED (PENDING, counted and hinted) and waits RETRY_SECONDS of
#   active play before the next cycle, which starts again from the player's
#   then current position (moving away from an obstruction, or its removal,
#   places it). Nothing is ever placed unsafely and nothing is paid unplaced.
#   Chests have no collision.
#
# INTERACTION (explicit; never on contact)
#   `interact` (E / Xbox A / PlayStation Cross by default, rebindable; the
#   world glyph follows the live binding and family) while PLAYING, not
#   suppressed, not typing and without GUI focus. The ONE target is the
#   nearest READY chest of the current area within INTERACT_RANGE (ties: the
#   lowest id). Arbitration with the other interactables uses the existing
#   rule "the first _unhandled_input owner that consumes the press wins": this
#   controller is composed LAST under Controllers, so it receives the press
#   before the Insight sites (Discovery) and authored encounters (Shelter)
#   and consumes it only when it opened a chest. One press therefore opens at
#   most one chest and never also opens another interactable.
#
# OPENING ORDER (one synchronous call per interaction, see _open)
#   1. model.begin_open(): ONE bounded payout (<= PAYOUT_LEVELS level, <=
#      PAYOUT_CURES Cure, the slot if owed) is removed from the owed reward
#      before anything happens; an emptied chest becomes OPENED
#   1b. REWARD PRESENTATION: begin_presentation(id) (the Arena's
#      RewardRevealController.reserve_chest) reserves the summary and enters
#      RunFlow REVEAL BEFORE any effect below, so nothing a payout triggers
#      (a healing Cure's mutation choice, the queued level-up) can open a
#      modal inside this transaction. It pays nothing. When it refuses (no
#      presenter, queue bound) the old compact toast below is used instead.
#   2. RETIRED (shared progression): the run-only second Cure slot does not exist;
#      nothing grants a slot here (a full pouch keeps its normal overflow)
#   3. bonus level(s) (RunState.grant_bonus_level; pending upgrade choices)
#   4. Cure(s) per source tag (CureController.grant_reward_cure: heal /
#      store / full -> one ground pickup)
#   4a. an owed TRIAL CLAIM (RewardChestModel; today only the Cistern chest)
#      through claim_trial (the Arena's ProgressRun.claim_trial_reward):
#      the run verifies the clear and the chest identity and credits FIXED
#      Coins / Skill Points once. Only the ACTUALLY credited amounts reach
#      the outcome ("coins", "points"), the toast and the reveal; a refused
#      claim (tainted / debug run, replay) shows nothing
#   4a'. owed BOSS COIN CLAIMS (RewardChestModel BOSS COIN CLAIM; Coin
#      rewards) through claim_boss_coins (the Arena's ProgressRun.
#      claim_boss_coins): the run verifies the boss token and this chest's
#      reservation key and credits the fixed 100 Coins once per claim (a
#      merged chest pays every original claim). Only the ACTUALLY credited
#      Coins reach the outcome ("boss_coins"), the toast and the reveal; a
#      refused claim (tainted run, closed window, replay) shows nothing
#   4b. an owed temporary blessing (RewardChestModel OWED BLESSING; today
#      only the identity encounter's chest) through the run's ONE blessing
#      owner (`grant_blessing`, OasisController.grant_blessing: same id
#      refreshes, another replaces). Before the claim the chest label names
#      the blessing and, live, which running blessing it would replace.
#   5. toast with the ACTUAL outcome (and "open it again" while the chest
#      still owes something), animation, `opened`, `changed`. While the
#      reveal presents it (1b) the toast and the claim chime are NOT played
#      (the reveal shows the same outcome with its own cues; no duplicate);
#      `opened` carries the outcome the reveal renders (plus "source",
#      "cure_details" with the real counts after each Cure, and the
#      blessing definition / the name of a replaced blessing)
#   6. request_level_up: the deferred upgrade modal (or the resume policy
#      after a mutation choice the heal may have opened) shows queued levels.
#      Under REVEAL this request is refused by the flow and the Arena's
#      single resume policy opens mutation / level-ups after Continue
#   A chest that still owes something (only possible after a merge) stays
#   READY; it cannot be opened again during its OPEN_SECONDS pulse, so input
#   spam cannot drain it in one burst. Every shipped bundle is one payout.
#
# FREEZE: everything visible (bob, open animation, hints, placement, portal
# hint) advances only from Arena.advance_frame (PLAYING) and, after a Timed
# Survival finale, Arena.advance_secured (RunFlow SECURED: no damage path
# runs there), so pause, upgrade, mutation, discovery, travel and result
# screens freeze it. Opening follows the same two states.
# PRODUCERS (Timed Survival events): the Timed Survival finale (key "timed_finale:<id>",
# the boss's earned Cure) and the Cursed Obelisk cohort (key
# "timed_obelisk", 1 bonus level + 1 Cure) use request_chest() unchanged.
# AREAS: chests belong to the area they were reserved in; other areas' chests
# are hidden and cannot be targeted. Travel keeps the model and nodes; a
# Restart frees everything with the arena.
# RETURN HINT: in a non-home area with an unopened chest the return portal
# caption names it (portal_caption) and approaching the portal shows ONE
# toast per approach, so the player can open it before the one-way return.
# ---------------------------------------------------------------------------

signal changed
signal opened(chest_id: int, outcome: Dictionary)

# The fixed boss-chest Coin amount (label line only; the run pays it).
const EconomyRules := preload("res://scripts/economy/meta_economy_rules.gd")
const INTERACT_RANGE := 2.6
const HINT_RANGE := 9.0
# LABEL LAYOUT: the content label and the Open prompt share ONE world anchor
# (PROMPT_HEIGHT above the chest). The label is bottom-aligned and lifted by
# a PIXEL offset in the common billboard plane, so its lowest line always
# starts LABEL_GAP above the prompt's top edge, whatever the camera tilt, and
# extra or longer translated lines only grow upwards, away from the prompt.
const PROMPT_HEIGHT := 2.1
const LABEL_PIXEL_SIZE := 0.01
const LABEL_GAP := 0.08
const PORTAL_HINT_RANGE := 7.0
const PORTAL_HINT_RESET := 12.0
const MAX_DROP_DISTANCE := 8.0
const PLACEMENT_RADII := [2.5, 3.5, 4.5, 5.5]
const PLACEMENT_ANGLES := 8
const SAMPLES_PER_FRAME := 12
# Preferred frames of one placement cycle (see PLACEMENT).
const MAX_PLACEMENT_FRAMES := 3
const RELAXED_RADII := [2.0, 3.0, 4.0]
const RELAXED_FRAMES := 2
const RETRY_SECONDS := 1.0
const CHEST_SEPARATION := 1.5
const WALL_MARGIN := 2.0
const PLAYER_CLEARANCE := 1.6
const KEEP_CLEAR := 4.0
const PORTAL_MARGIN := 0.5
const GOLDEN_ANGLE := 2.399963
const WORLD_MASK := 1
const PROBE_RADIUS := 0.9
const PROBE_HEIGHT := 1.05
const RAY_UP := 2.5
const RAY_DOWN := 2.5
const MAX_FLOOR_STEP := 0.6
const OPEN_SECONDS := 0.6
const BOB_HEIGHT := 0.05
# Reward tint of the shared Memory Cache geometry (body, band).
const PART_COLORS := [Color(0.95, 0.62, 0.25, 0.85), Color(1.0, 0.88, 0.5, 0.95)]
const LABEL_COLOR := Color(1.0, 0.86, 0.55)

var flow: RunFlow
var run_state: RunState
var player: Node3D
var areas: AreaController
var cures: CureController
var hud: Control
# func(): opens queued level-ups if the flow allows it (Arena.check_level_up).
var request_level_up: Callable
# func() -> Array: points new chests keep clear of (Arena._reserved_points).
var reserved_points_provider: Callable
# func(definition: BlessingDefinition) -> StringName: the run's ONE blessing
# owner (OasisController.grant_blessing), used only for an owed blessing.
var grant_blessing: Callable
# READ-ONLY view of the blessing slot (label replacement line only).
var blessing_view: BlessingState
# func(chest_id: int) -> bool: OPENING ORDER 1b (RewardRevealController.
# reserve_chest). Unset (tests, alternative arenas) = the compact toast path.
var begin_presentation: Callable
# func(trial: StringName, chest_key: String) -> Dictionary: OPENING ORDER 4a
# (Arena -> ProgressRun.claim_trial_reward). Unset = no currency is paid.
var claim_trial: Callable
# Diagnostics: trial claims credited / refused at opening.
var trial_claims_credited: int = 0
var trial_claims_refused: int = 0
# func(event_token: int, chest_key: String) -> Dictionary: OPENING ORDER 4a'
# (Arena -> ProgressRun.claim_boss_coins). Unset = no boss Coins are paid.
var claim_boss_coins: Callable
# Diagnostics: boss Coin claims credited / refused at opening.
var boss_coin_claims_credited: int = 0
var boss_coin_claims_refused: int = 0
# Openings whose outcome was handed to the reveal instead of a toast.
var presented_openings: int = 0
var model := RewardChestModel.new()
# RunModePolicy.optional_events (Arena): Timed Survival shows no Insight hint.
var insight_offers_enabled := true
var area: StringName = &""
var bounds := Rect2()

var _root: Node3D
var _prompt: WorldPrompt
var _nodes: Dictionary = {}
var _opening: Dictionary = {}
var _target_id: int = 0
var _clock: float = 0.0
var _portal_hint_armed := true
var _closed := false
# Id of the pending chest tried last (round robin, see PLACEMENT).
var _place_cursor: int = 0
var _meshes: Array[Mesh] = []
var _materials: Array[Material] = []
var _ray: PhysicsRayQueryParameters3D
var _probe: PhysicsShapeQueryParameters3D

# Diagnostics (validation and the debug inspector; never read by gameplay).
var placements: int = 0
var placement_samples: int = 0
var relaxed_placements: int = 0
var placement_deferrals: int = 0
var opens: int = 0
var open_refusals: int = 0
var portal_hints: int = 0
var blessings_granted: int = 0
var blessings_unpaid: int = 0


func setup(run_flow: RunFlow, state: RunState, actor: Node3D, area_controller: AreaController,
		cure_controller: CureController, run_hud: Control, level_up: Callable, reserved: Callable,
		blessing_grant: Callable = Callable(), blessing_slot: BlessingState = null) -> void:
	flow = run_flow
	run_state = state
	player = actor
	areas = area_controller
	cures = cure_controller
	hud = run_hud
	request_level_up = level_up
	reserved_points_provider = reserved
	grant_blessing = blessing_grant
	blessing_view = blessing_slot
	_root = Node3D.new()
	_root.name = "Chests"
	add_child(_root)
	# Shared, immutable visual resources of this run (never edited later).
	for index in range(InsightDiscoveryField.CACHE_MODEL.size()):
		var part: Array = InsightDiscoveryField.CACHE_MODEL[index]
		var box := BoxMesh.new()
		box.size = part[0]
		_meshes.append(box)
		var material := StandardMaterial3D.new()
		material.albedo_color = PART_COLORS[mini(index, PART_COLORS.size() - 1)]
		material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		_materials.append(material)
	_prompt = WorldPrompt.new()
	_prompt.name = "OpenPrompt"
	_prompt.verb = LocText.mark("combat.open")
	_prompt.visible = false
	_root.add_child(_prompt)
	_ray = PhysicsRayQueryParameters3D.new()
	_ray.collision_mask = WORLD_MASK
	_probe = PhysicsShapeQueryParameters3D.new()
	var sphere := SphereShape3D.new()
	sphere.radius = PROBE_RADIUS
	_probe.shape = sphere
	_probe.collision_mask = WORLD_MASK


# ---------------------------------------------------------------- producers --

func request_chest(spec: Dictionary) -> int:
	# See PRODUCER API. Reservation only: nothing is paid here.
	if _closed or run_state == null or run_state.expired:
		return 0
	var origin: Variant = spec.get("origin", null)
	var reward: Variant = spec.get("reward", {})
	if not (origin is Vector3) or not (reward is Dictionary):
		return 0
	var target_area := StringName(spec.get("area", area))
	if target_area == &"":
		target_area = area
	var id := model.reserve(String(spec.get("key", "")), StringName(spec.get("source", &"")), target_area,
		origin, reward)
	if id > 0:
		changed.emit()
	return id


# ---------------------------------------------------------------- per frame --

func advance(delta: float) -> void:
	# Arena.advance_frame (PLAYING) or Arena.advance_secured (SECURED); see FREEZE.
	if _closed or flow == null or not flow.allows_world_interaction() or not is_finite(delta) or delta < 0.0:
		return
	_clock += delta
	_place_pending(delta)
	_animate(delta)
	_refresh_presentation()
	_update_portal_hint()


func set_area_context(area_id: StringName, area_bounds: Rect2) -> void:
	area = area_id
	bounds = area_bounds
	for id: int in _nodes:
		(_nodes[id] as Node3D).visible = _record_area(id) == area
	_target_id = 0
	if _prompt != null:
		_prompt.visible = false
	_portal_hint_armed = true


func cancel_for_result() -> void:
	# A result is terminal: no prompt, no hint, no further reservation/opening.
	_closed = true
	_target_id = 0
	if _prompt != null:
		_prompt.visible = false
	for id: int in _nodes:
		var label := (_nodes[id] as Node3D).get_node_or_null(^"Hint") as Label3D
		if label != null:
			label.visible = false


# -------------------------------------------------------------- interaction --

func _unhandled_input(event: InputEvent) -> void:
	# The deliberate `interact` action, exactly like Insight sites and the
	# Shelter: echoes and a button still held from closing a modal are ignored.
	if event.is_echo() or not event.is_action_pressed(&"interact"):
		return
	if GameInput.is_suppressed(&"interact"):
		return
	if try_open():
		get_viewport().set_input_as_handled()


func try_open() -> bool:
	# The single opening entry point (input and validation use the same path).
	# PLAYING, or the Timed Survival SECURED finale phase (RunFlow); every
	# modal, pause, travel, transition and result refuses.
	if _closed or flow == null or not flow.allows_world_interaction() or run_state.expired:
		open_refusals += 1
		return false
	# Typing into the debug console or a focused GUI control owns the press.
	# (The debug pointer block is about mouse aiming; interact is a button.)
	if player.debug_typing or get_viewport().gui_get_focus_owner() != null:
		open_refusals += 1
		return false
	var id := select_target()
	if id <= 0:
		return false
	return _open(id)


func select_target() -> int:
	# The deterministic eligible target (see INTERACTION).
	if not is_instance_valid(player):
		return 0
	var best := 0
	var best_distance := INTERACT_RANGE + 0.00001
	for record in model.records():
		if int(record.state) != RewardChestModel.State.READY or StringName(record.area) != area:
			continue
		var id := int(record.id)
		var node: Node3D = _nodes.get(id, null)
		if node == null or not node.is_visible_in_tree() or _opening.has(id):
			continue
		var distance := _flat_distance(record.point, player.global_position)
		if distance < best_distance:
			best_distance = distance
			best = id
	return best


func _open(id: int) -> bool:
	var record := model.get_record(id)
	if record.is_empty():
		return false
	# A chest still pulsing from its last payout cannot pay again yet (a
	# duplicate same-frame call or input burst never drains a merged chest).
	if _opening.has(id):
		open_refusals += 1
		return false
	# 1. Take ONE bounded payout out of the owed reward BEFORE any effect,
	#    signal or modal callback (see RewardChestModel PAYOUT).
	var payout := model.begin_open(id)
	if payout.is_empty():
		open_refusals += 1
		return false
	# 1b. Reserve the reveal (enters REVEAL) BEFORE any effect (see OPENING
	#     ORDER). It pays nothing; a refusal keeps the compact toast path.
	var presenting := false
	if begin_presentation.is_valid():
		presenting = bool(begin_presentation.call(id))
	var point: Vector3 = record.point
	var lines: Array = [LocText.msg("combat.reward_chest_opened")]
	var outcome := {"id": id, "slot": false, "levels": 0, "xp": 0, "cures": [], "sources": [],
		"remaining": bool(payout.get("remaining", false)), "source": StringName(record.get("source", &"")),
		"cure_details": [], "presented": presenting, "coins": 0, "points": 0, "boss_coins": 0}
	# 2. (Retired run slot: nothing is granted; "slot" stays false.)
	# 3. Bonus level(s) (<= PAYOUT_LEVELS; one upgrade choice each), each
	#    queued with the provenance its producer declared (RewardChestModel
	#    LEVEL PROVENANCE; RunState decides the Insight flag fail-closed).
	var levels := 0
	var provenance: Array = payout.get("level_provenance", [])
	for index in range(int(payout.get("levels", 0))):
		var entry: Dictionary = provenance[index] if index < provenance.size() else {}
		var earned := run_state.grant_bonus_level(StringName(entry.get("source", RewardChestModel.DEFAULT_LEVEL_SOURCE)),
			entry.get("insight", false) == true)
		if earned > 0:
			levels += 1
			outcome.xp = int(outcome.xp) + earned
	outcome.levels = levels
	if levels == 1:
		lines.append(LocText.msg("combat.bonus_level_gained"))
	elif levels > 1:
		lines.append(LocText.msg("combat.count_bonus_levels_gained", {"count": levels}))
	# 4. Cure(s) (<= PAYOUT_CURES) through the existing policy, each with the
	#    source tag it was earned under; the ACTUAL result is reported.
	var results: Array = []
	var paid_sources: Array = []
	var details: Array = []
	var by_source: Dictionary = payout.get("cure_sources", {})
	for source: StringName in CureEconomyModel.SOURCES:
		for _cure in range(int(by_source.get(source, 0))):
			var result := cures.grant_reward_cure(point, source)
			results.append(result)
			paid_sources.append(source)
			# The REAL pouch state right after this Cure (reveal cards).
			details.append({"result": result, "cures": run_state.cures, "capacity": run_state.get_capacity()})
			if result == RunState.PICKUP_HEALED:
				lines.append(LocText.msg("combat.cure_cleansed_your_infection"))
			elif result == RunState.PICKUP_STORED:
				lines.append(LocText.msg("combat.cure_stored_cures_capacity",
					{"cures": run_state.cures, "capacity": run_state.get_capacity()}))
			elif result == RunState.PICKUP_FULL:
				# Healthy and full: say so explicitly (never imply it was stored).
				lines.append(LocText.msg("combat.cure_pouch_full_cures_capacity",
					{"cures": run_state.cures, "capacity": run_state.get_capacity()}))
	outcome.cures = results
	outcome.sources = paid_sources
	outcome.cure_details = details
	# 4a. Owed trial claims (already removed from the ledger by begin_open):
	#     the run decides and credits; only actual amounts are shown.
	for raw_claim: Variant in payout.get("trial_claims", []):
		if not (raw_claim is Dictionary):
			continue
		var claim: Dictionary = raw_claim
		var credited: Dictionary = {}
		if claim_trial.is_valid():
			var answer: Variant = claim_trial.call(StringName(claim.get("trial", &"")), String(claim.get("key", "")))
			if answer is Dictionary:
				credited = answer
		if bool(credited.get("ok", false)):
			trial_claims_credited += 1
			outcome.coins = int(outcome.coins) + int(credited.get("coins", 0))
			outcome.points = int(outcome.points) + int(credited.get("points", 0))
		else:
			trial_claims_refused += 1
	if int(outcome.coins) > 0 or int(outcome.points) > 0:
		lines.append(LocText.msg("shared.plus_coins_coins_points_skill",
			{"coins": int(outcome.coins), "points": int(outcome.points)}))
	# 4a'. Owed boss Coin claims (already removed from the ledger by
	#      begin_open): the run verifies token + key; only credited Coins show.
	for raw_coin: Variant in payout.get("coin_claims", []):
		if not (raw_coin is Dictionary):
			continue
		var coin_claim: Dictionary = raw_coin
		var answer: Dictionary = {}
		if claim_boss_coins.is_valid():
			var reply: Variant = claim_boss_coins.call(int(coin_claim.get("token", 0)), String(coin_claim.get("key", "")))
			if reply is Dictionary:
				answer = reply
		if bool(answer.get("ok", false)) and int(answer.get("coins", 0)) > 0:
			boss_coin_claims_credited += 1
			outcome.boss_coins = int(outcome.boss_coins) + int(answer.get("coins", 0))
		else:
			boss_coin_claims_refused += 1
	if int(outcome.boss_coins) > 0:
		lines.append(LocText.msg("shared.plus_coins_coins", {"coins": int(outcome.boss_coins)}))
	# 4b. An owed blessing (already removed from the ledger by begin_open)
	#     through the run's one blessing owner (see OPENING ORDER).
	outcome["blessing"] = &""
	outcome["blessing_result"] = &""
	outcome["blessing_definition"] = null
	outcome["blessing_replaced"] = ""
	var owed_blessing: Variant = payout.get("blessing", null)
	if owed_blessing is BlessingDefinition:
		var blessing := owed_blessing as BlessingDefinition
		# Which running blessing this grant may replace (reveal text only).
		var replaced := ""
		if blessing_view != null and blessing_view.is_active() and blessing_view.get_active_id() != blessing.id:
			replaced = blessing_view.active.display_name
		var granted := BlessingState.RESULT_REJECTED
		if grant_blessing.is_valid():
			granted = StringName(grant_blessing.call(blessing))
		outcome.blessing = blessing.id
		outcome.blessing_result = granted
		outcome.blessing_definition = blessing
		outcome.blessing_replaced = replaced if granted == BlessingState.RESULT_REPLACED else ""
		if granted == BlessingState.RESULT_REJECTED:
			blessings_unpaid += 1
		else:
			blessings_granted += 1
			# The reveal's own cues confirm it while presenting (no layering).
			if not presenting:
				GameAudio.play_sfx(&"blessing_gain")
			lines.append(LocText.msg("toast.blessing_effect", {"blessing": LocText.msg(blessing.display_name),
				"effect": blessing.describe_effect_msg()}))
	if bool(outcome.remaining):
		lines.append(LocText.msg("combat.more_rewards_remain_in_this"))
	# 5. Presentation (frozen with the run like every other visual).
	_opening[id] = OPEN_SECONDS
	if _target_id == id:
		_target_id = 0
	_prompt.visible = false
	var node: Node3D = _nodes.get(id, null)
	if node != null:
		var label := node.get_node_or_null(^"Hint") as Label3D
		if label != null:
			label.visible = false
	opens += 1
	if presenting:
		# The reveal shows this exact outcome (see OPENING ORDER 5).
		presented_openings += 1
	else:
		GameAudio.play_sfx(&"insight_claim")
		hud.show_toast(lines)
	changed.emit()
	opened.emit(id, outcome)
	# 6. Queued levels open through the ordinary deferred modal policy.
	if request_level_up.is_valid():
		request_level_up.call()
	return true


# ------------------------------------------------------------------ queries --

func unopened_in_current_area() -> int:
	return model.live_count(area) if area != &"" else 0


func reserved_points() -> Array[Vector3]:
	# Placed, unopened chests of the CURRENT area (other placements keep clear).
	var points: Array[Vector3] = []
	for record in model.records():
		if int(record.state) == RewardChestModel.State.READY and StringName(record.area) == area \
				and record.point is Vector3:
			points.append(record.point)
	return points


func portal_caption() -> String:
	# Source message for the current portal while leaving would strand an
	# unopened chest in a non-home area (see RETURN HINT); "" otherwise.
	if _closed or areas == null or areas.model == null or area == areas.model.home_area:
		return ""
	return LocText.mark("combat.return_reward_chest_unopened") if unopened_in_current_area() > 0 else ""


func get_chest_point(id: int) -> Variant:
	var record := model.get_record(id)
	if record.is_empty() or not (record.point is Vector3):
		return null
	return record.point


func get_chest_node(id: int) -> Node3D:
	return _nodes.get(id, null)


func get_prompt() -> WorldPrompt:
	return _prompt


func get_target_id() -> int:
	return _target_id


func insight_qualifies(id: int) -> bool:
	# Shared progression: no chest level is Insight-qualifying
	# (RunState INSIGHT_CHOICE_SOURCES is empty), so this stays false and
	# the "+1 Insight" chest label line is retired. Kept for older callers.
	if run_state == null or not insight_offers_enabled:
		return false
	for entry: Dictionary in model.provenance_of(id):
		if bool(entry.get("insight", false)) and RunState.INSIGHT_CHOICE_SOURCES.has(StringName(entry.get("source", &""))):
			return true
	return false


static func describe(reward: Dictionary) -> Array:
	# Content lines (LocText descriptors) for the world label and previews.
	var lines: Array = []
	var levels := int(reward.get("levels", 0))
	if levels == 1:
		lines.append(LocText.msg("combat.bonus_level"))
	elif levels > 1:
		lines.append(LocText.msg("combat.count_bonus_levels", {"count": levels}))
	var count := int(reward.get("cures", 0))
	if count == 1:
		lines.append(LocText.msg("combat.cure"))
	elif count > 1:
		lines.append(LocText.msg("combat.count_cures", {"count": count}))
	# (Shared progression: the retired run Cure slot is never owed, so never listed.)
	return lines


static func describe_coin_claims(claims: int) -> Array:
	# The owed boss Coins as a label line (LocText descriptor): the fixed
	# amount per claim; [] when the chest owes none. What opening ACTUALLY
	# credits is reported separately (outcome "boss_coins").
	if claims <= 0:
		return []
	return [LocText.msg("shared.coins_coins", {"coins": claims * EconomyRules.BOSS_CHEST_COINS})]


static func describe_blessing(blessing: BlessingDefinition, slot: BlessingState) -> Array:
	# The owed blessing's label lines (LocText descriptors): its effect and,
	# while another blessing runs, what opening the chest replaces (the
	# shared slot's own wording, live). [] when nothing is owed.
	var lines: Array = []
	if blessing == null:
		return lines
	lines.append(LocText.msg("toast.blessing_effect", {"blessing": LocText.msg(blessing.display_name),
		"effect": blessing.describe_effect_msg()}))
	if slot != null and slot.is_active():
		var replacement := slot.replacement_msg(blessing)
		if not replacement.is_empty():
			lines.append(replacement)
	return lines


func snapshot() -> Dictionary:
	var data := model.snapshot()
	data["area"] = area
	data["nodes"] = _nodes.size()
	data["opening"] = _opening.size()
	data["target"] = _target_id
	data["placements"] = placements
	data["placement_samples"] = placement_samples
	data["relaxed_placements"] = relaxed_placements
	data["placement_deferrals"] = placement_deferrals
	data["opens"] = opens
	data["open_refusals"] = open_refusals
	data["portal_hints"] = portal_hints
	data["presented_openings"] = presented_openings
	data["trial_claims_credited"] = trial_claims_credited
	data["trial_claims_refused"] = trial_claims_refused
	data["boss_coin_claims_credited"] = boss_coin_claims_credited
	data["boss_coin_claims_refused"] = boss_coin_claims_refused
	data["closed"] = _closed
	return data


# ---------------------------------------------------------------- placement --

func _place_pending(delta: float) -> void:
	# At most ONE pending chest of the current area per frame (see PLACEMENT).
	# The loop only visits the bounded live records (<= MAX_LIVE_PER_AREA per
	# area); a chest waiting between cycles is aged, not tried.
	var chosen: Dictionary = {}
	var first_ready: Dictionary = {}
	for record in model.records():
		if int(record.state) != RewardChestModel.State.PENDING or StringName(record.area) != area:
			continue
		var wait := float(record.wait)
		if wait > 0.0:
			record.wait = maxf(0.0, wait - delta)
			continue
		if first_ready.is_empty():
			first_ready = record
		if chosen.is_empty() and int(record.id) > _place_cursor:
			chosen = record
	if chosen.is_empty():
		chosen = first_ready
	if chosen.is_empty():
		return
	var id := int(chosen.id)
	_place_cursor = id
	var attempt := model.note_attempt(id) - 1
	var relaxed := attempt >= MAX_PLACEMENT_FRAMES
	var point: Variant = null
	if relaxed:
		point = _search_relaxed(chosen, attempt - MAX_PLACEMENT_FRAMES)
	else:
		point = _search_preferred(chosen, attempt)
	if point is Vector3 and model.mark_placed(id, point, relaxed):
		placements += 1
		if relaxed:
			relaxed_placements += 1
		_build_node(id, point)
		changed.emit()
	elif attempt + 1 >= MAX_PLACEMENT_FRAMES + RELAXED_FRAMES:
		# No safe spot this cycle: stay reserved, try again later.
		model.defer_placement(id, RETRY_SECONDS)
		placement_deferrals += 1


func _search_preferred(record: Dictionary, attempt: int) -> Variant:
	# Rings around the completion point, with the cosmetic reserved spacing.
	var anchor := _anchor(record.origin)
	var reserved := _reserved()
	var total: int = PLACEMENT_RADII.size() * PLACEMENT_ANGLES
	var start := float(int(record.id)) * GOLDEN_ANGLE
	for step in range(SAMPLES_PER_FRAME):
		var index := attempt * SAMPLES_PER_FRAME + step
		if index >= total:
			break
		var ring := floori(float(index) / float(PLACEMENT_ANGLES))
		var candidate := _ring_point(anchor, PLACEMENT_RADII[ring], start, index, ring)
		placement_samples += 1
		if not _candidate_safe(candidate) or not _spaced(candidate, reserved, KEEP_CLEAR):
			continue
		var grounded: Variant = _grounded(candidate)
		if grounded is Vector3:
			return grounded
	return null


func _search_relaxed(record: Dictionary, attempt: int) -> Variant:
	# Rings around the player's CURRENT position; only the hard safety plus a
	# small separation from other chests (the cosmetic spacing is dropped).
	var feet := player.global_position
	var anchor := AreaBounds.clamp_point(bounds, feet, WALL_MARGIN) if AreaBounds.is_bounded(bounds) else feet
	anchor.y = feet.y
	var chests: Array = reserved_points()
	var total: int = RELAXED_RADII.size() * PLACEMENT_ANGLES
	var start := float(int(record.id)) * GOLDEN_ANGLE + 0.25
	for step in range(SAMPLES_PER_FRAME):
		var index := attempt * SAMPLES_PER_FRAME + step
		if index >= total:
			break
		var ring := floori(float(index) / float(PLACEMENT_ANGLES))
		var candidate := _ring_point(anchor, RELAXED_RADII[ring], start, index, ring)
		placement_samples += 1
		if not _candidate_safe(candidate) or not _spaced(candidate, chests, CHEST_SEPARATION):
			continue
		var grounded: Variant = _grounded(candidate)
		if grounded is Vector3:
			return grounded
	return null


static func _ring_point(anchor: Vector3, radius: float, start: float, index: int, ring: int) -> Vector3:
	var slot := index % PLACEMENT_ANGLES
	var angle := start + TAU * (float(slot) + 0.5 * float(ring % 2)) / float(PLACEMENT_ANGLES)
	return Vector3(anchor.x + cos(angle) * radius, anchor.y, anchor.z + sin(angle) * radius)


func _anchor(origin: Vector3) -> Vector3:
	# The completion point pulled to within MAX_DROP_DISTANCE of the player
	# (on screen) and inside the walls.
	var feet := player.global_position
	var offset := Vector3(origin.x - feet.x, 0.0, origin.z - feet.z)
	if offset.length() > MAX_DROP_DISTANCE:
		offset = offset.normalized() * MAX_DROP_DISTANCE
	var anchor := Vector3(feet.x + offset.x, feet.y, feet.z + offset.z)
	if AreaBounds.is_bounded(bounds):
		anchor = AreaBounds.clamp_point(bounds, anchor, WALL_MARGIN)
	return anchor


func _reserved() -> Array:
	if reserved_points_provider.is_valid():
		var points: Variant = reserved_points_provider.call()
		if points is Array:
			return points
	return reserved_points()


func _candidate_safe(candidate: Vector3) -> bool:
	# The HARD constraints of every placement (the physics ones follow in
	# _grounded): inside the room, out of portal reach, not on the player.
	return _room_and_portal_ok(candidate) \
		and _flat_distance(candidate, player.global_position) >= PLAYER_CLEARANCE


func _room_and_portal_ok(point: Vector3) -> bool:
	if not AreaBounds.contains(bounds, point, WALL_MARGIN):
		return false
	# Every spot from which the chest can be opened lies OUTSIDE the portal
	# ring, so opening it never also stands the player in a travel channel.
	var portal: Variant = areas.get_portal_point() if areas != null else null
	if portal is Vector3 and areas.model != null and _flat_distance(point, portal) \
			< areas.model.rules.portal_radius + INTERACT_RANGE + PORTAL_MARGIN:
		return false
	return true


static func _spaced(candidate: Vector3, points: Array, distance: float) -> bool:
	for other: Variant in points:
		if other is Vector3 and _flat_distance(candidate, other) < distance:
			return false
	return true


func is_safe_point(point: Vector3) -> bool:
	# Validation query for a placed chest: inside the room, out of portal
	# reach, on world floor and free of world obstacles right now.
	return _room_and_portal_ok(point) and _grounded(point) is Vector3


func _grounded(candidate: Vector3) -> Variant:
	# One floor ray and one obstacle probe on world layer 1 (placement time
	# only). Without a physics world the bounds checks alone decide.
	var space: PhysicsDirectSpaceState3D = null
	if player.is_inside_tree() and player.get_world_3d() != null:
		space = player.get_world_3d().direct_space_state
	if space == null:
		return candidate
	_ray.from = candidate + Vector3(0.0, RAY_UP, 0.0)
	_ray.to = candidate - Vector3(0.0, RAY_DOWN, 0.0)
	var hit := space.intersect_ray(_ray)
	if hit.is_empty():
		return null
	var normal: Vector3 = hit.get("normal", Vector3.ZERO)
	var ground: Vector3 = hit.get("position", candidate)
	# A cactus top or a wall ledge is not the floor the player walks on.
	if normal.y < 0.7 or absf(ground.y - candidate.y) > MAX_FLOOR_STEP:
		return null
	_probe.transform = Transform3D(Basis.IDENTITY, ground + Vector3(0.0, PROBE_HEIGHT, 0.0))
	if not space.intersect_shape(_probe, 1).is_empty():
		return null
	return ground


# ------------------------------------------------------------- presentation --

func _build_node(id: int, point: Vector3) -> void:
	var node := Node3D.new()
	node.name = "Chest%d" % id
	_root.add_child(node)
	node.global_position = point
	node.visible = _record_area(id) == area
	var body := Node3D.new()
	body.name = "Model"
	node.add_child(body)
	for index in range(_meshes.size()):
		var part: Array = InsightDiscoveryField.CACHE_MODEL[index]
		var visual := MeshInstance3D.new()
		visual.mesh = _meshes[index]
		visual.material_override = _materials[index]
		visual.position = part[1]
		visual.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		body.add_child(visual)
	var label := Label3D.new()
	label.name = "Hint"
	label.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	# See LABEL LAYOUT: same anchor as the prompt, text above its top edge.
	label.position.y = PROMPT_HEIGHT
	label.pixel_size = LABEL_PIXEL_SIZE
	label.vertical_alignment = VERTICAL_ALIGNMENT_BOTTOM
	label.offset = Vector2(0.0, (WorldPrompt.half_height() + LABEL_GAP) / LABEL_PIXEL_SIZE)
	label.font_size = 28
	label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	label.modulate = LABEL_COLOR
	label.visible = false
	node.add_child(label)
	_nodes[id] = node


func _animate(delta: float) -> void:
	for id: int in _opening.keys():
		var remaining := float(_opening[id]) - delta
		var node: Node3D = _nodes.get(id, null)
		# A chest that still owes something (merged) only pulses and stays.
		var record := model.get_record(id)
		var stays := not record.is_empty() and int(record.state) == RewardChestModel.State.READY
		if remaining <= 0.0:
			_opening.erase(id)
			if stays:
				if node != null:
					var settled := node.get_node(^"Model") as Node3D
					settled.scale = Vector3.ONE
					settled.position.y = 0.0
				continue
			if node != null:
				_root.remove_child(node)
				node.queue_free()
				_nodes.erase(id)
			model.prune(id)
			continue
		_opening[id] = remaining
		if node != null:
			var body := node.get_node(^"Model") as Node3D
			var progress := 1.0 - remaining / OPEN_SECONDS
			if stays:
				body.scale = Vector3.ONE * (1.0 + 0.25 * sin(progress * PI))
				body.position.y = 0.2 * sin(progress * PI)
			else:
				body.scale = Vector3.ONE * maxf(0.05, 1.0 + 0.3 * progress - 1.25 * progress * progress)
				body.position.y = 0.4 * progress
	for id: int in _nodes:
		if _opening.has(id):
			continue
		var node: Node3D = _nodes[id]
		if node.visible:
			(node.get_node(^"Model") as Node3D).position.y = BOB_HEIGHT * sin(_clock * 2.2 + float(id))


func _refresh_presentation() -> void:
	_target_id = select_target()
	for id: int in _nodes:
		var node: Node3D = _nodes[id]
		var label := node.get_node(^"Hint") as Label3D
		if not node.visible or _opening.has(id):
			label.visible = false
			continue
		var distance := _flat_distance(node.global_position, player.global_position)
		label.visible = distance <= HINT_RANGE
		if label.visible:
			var text := LocText.translate("combat.reward_chest")
			var content_lines := describe(model.reward_of(id))
			content_lines.append_array(describe_coin_claims(model.coin_claims_of(id).size()))
			content_lines.append_array(describe_blessing(model.blessing_of(id), blessing_view))
			var content := LocText.render(content_lines)
			if not content.is_empty():
				text += "\n" + content
			if label.text != text:
				label.text = text
	_prompt.visible = _target_id > 0
	if _target_id > 0:
		_prompt.global_position = (_nodes[_target_id] as Node3D).global_position + Vector3(0.0, PROMPT_HEIGHT, 0.0)


func _update_portal_hint() -> void:
	if areas == null or areas.model == null or area == areas.model.home_area or unopened_in_current_area() <= 0:
		_portal_hint_armed = true
		return
	var distance := areas.get_distance_to_portal()
	if distance < 0.0:
		return
	if distance <= PORTAL_HINT_RANGE and _portal_hint_armed:
		_portal_hint_armed = false
		portal_hints += 1
		hud.show_toast(LocText.msg("combat.unopened_reward_chest_remains_here"))
	elif distance > PORTAL_HINT_RESET:
		_portal_hint_armed = true


# ---------------------------------------------------------------- internals --

func _record_area(id: int) -> StringName:
	var record := model.get_record(id)
	return StringName(record.area) if not record.is_empty() else &""


static func _flat_distance(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()
