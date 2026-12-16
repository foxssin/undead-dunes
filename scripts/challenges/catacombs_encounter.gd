extends "res://scripts/challenges/necropolis_site_encounter.gd"

# ---------------------------------------------------------------------------
# CatacombsEncounter: the optional NECROPOLIS CATACOMBS trial (Endless only;
# scenes/encounters/catacombs_encounter.tscn, listed in the Necropolis
# MapDefinition.encounters). The shared site life (EncounterTimer on the run
# clock, the run's EncounterSpacing, placement on the loop roads away from
# every reserved event space, beam, HUD line, `interact` prompt, expiry and
# re-arming) is NecropolisSiteEncounter; this script adds the descent, the
# trial below and the way back.
#
# HOST: bound only where its area_id (the Necropolis home) exists in the
# run's AreaController. There it registers its destination (the exported
# AreaDefinition, data/areas/catacombs.tres) as one more area of THIS run.
# Any other world never registers it, never reveals and never ticks.
#
# TIMING: ODDS on the run clock from 210 s, one roll per 30 eligible s,
# 30 % + 15 points per miss, certain at 420 s; its own stream. The shared
# spacing keeps it apart from the Cursed Sarcophagus and the Soul Altar. The
# reveal waits (boss_due) while a regular boss is due within the trial window
# (intro + trial + BOSS_ENTRY_MARGIN), so the stairs never appear unusable.
#
# ENTRY (the crypt_stairs.tscn site): a deliberate `interact` press in reach,
# from PLAYING only. The base use blockers apply (a boss event or live boss,
# another encounter's activity such as a marching procession or a guardian
# fight); this site adds: a regular boss due before the trial could end
# (the stairs wait meanwhile; their lifetime pauses while blocked). The safe
# return point (beside the stairs, off every solid footprint) is computed
# first, then EncounterContext.request_travel starts the run's real
# AREA_TRAVEL sequence to the Catacombs. A refused request changes nothing.
#
# TRIAL (the Catacombs area only; Arena PLAYING frames only, so pause, menus,
# level-ups, reveals and the travel fade freeze every clock)
#   INTRO   INTRO_SECONDS; nothing spawns
#   ACTIVE  TRIAL_SECONDS of survival in STAGES (one wave each, announced):
#           ordinary arrivals (Walkers, then Runners) refill to the wave's
#           live target, one per SPAWN_INTERVAL and at most MAX_PER_FRAME,
#           never more than MAX_TRIAL_SPAWNS in total; Demi-mutated Reapers
#           (bound to the room) up to the wave's cap, one per REAPER_INTERVAL;
#           from the third wave ONE Necromancer at most, whose telegraphed
#           graves raise at most four reward-free Walkers at a time (a
#           private NecromancerController with the capped plan
#           data/enemies/catacombs_necromancer_plan.tres and its own RNG
#           stream). Every arrival comes through SpawnDirector.spawn_definition
#           (off-screen, inside the walls, off solid scenery, the hard cap
#           respected) with the director's health curve and XP policy, so a
#           genuine kill is an ordinary rewarded kill.
#   CLEARED the clock ran out: pending graves end, nothing more spawns, and
#           the way back is requested at once (retried while refused)
# While the trial is committed (from the descent to the return) the run's
# ordinary schedule is off in the room, the regular boss director waits
# (allows_boss_advance), and activity_block_reason holds the world's
# procession horde, Necromancers, Demi-Reapers and every other site.
#
# RETURN: the same scripted travel back to the Necropolis, landing on the
# safe point beside the stairs. Travel clears every Catacombs actor, bullet
# and hazard. On arrival the verified clear reserves exactly ONE reward chest
# beside the player (the trial claim RewardChestModel.TRIAL_CATACOMBS: 100
# Coins and 2 Skill Points through the run's ProgressRun, paid only when the
# chest is opened, never for a tainted run), commits MILESTONE_ID once,
# restores the ordinary schedule, and the site is spent (spacing released).
#
# DEATH / RESULT / RESTART: on_run_result closes everything (graves cancelled,
# status line cleared, spacing released); no chest, claim or milestone exists
# for an unfinished trial. A Restart frees the whole arena with this node.
# A failed load of the Catacombs scene rolls the travel back and closes the
# destination for the run: the site is spent with a toast, never retried.
# ---------------------------------------------------------------------------

const NecromancerControllerScript := preload("res://scripts/director/necromancer_controller.gd")

enum Trial { NONE, DESCENDING, INTRO, ACTIVE, CLEARED, RETURNING, DONE, ABORTED }

const MILESTONE_ID := &"catacombs_trial_cleared"
const CHEST_KEY := "encounter:catacombs_trial_cleared"
const CHEST_SOURCE := &"catacombs_trial"
const BLOCK_REASON := &"challenge"
const INTRO_SECONDS := 3.0
const TRIAL_SECONDS := 60.0
# A regular boss due within the trial plus this margin keeps the stairs shut.
const BOSS_ENTRY_MARGIN := 10.0
# One wave per entry: from (trial seconds), live ordinary target, Runner
# share, Reaper cap and Necromancer cap.
const STAGES: Array[Dictionary] = [
	{"from": 0.0, "live": 12, "runner": 0.0, "reapers": 0, "casters": 0},
	{"from": 15.0, "live": 16, "runner": 0.35, "reapers": 1, "casters": 0},
	{"from": 30.0, "live": 20, "runner": 0.4, "reapers": 1, "casters": 1},
	{"from": 45.0, "live": 24, "runner": 0.45, "reapers": 2, "casters": 1},
]
const SPAWN_INTERVAL := 0.35
const MAX_PER_FRAME := 2
const MAX_TRIAL_SPAWNS := 160
const REAPER_INTERVAL := 7.0
const CASTER_INTERVAL := 10.0
const SPECIAL_RETRY := 1.0
const REAPER_WALL_MARGIN := 0.4
const RETURN_RADIUS := 4.0
const RETURN_MARGIN := 1.5
const RETURN_RETRY_SECONDS := 2.0
const STATUS_COLOR := Color(1.0, 0.62, 0.3)
const KIND_ORDINARY := &"ordinary"
const KIND_REAPER := &"reaper"

@export var destination: AreaDefinition
@export var walker: EnemyDefinition
@export var runner: EnemyDefinition
@export var reaper: EnemyDefinition
@export var necromancer_plan: Resource

var trial: int = Trial.NONE
var stage: int = -1
var intro_left: float = 0.0
var survive_left: float = TRIAL_SECONDS
var return_point := Vector3.INF
var reward_claims: int = 0
var reward_chest_id: int = 0
var trial_rng := RandomNumberGenerator.new()
var necromancers: Node = null

var _host_ready := false
var _spawn_tokens: float = 0.0
var _reaper_wait: float = 0.0
var _caster_wait: float = 0.0
var _return_wait: float = 0.0
var _saved_spawning := true
var _spawning_held := false
# Trial actors by instance id -> kind (ids only; freed bodies are never typed).
var _actors: Dictionary = {}
var _necro_world: MapDefinition = null

# Diagnostics (tests and inspectors; gameplay never reads them).
var entries: int = 0
var entries_refused: int = 0
var trial_spawns: int = 0
var reapers_spawned: int = 0
var casters_spawned: int = 0
var spawn_refusals: int = 0
var returns_refused: int = 0
var clears: int = 0


# ---------------------------------------------------------------- binding --

func default_timing() -> EncounterTimingPolicy:
	return caller_odds(210.0, 30.0, 0.3, 0.15, 420.0)


func _on_site_bound() -> void:
	# Stairs revealed while the descent is refused would sit unusable, so the
	# shared reveal lookahead covers at least the whole trial window (the same
	# window _extra_block_reason refuses a revealed site with).
	boss_lookahead_seconds = maxf(boss_lookahead_seconds, INTRO_SECONDS + TRIAL_SECONDS + BOSS_ENTRY_MARGIN)
	var salt := String(site_id).hash() ^ 0x5CA7A
	if context.seed_value != 0:
		trial_rng.seed = context.seed_value ^ salt
	else:
		trial_rng.randomize()
	# HOST: only a run that has this encounter's home area hosts the trial.
	var areas := context.areas
	_host_ready = destination != null and areas != null and areas.get_definition(area_id) != null \
		and destination.id != area_id
	if _host_ready and areas.get_definition(destination.id) == null:
		_host_ready = areas.register_area(destination)
	if not _host_ready:
		_closed = true
		return
	_necro_world = MapDefinition.new()
	_necro_world.necromancer_plan = necromancer_plan
	necromancers = NecromancerControllerScript.new()
	necromancers.name = "CatacombsNecromancers"
	add_child(necromancers)
	necromancers.call(&"setup", context.director, context.player, null, _necro_world, context.clock,
		_necromancer_hold, (context.seed_value ^ salt) if context.seed_value != 0 else 0)


func destination_id() -> StringName:
	return destination.id if destination != null else &""


func is_host_ready() -> bool:
	return _host_ready


# --------------------------------------------------------------- blockers --

func is_committed() -> bool:
	return trial in [Trial.DESCENDING, Trial.INTRO, Trial.ACTIVE, Trial.CLEARED, Trial.RETURNING]


func allows_boss_advance() -> bool:
	return not is_committed()


func travel_block_reason() -> StringName:
	# The room is sealed until the clock runs out.
	return BLOCK_REASON if trial == Trial.INTRO or trial == Trial.ACTIVE else &""


func activity_block_reason() -> String:
	return LocText.mark("Survive the Catacombs first.") if is_committed() else ""


func interaction_block_reason() -> String:
	return activity_block_reason()


func summon_block_reason() -> String:
	return activity_block_reason()


func owns_spawning() -> bool:
	return is_committed() and context != null and context.current_area() == destination_id()


func _extra_block_reason() -> String:
	if boss_due_within(context.elapsed(), INTRO_SECONDS + TRIAL_SECONDS + BOSS_ENTRY_MARGIN):
		return LocText.mark("A boss is near. The crypt stays shut for now.")
	return ""


# ------------------------------------------------------------------ entry --

func _interact() -> bool:
	if trial != Trial.NONE or not _host_ready:
		return false
	if _destination_closed():
		_collapse(context.elapsed())
		return false
	return_point = _safe_return_point()
	if not context.travel_to(destination_id(), null):
		entries_refused += 1
		context.hud.show_toast(LocText.msg("The crypt will not open right now."))
		return false
	entries += 1
	phase = Phase.BUSY
	trial = Trial.DESCENDING
	context.hud.update_status_line(site_id, null)
	return true


func _destination_closed() -> bool:
	var model := context.areas.model
	return model != null and model.failed_destinations.has(destination_id())


func _safe_return_point() -> Vector3:
	# Beside the stairs, on open floor of the home area (checked against its
	# walls and solid footprints); else where the player stands now.
	var bounds := context.areas.get_bounds()
	var blocked := context.areas.get_blocked_zones()
	var candidate := context.areas.find_safe_point_near(site_point, RETURN_RADIUS, RETURN_MARGIN)
	if candidate.is_finite() and AreaBounds.is_placeable(bounds, blocked, candidate, RETURN_MARGIN):
		return candidate
	var feet := context.player.global_position
	return Vector3(feet.x, candidate.y if candidate.is_finite() else feet.y, feet.z)


func _collapse(now: float) -> void:
	# The destination failed to load: spent for the run, never retried.
	trial = Trial.ABORTED
	_mark_spent(now)
	context.hud.update_status_line(site_id, null)
	context.hud.show_toast(LocText.msg("The crypt stairs collapsed. The Catacombs are lost."))


func on_area_entered(area: StringName) -> void:
	if area == destination_id() and trial == Trial.DESCENDING:
		_begin_trial()
	elif area == area_id and trial == Trial.RETURNING:
		_finish_return()
	super.on_area_entered(area)


func _begin_trial() -> void:
	trial = Trial.INTRO
	intro_left = INTRO_SECONDS
	survive_left = TRIAL_SECONDS
	stage = -1
	_spawn_tokens = 0.0
	_reaper_wait = 0.0
	_caster_wait = 0.0
	_actors.clear()
	if not _spawning_held:
		_saved_spawning = context.director.spawning_enabled
		_spawning_held = true
	context.director.spawning_enabled = false
	necromancers.call(&"set_area_context", context.areas.get_bounds(), context.areas.get_blocked_zones(), _necro_world)
	context.hud.show_toast(LocText.msg("Survive {seconds} seconds in the Catacombs!", {"seconds": roundi(TRIAL_SECONDS)}))
	_refresh_status()


# ------------------------------------------------------------------ trial --

func _advance_owned(delta: float, now: float) -> void:
	# Every PLAYING frame, whatever the area (see TRIAL).
	var below := context.current_area() == destination_id()
	match trial:
		Trial.DESCENDING:
			if not below:
				# PLAYING again without arriving: the travel was rolled back.
				_entry_failed(now)
		Trial.INTRO, Trial.ACTIVE:
			if below:
				_advance_trial(delta, now)
		Trial.CLEARED:
			if below:
				_return_wait -= delta
				if _return_wait <= 0.0:
					_request_return()
		Trial.RETURNING:
			if below:
				# PLAYING again below: the way back was rolled back; retry.
				returns_refused += 1
				trial = Trial.CLEARED
				_return_wait = RETURN_RETRY_SECONDS


func _entry_failed(now: float) -> void:
	entries_refused += 1
	if _destination_closed() or context.areas.get_definition(destination_id()) == null:
		_collapse(now)
		return
	trial = Trial.NONE
	phase = Phase.REVEALED
	context.hud.show_toast(LocText.msg("The crypt will not open right now."))


func _advance_trial(delta: float, now: float) -> void:
	context.director.spawning_enabled = false
	if trial == Trial.INTRO:
		intro_left = maxf(0.0, intro_left - delta)
		if intro_left <= 0.0:
			trial = Trial.ACTIVE
			_enter_stage(0)
		_refresh_status()
		return
	survive_left = maxf(0.0, survive_left - delta)
	if survive_left <= 0.0:
		_clear(now)
		return
	var reached := stage_at(TRIAL_SECONDS - survive_left)
	if reached != stage:
		_enter_stage(reached)
	_prune_actors()
	necromancers.call(&"advance", delta)
	_spawn_ordinary(delta)
	_spawn_specials(delta, now)
	_refresh_status()


static func stage_at(trial_elapsed: float) -> int:
	var index := 0
	for candidate in range(STAGES.size()):
		if trial_elapsed + 0.0001 >= float(STAGES[candidate].from):
			index = candidate
	return index


func _enter_stage(index: int) -> void:
	var had_casters := stage >= 0 and int(STAGES[stage].casters) > 0
	stage = index
	if int(STAGES[stage].casters) > 0 and not had_casters:
		context.hud.show_toast(LocText.msg("A Necromancer stirs in the dark!"))
	else:
		context.hud.show_toast(LocText.msg("Catacombs wave {wave}/{waves}: the dead grow restless.",
			{"wave": stage + 1, "waves": STAGES.size()}))


func _spawn_ordinary(delta: float) -> void:
	# A bounded refill: never a catch-up burst (tokens cap at MAX_PER_FRAME).
	_spawn_tokens = minf(_spawn_tokens + delta / SPAWN_INTERVAL, float(MAX_PER_FRAME))
	var target := int(STAGES[stage].live)
	var made := 0
	while made < MAX_PER_FRAME and _spawn_tokens >= 1.0 and living(KIND_ORDINARY) < target \
			and trial_spawns < MAX_TRIAL_SPAWNS:
		var pick := runner if trial_rng.randf() < float(STAGES[stage].runner) else walker
		if _spawn(pick, KIND_ORDINARY) == null:
			break
		_spawn_tokens -= 1.0
		made += 1


func _spawn_specials(delta: float, now: float) -> void:
	_reaper_wait = maxf(0.0, _reaper_wait - delta)
	_caster_wait = maxf(0.0, _caster_wait - delta)
	if _reaper_wait <= 0.0 and living(KIND_REAPER) < int(STAGES[stage].reapers) and trial_spawns < MAX_TRIAL_SPAWNS:
		if _spawn(reaper, KIND_REAPER) != null:
			reapers_spawned += 1
			_reaper_wait = REAPER_INTERVAL
		else:
			_reaper_wait = SPECIAL_RETRY
	if _caster_wait <= 0.0 and int(necromancers.call(&"living_casters")) < int(STAGES[stage].casters):
		var caster: Variant = necromancers.call(&"spawn_caster", now)
		if caster is Node3D:
			casters_spawned += 1
			_caster_wait = CASTER_INTERVAL
		else:
			spawn_refusals += 1
			_caster_wait = SPECIAL_RETRY


func _spawn(definition: EnemyDefinition, kind: StringName) -> Node3D:
	if definition == null:
		spawn_refusals += 1
		return null
	var budget: SpawnBudget = context.director.model
	var elapsed := context.elapsed()
	var modifiers := {}
	if budget != null:
		modifiers["health_multiplier"] = budget.health_multiplier(elapsed)
		modifiers["xp_reward"] = budget.xp_for(definition.xp_reward, elapsed, false)
	if kind == KIND_REAPER:
		modifiers["setup"] = _bind_reaper
	var enemy := context.director.spawn_definition(definition, modifiers)
	if enemy == null:
		spawn_refusals += 1
		return null
	_actors[enemy.get_instance_id()] = kind
	trial_spawns += 1
	if necromancers.get(&"enemies") == null:
		# Grave body clearance reads the arena's enemy root.
		necromancers.set(&"enemies", enemy.get_parent())
	return enemy


func _bind_reaper(enemy: Node3D) -> void:
	# Inside spawn_definition, before the body enters the tree.
	if is_instance_valid(enemy) and enemy.has_method(&"bind_room"):
		enemy.call(&"bind_room", context.areas.get_bounds(), REAPER_WALL_MARGIN)


func living(kind: StringName) -> int:
	var count := 0
	for id: int in _actors:
		if _actors[id] == kind and _alive(instance_from_id(id)):
			count += 1
	return count


func _prune_actors() -> void:
	for id: int in _actors.keys():
		if not _alive(instance_from_id(id)):
			_actors.erase(id)


static func _alive(node: Object) -> bool:
	return is_instance_valid(node) and node is Node3D and (node as Node3D).is_inside_tree() \
		and not (node as Node3D).is_queued_for_deletion() and not bool(node.get(&"is_dead"))


func _necromancer_hold() -> StringName:
	# The private controller raises only during an ACTIVE wave with casters.
	if trial == Trial.ACTIVE and stage >= 0 and int(STAGES[stage].casters) > 0:
		return &""
	return &"held"


func _clear(_now: float) -> void:
	trial = Trial.CLEARED
	clears += 1
	_stop_necromancers()
	context.hud.update_status_line(site_id, null)
	context.hud.show_toast(LocText.msg("Catacombs survived! Climbing back up..."))
	_request_return()


func _request_return() -> void:
	var arrival: Variant = null
	if return_point.is_finite():
		arrival = return_point
	if context.travel_to(area_id, arrival):
		trial = Trial.RETURNING
	else:
		returns_refused += 1
		_return_wait = RETURN_RETRY_SECONDS


func _finish_return() -> void:
	trial = Trial.DONE
	_actors.clear()
	_restore_spawning()
	_reserve_reward()
	_mark_spent(context.elapsed())
	context.hud.update_status_line(site_id, null)
	context.hud.show_toast(LocText.msg("Catacombs survived! A reward chest appeared beside you."))


func _reserve_reward() -> void:
	# Exactly once per run, only after a verified clear and return.
	if reward_claims != 0:
		return
	reward_claims = 1
	if context.reward_chests != null:
		reward_chest_id = context.reward_chests.request_chest({"key": CHEST_KEY, "source": CHEST_SOURCE,
			"origin": context.player.global_position, "area": area_id,
			"reward": {"levels": 0, "cures": 0, "trial_claim": RewardChestModel.TRIAL_CATACOMBS}})
	commit_milestone(MILESTONE_ID)


func _stop_necromancers() -> void:
	# Pending graves end without a Walker; nothing is raised any more.
	if is_instance_valid(necromancers):
		necromancers.call(&"set_area_context", Rect2(), [], null)


func _restore_spawning() -> void:
	if _spawning_held:
		context.director.spawning_enabled = _saved_spawning
		_spawning_held = false


func _refresh_status() -> void:
	if trial == Trial.INTRO:
		context.hud.update_status_line(site_id, LocText.msg("The Catacombs: survive {seconds}s. The dead wake in {count}s.",
			{"seconds": roundi(TRIAL_SECONDS), "count": ceili(intro_left)}), 1.0, STATUS_COLOR)
	elif trial == Trial.ACTIVE:
		context.hud.update_status_line(site_id, LocText.msg("Survive the Catacombs: {seconds}s - wave {wave}/{waves}",
			{"seconds": ceili(survive_left), "wave": stage + 1, "waves": STAGES.size()}),
			clampf(survive_left / TRIAL_SECONDS, 0.0, 1.0), STATUS_COLOR)


# ------------------------------------------------------------- lifecycle --

func _on_result() -> void:
	if is_committed():
		trial = Trial.ABORTED
	_stop_necromancers()
	_restore_spawning()
	_actors.clear()


func debug_finish_trial() -> bool:
	# Authorized debug fixture only: skip the remaining trial time. The clear,
	# the return and the reward still follow the real path.
	if context == null or not context.debug_enabled or trial != Trial.ACTIVE:
		return false
	survive_left = 0.0
	return true


# ----------------------------------------------------------- presentation --

func _hint_detail() -> Variant:
	return LocText.msg("Survive {seconds}s below. No way back until it ends.", {"seconds": roundi(TRIAL_SECONDS)})


func _reveal_message() -> String:
	return LocText.mark("Crypt stairs have opened. Follow the beam to the Catacombs.")


func _expire_message() -> String:
	return LocText.mark("The crypt stairs sink back into the earth.")


func snapshot() -> Dictionary:
	var data := super.snapshot()
	data["trial"] = Trial.keys()[trial]
	data["stage"] = stage
	data["intro_left"] = intro_left
	data["survive_left"] = survive_left
	data["return_point"] = return_point
	data["reward_claims"] = reward_claims
	data["reward_chest_id"] = reward_chest_id
	data["entries"] = entries
	data["entries_refused"] = entries_refused
	data["trial_spawns"] = trial_spawns
	data["reapers_spawned"] = reapers_spawned
	data["casters_spawned"] = casters_spawned
	data["live_ordinary"] = living(KIND_ORDINARY)
	data["live_reapers"] = living(KIND_REAPER)
	data["clears"] = clears
	data["host_ready"] = _host_ready
	return data
