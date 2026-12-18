extends Node3D

# ---------------------------------------------------------------------------
# BossDirector: the ONE owner of boss events.
#
# WHO DOES WHAT
#   BossSchedule (pure model)  WHEN an event starts; Survival requirement.
#   BossDirector (this node)   the arrival warning (banner data, ground
#                              marker, HUD arrow target, warning cue), the
#                              boss spawn through the SpawnDirector, the
#                              relocation warnings, add pressure, boss music
#                              hand-overs and cleanup.
#   Boss node (dune_abomination.gd)  movement, telegraphs and attacks.
#   Arena                      run flow, kills/XP, the victory decision, the
#                              contact judge; it calls this node at fixed
#                              points (see ARENA CONTRACT).
#
# LIFECYCLE OF ONE EVENT (phases; all time is ACTIVE play time)
#   IDLE     nothing happening; each PLAYING frame asks schedule.is_due().
#   WARNING  arrival_warning_seconds (3 s): a FIXED emergence point was chosen
#            arrival_distance (12 m) from the player when the warning began;
#            a pulsing ground marker and a beam stand there, the HUD shows a
#            banner with a countdown and an edge arrow while it is off-screen,
#            and boss_warning plays once. Ordinary adds are already reduced.
#   (spawn)  at the end of the warning the point is pushed out to at least
#            min_emerge_distance (9 m) from where the player now stands, a
#            slot is made if the arena is full, and the boss is instanced
#            through SpawnDirector.spawn_definition() (never elite, never from
#            a map stage, stage-scaled health/XP). It starts in EMERGE
#            (harmless), so it can neither appear on nor strike the player
#            instantly. Should the spawn fail (no room, an old boss still
#            collapsing) the warning simply retries next frame.
#   ACTIVE   the boss lives; boss music replaces the map loop. A relocation
#            (the boss burrowed because the player ran far away) re-enters
#            WARNING with relocate_warning_seconds and a new fixed point,
#            then calls boss.emerge_at() instead of spawning a second boss.
#   (end)    Arena reports the kill (on_boss_defeated); the schedule plans
#            the next slot; the map music returns on the next PLAYING frame
#            unless the run has ended by then.
#
# ARENA CONTRACT
#   _ready()                configure(...)
#   _process() while PLAYING advance(delta, elapsed)  BEFORE the SpawnDirector
#   boss killed             on_boss_defeated(enemy, elapsed)  (from the single
#                           defeated signal path, before the victory check)
#   result screen           shutdown()
# Pause, the upgrade modal and the result screen never call advance(), so the
# warning countdown, the schedule, relocations and music hand-overs freeze;
# the boss's own timers freeze because physics stops. shutdown() cancels a
# pending music hand-over so nothing can restart music behind a result.
# Restart/Title free this node with the arena scene.
#
# LIMITS
#   - at most one event at a time (schedule) and at most one live boss: a
#     spawn is refused while any node of group "bosses" is still alive;
#   - the boss counts towards max_enemies; it is never removed by distance
#     cleanup, the rescue carrier or cap replacement (SpawnDirector);
#   - one marker node, reused for every warning; no per-frame allocations;
#   - music_history and spawn diagnostics are capped.
#
# AREAS (area travel)
# This node survives area travel with its schedule, stage, RNG and pending
# state untouched. Travel is impossible while an event is active (warning,
# fight or relocation), so a boss is never despawned by a transfer. The
# arena calls set_area_context(music_cue, bounds) after every swap:
#   - the cached map cue becomes the AREA cue, so a pending boss-death music
#     restore can only ever request the music of the area the player is in;
#   - in a bounded room every warning point, (re-)emergence point and the
#     boss's charge lane stay inside the walls (AreaBounds). A future event
#     can therefore start inside the cistern with the same boss and fair
#     geometry: the charge lane ends at the wall instead of promising a path
#     the body cannot run.
#
# OPTIONAL EVENTS (the Thirsting Saint)
# This node is still the ONE exclusive boss-event owner. An optional,
# player-summoned encounter is a second EVENT KIND of the very same
# phase machine, not a second director:
#   event_kind  REGULAR (scheduled) or OPTIONAL (summoned).
#   phase       the SAME IDLE / WARNING / ACTIVE for both kinds.
# EXCLUSIVITY INVARIANT: at most one event of either kind exists, because
# both start only from Phase.IDLE with no live boss, and a regular event
# only starts from the IDLE branch of advance(). Everything that already
# reads is_event_active()/is_boss_alive() (portal travel block, discovery
# block, cistern trial, crowd pressure, HUD, music) therefore covers the
# optional fight automatically, and music/pressure/HUD have one owner.
#
#   begin_optional_event(elapsed, anchor, activation_id, insight)
#       Called by the Arena right after InsightDiscoveryModel confirmed a
#       summon (activation recorded, one completion slot reserved). Refused
#       (returns false, changes nothing) unless optional_block_reason() is
#       empty: no event/live boss, the regular schedule NOT due, the
#       encounter still DORMANT, the definition valid. The warning point is
#       arrival_distance from the player, straight THROUGH the mirror
#       (anchor), from a separate RNG stream so the regular boss's placement
#       sequence is untouched.
#   WARNING -> spawn   identical to a regular event (fixed marked point,
#       pushed to min_emerge_distance at emergence, harmless EMERGE), but the
#       boss is ALWAYS stage 1, its kill XP is 0 (the reward is the bonus
#       level below) and its health follows the endless health curve at the
#       summon, capped by optional_health_scale_cap. A spawn that keeps
#       failing for OPTIONAL_SPAWN_GIVE_UP_SECONDS of active play ABORTS the
#       encounter (no reward, reservation released, status ABORTED) instead
#       of blocking the schedule forever.
#   ACTIVE   music/pressure/relocations exactly as for a regular boss.
#   end      on_boss_defeated() -> status VICTORY; the Arena then calls
#            commit_optional_reward() ONCE, which spends the reserved slot on
#            the completion id (activation id + ".victory") and only then may
#            the Arena grant the bonus level + Cure. A lost actor -> LOST, an
#            impossible spawn -> ABORTED: both release the reservation, pay
#            nothing and return to IDLE.
# The optional path NEVER calls schedule.start_event()/finish_event(), never
# touches first_boss_defeated, stage, next_event_time or the Survival
# requirement. A regular event that becomes due during the optional fight
# simply WAITS (is_due() stays true) and starts on the first IDLE frame
# after it: no slot is consumed, skipped or reset.
# The status (DORMANT/WARNING/ACTIVE/VICTORY/LOST/ABORTED) lives on this node,
# which survives area travel; the activation/completion ids live in the
# RunState Insight ledger, which is part of RunState snapshots. Restart/Title
# free this node and the RunState together.
# WORLD OPTIONAL BOSS: a starting world may name its own optional boss
# (MapDefinition.optional_boss, the Necropolis Forgotten King); the Arena sets
# optional_definition BEFORE configure(). Its encounter passes its own private
# ledger, and rearm_optional() returns an ABORTED or LOST event without a
# claimed reward to DORMANT, so a blocked spawn is retried later instead of
# ending the quest. Nothing calls it for the Saint, whose summon stays once
# per run. get_hud_state() carries the definition's arrival_banner.
#
# THE HUNTER (Gravebound Pursuer; a THIRD event kind of the SAME
# phase machine, never a second director)
#   apply_hunter_policy(enabled, map_id)   Arena._ready, after
#       apply_mode_policy: Endless (RunModePolicy.hunter_event) on the map
#       named by BossEventRules.hunter_map_id only. Validates hunter_definition
#       first; a broken definition FAILS the hunter visibly (push_warning,
#       hunter_status FAILED, hunter_configuration_error) and never rewards.
#       Otherwise BossSchedule.enable_hunter() reserves the 900 s slot.
#   IDLE      the schedule's due_kind() decides: the HUNTER has strict
#             priority; it starts only in BossEventRules.hunter_area_id (the
#             surface) with no live boss. In the Cistern it simply stays
#             pending (no forced travel, nothing cancelled); behind a pause,
#             a choice or travel advance() is not even called.
#   WARNING   arrival_warning_seconds (3.5 s) at a FIXED point chosen OFF
#             SCREEN (bounded sampling) arrival_distance (16 m) away, pushed
#             to min_emerge_distance (9.5 m) at emergence (safe_emerge_point,
#             is_fair_emerge_point), spawned at multiplier 1.0 (900 HP: no
#             stage AND director scaling), harmless EMERGE.
#   ACTIVE    music, pressure, HUD, relocation (1.6 s re-emerge warning)
#             exactly like a regular boss.
#   end       on_boss_defeated(): HunterStatus DEFEATED; the Arena's
#             HunterBossController reserves the ONE special chest and reports
#             the progression fact. A lost actor (only a bug/test) or a spawn
#             failing for hunter_spawn_give_up_seconds of active play ends
#             the attempt WITHOUT reward: BossSchedule re-arms it after
#             hunter_retry_seconds (RETRY) up to hunter_max_attempts, then
#             FAILED. is_hunter_boss() recognises ONLY the node this director
#             spawned for the hunter event (debug/summoned copies never count).
#   cleanup   the hunter's own hazard ids (boss.owned_hazard_ids()) are
#             evicted on death, loss and shutdown (result); nothing else.
#
# ABOMINATION ESCALATION (no new event kind, no new director)
#   The spawn setup (_configure_spawned_boss) calls configure_boss() exactly as
#   shipped, then boss.configure_stage_escalation(regular_endless) where
#   regular_endless = a REGULAR event of a non-Survival schedule. The boss
#   applies its own stage (>= 2) and identity gate (scripts/enemies/
#   dune_abomination.gd STAGE ESCALATION); optional and hunter spawns always
#   pass false. An escalated boss also receives quake_resolution_query (this
#   field's has_unresolved_kind) and declares its quake id in
#   owned_hazard_ids(), which is evicted on death, loss AND result for every
#   event kind (only declared ids; an unescalated boss declares none).
#
# SURVIVAL PLAN (Survive 15 Min; still ONE director, ONE
# phase machine, ONE event at a time)
#   apply_survival_plan(times, latest, relief, attempts)  Arena._ready, after
#       apply_mode_policy and BEFORE apply_hunter_policy: the schedule gets
#       its midbosses (BossSchedule SURVIVAL PLAN); apply_hunter_policy then
#       arms the Gravebound Pursuer as the FINALE (due at survival_duration).
#   IDLE      update_plan() skips stale midbosses once per frame and emits
#             plan_midboss_skipped(index, reason) (the Arena shows it). A
#             START HOLD (set_start_hold, owner-keyed: the timeline's live
#             guardian cohort) keeps any NEW event from starting (the finale
#             stays visibly PENDING); its release records the finale relief.
#             Running events are never held, ended or removed.
#   midboss   spawn failures are bounded like the hunter's: after
#             hunter_spawn_give_up_seconds of active play the attempt ends as
#             a LOSS (schedule re-arm or FAILED), never a reward.
#   finale    is_finale_event_active() / is_finale_failed() / plan snapshot.
#
# REGULAR FINALE (Survive 15 Min on a world without the hunter: the Necropolis)
#   apply_regular_finale(map_id)  Arena._ready, when apply_hunter_policy did
#       not arm the hunter. Refused on BossEventRules.hunter_map_id (the Desert
#       finale is always the Pursuer, a broken one stays visibly FAILED) and
#       for every schedule without a SURVIVAL PLAN. Otherwise the SAME finale
#       slot is armed (BossSchedule.enable_hunter: due at 900, priority over
#       midbosses, relief, bounded retries, FAILED) and finale_substitute
#       marks that this slot spawns the REGULAR boss_definition instead of the
#       hunter: the stage after the planned midbosses (3), escalated exactly
#       like the Endless boss of that stage, placed like a regular boss, in
#       any area. The substitute is NOT the hunter: is_hunter_boss() stays
#       false (no special chest, no hunter fact), hunter_status never changes
#       (no hunter toast) and the HUD state never reports the hunter. Its
#       genuine kill settles the finale (finale_settled), so the Arena's
#       generic secured-finale path reserves the ONE timed_finale chest.
#
# WORLD BOSS MUSIC
#   set_regular_boss_music_cue(cue)  Arena._ready, after configure(): the
#       starting world's MapDefinition.regular_boss_music_cue. Every spawn of
#       the REGULAR boss (scheduled, midboss, finale substitute) requests that
#       cue instead of BossDefinition.music_cue; optional and hunter bosses
#       never do. Empty (the Desert Dunes) keeps every earlier request. The
#       area cue restore after the fight and shutdown() are unchanged.
#
# WORLD REGULAR BOSS
#   The Arena assigns boss_definition from the starting world's
#   MapDefinition.regular_boss BEFORE configure() (the Necropolis: the
#   Gravekeeper, scripts/enemies/gravekeeper.gd; null keeps the Dune
#   Abomination). Nothing else changes: the same REGULAR slot, Survival finale,
#   planned midbosses and REGULAR FINALE substitute spawn it with the same
#   timing, priority, retries, kill, chest, victory and stage contracts; it is
#   never the hunter and never optional. Two generic, opt-in boss hooks serve
#   it (a boss without them is untouched):
#     set_blocked_zones(rects)      at spawn and on every set_area_context():
#                                   the area's solid footprints, so its own
#                                   attack pieces stay on open floor.
#     clear_attack_presentation()   shutdown(): the boss hides its own attack
#                                   effects together with the eviction of its
#                                   declared hazard ids (owned_hazard_ids()).
# ---------------------------------------------------------------------------

signal boss_spawned(boss: Node3D)
# SURVIVAL PLAN: a planned midboss can no longer start (BossSchedule SKIP_*)
# or exhausted its attempts (&"attempts"). Presentation only.
signal plan_midboss_skipped(index: int, reason: StringName)
# The optional encounter changed status (see OPTIONAL EVENTS).
signal optional_status_changed(status: int)
# The hunter changed status (see THE HUNTER; HunterStatus values).
signal hunter_status_changed(status: int)

enum Phase { IDLE, WARNING, ACTIVE }
enum EventKind { REGULAR, OPTIONAL, HUNTER }
enum OptionalStatus { DORMANT, WARNING, ACTIVE, VICTORY, LOST, ABORTED }
enum HunterStatus { DISABLED, WAITING, PENDING, WARNING, ACTIVE, DEFEATED, RETRY, FAILED }
# Bounded off-screen sampling for the hunter's arrival point.
const HUNTER_POINT_SAMPLES := 16
const HUNTER_OFFSCREEN_MARGIN := 40.0
# Seconds of ACTIVE play an optional spawn may keep failing before the
# encounter is aborted (see OPTIONAL EVENTS).
const OPTIONAL_SPAWN_GIVE_UP_SECONDS := 10.0
const OPTIONAL_COMPLETION_SUFFIX := ".victory"

const HISTORY_LIMIT := 32
const MARKER_COLOR := Color(1.0, 0.3, 0.08)
const MARKER_RING_RADIUS := 2.6
# Crowd thinning during an event (see _apply_pressure): removals per PLAYING
# frame and the minimum distance (metres) of a removed enemy.
const THIN_PER_FRAME := 2
const THIN_MIN_DISTANCE := 12.0

@export var boss_definition: BossDefinition = preload("res://data/bosses/dune_abomination.tres")
@export var rules: BossEventRules = preload("res://data/run/standard_boss_rules.tres")
# The boss an Insight summon calls (see OPTIONAL EVENTS).
@export var optional_definition: BossDefinition = preload("res://data/bosses/thirsting_saint.tres")
# The guaranteed hunter (see THE HUNTER).
@export var hunter_definition: BossDefinition = preload("res://data/bosses/gravebound_pursuer.tres")

var schedule: BossSchedule
# RunModePolicy.optional_events (see apply_mode_policy). False: every summon is
# refused with a mode reason before anything is recorded.
var optional_events_enabled := true
# Sanitized copy of boss_definition (the REGULAR boss; external callers such
# as the cistern trial and debug filters read this, never the optional one).
var boss: BossDefinition
# Optional-encounter state (see OPTIONAL EVENTS).
var optional_boss: BossDefinition
var event_kind: EventKind = EventKind.REGULAR
var optional_status: OptionalStatus = OptionalStatus.DORMANT
var optional_activation_id: StringName = &""
var optional_anchor := Vector3.ZERO
var optional_health_multiplier: float = 1.0
var optional_spawn_retry_seconds: float = 0.0
var optional_rng := RandomNumberGenerator.new()
# Diagnostics (validation / inspector).
var optional_events_started: int = 0
var optional_defeats: int = 0
var optional_losses: int = 0
var optional_aborts: int = 0
var optional_reward_claims: int = 0
var optional_reward_refusals: int = 0
# Instance id of the spawned optional boss. Kept after the fight so a stale
# kill signal of that node is still recognised as OPTIONAL (never regular).
var _optional_node_id: int = 0
var _optional_insight: InsightState
var _optional_reservation_held := false
# Hunter state (see THE HUNTER).
var hunter_boss: BossDefinition
var hunter_status: HunterStatus = HunterStatus.DISABLED
var hunter_configuration_error: String = ""
var hunter_spawn_retry_seconds: float = 0.0
var hunter_events_started: int = 0
var hunter_defeats: int = 0
var hunter_losses: int = 0
var hunter_spawn_give_ups: int = 0
var hunter_offscreen_points: int = 0
var hunter_last_arrival_distance: float = 0.0
var hunter_last_emerge_distance: float = 0.0
# Instance id of the node spawned for the hunter event (kept after the fight
# so a stale kill signal is still recognised as the hunter, never regular).
var _hunter_node_id: int = 0
# See REGULAR FINALE: the planned finale slot spawns the regular boss.
var finale_substitute := false
# Hazard ids the CURRENT boss owns (boss.owned_hazard_ids(), captured at spawn).
var _owned_hazard_ids: Array[StringName] = []
# Captured before spawn callbacks; retained when current_boss becomes invalid.
var _owned_hazard_source_id: int = 0
var _area_id: StringName = &""
# SURVIVAL PLAN start holds (owner -> true) and diagnostics.
var _start_holds: Dictionary = {}
var _hold_release_pending := false
var start_hold_frames: int = 0
var midboss_spawn_retry_seconds: float = 0.0
var midboss_spawn_give_ups: int = 0
var phase: Phase = Phase.IDLE
var warning_total: float = 0.0
var warning_remaining: float = 0.0
var warning_point := Vector3.ZERO
var warning_is_relocation := false
var current_boss: Node3D = null
var current_stage: int = 0
# False after shutdown(): nothing advances, spawns or changes music.
var accepting := true
var placement_rng := RandomNumberGenerator.new()

# Diagnostics for validation (never read by gameplay).
var warnings_started: int = 0
var bosses_spawned: int = 0
var bosses_defeated: int = 0
var bosses_lost: int = 0
var spawn_retries: int = 0
var relocations_completed: int = 0
var music_history: Array[StringName] = []

var _player: Node3D
var _camera: Camera3D
var _spawn_director: Node
var _hazards: Node
var _map_music_cue: StringName = &""
# WORLD BOSS MUSIC (see set_regular_boss_music_cue); empty = definition cue.
var regular_boss_music_cue: StringName = &""
# Empty rect = unbounded (see AREAS).
var placement_bounds: Rect2 = Rect2()
# Solid scenery footprints inside placement_bounds (see set_area_context).
var placement_blocked: Array[Rect2] = []
var _music_restore_pending := false
var _boss_left_tree := false
var _elapsed: float = 0.0

var _marker: Node3D
var _marker_ring_material: StandardMaterial3D
var _marker_disc: MeshInstance3D
var _marker_disc_material: StandardMaterial3D
var _marker_beam_material: StandardMaterial3D


func configure(player: Node3D, camera: Camera3D, spawn_director: Node, hazards: Node,
		map_music_cue: StringName, survival: bool, survival_duration: float, seed_value: int = 0) -> void:
	# Called once by Arena._ready(). seed_value 0 randomizes (arena convention).
	_player = player
	_camera = camera
	_spawn_director = spawn_director
	_hazards = hazards
	_map_music_cue = map_music_cue
	boss = (boss_definition if boss_definition != null else BossDefinition.new()).sanitized()
	optional_boss = optional_definition.sanitized() if optional_definition != null else null
	hunter_boss = hunter_definition.sanitized() if hunter_definition != null else null
	schedule = BossSchedule.new(rules, survival, survival_duration)
	if seed_value != 0:
		placement_rng.seed = seed_value * 104729 + 31
		# A SEPARATE stream, so a summon never shifts the regular
		# boss's arrival points in a seeded run.
		optional_rng.seed = seed_value * 7727 + 911
	else:
		placement_rng.randomize()
		optional_rng.randomize()
	_build_marker()


func apply_mode_policy(scheduled_events: bool, optional_events: bool, finale_lead_seconds: float = -1.0) -> void:
	# Called once by Arena._ready() right after configure() (RunModePolicy).
	# Timed Survival passes true/false/0: the single Survival finale event is
	# due exactly at survival_duration (BossSchedule FINALE LEAD) and optional
	# summons are refused. false for scheduled_events leaves the schedule
	# without any slot (BossSchedule NO SCHEDULED EVENTS).
	optional_events_enabled = optional_events
	if not scheduled_events and schedule != null:
		schedule.disable_scheduled_events()
	elif schedule != null and finale_lead_seconds >= 0.0:
		schedule.set_finale_lead(finale_lead_seconds)


func apply_hunter_policy(enabled: bool, map_id: StringName) -> bool:
	# See THE HUNTER. Called once by Arena._ready() after apply_mode_policy.
	# Returns true when the hunter is armed for this run. SURVIVAL PLAN: a
	# planned Survival schedule arms it as the FINALE (due at the schedule's
	# first_event_time(), i.e. survival_duration with lead 0; no reserved slot).
	if not enabled or schedule == null or (schedule.survival and not schedule.plan_mode) \
			or not schedule.scheduled_events or map_id == &"" or map_id != schedule.rules.hunter_map_id:
		return false
	var rules_copy := schedule.rules
	var due := rules_copy.hunter_due_seconds
	var reserved := rules_copy.hunter_replaces_slot
	if schedule.plan_mode:
		due = schedule.first_event_time()
		reserved = -1.0
	if not schedule.enable_hunter(due, reserved, rules_copy.hunter_retry_seconds, rules_copy.hunter_max_attempts):
		return false
	var problem := hunter_definition_problem()
	if not problem.is_empty():
		# Configuration/resource failure: visible, never a victory.
		hunter_configuration_error = problem
		schedule.fail_hunter("configuration: " + problem)
		push_warning("BossDirector: the hunter cannot run this session (%s)." % problem)
		_set_hunter_status(HunterStatus.FAILED)
		return false
	_set_hunter_status(HunterStatus.WAITING)
	return true


func apply_regular_finale(map_id: StringName) -> bool:
	# See REGULAR FINALE. Called once by Arena._ready() after
	# apply_hunter_policy; true when the substitute finale is armed.
	if schedule == null or not schedule.plan_mode or map_id == &"" or map_id == schedule.rules.hunter_map_id:
		return false
	var rules_copy := schedule.rules
	if not schedule.enable_hunter(schedule.first_event_time(), -1.0, rules_copy.hunter_retry_seconds,
			rules_copy.hunter_max_attempts):
		return false
	finale_substitute = true
	return true


func is_finale_substitute() -> bool:
	return finale_substitute


func get_finale_display_name() -> String:
	# The boss of the planned finale (the hunter, or the regular substitute).
	return boss.display_name if finale_substitute and boss != null else get_hunter_display_name()


func apply_survival_plan(midboss_times: PackedFloat64Array, latest_start: float, relief_seconds: float,
		max_attempts: int) -> bool:
	# See SURVIVAL PLAN. Called once by Arena._ready() (Survive 15 Min only).
	if schedule == null:
		return false
	return schedule.enable_survival_plan(midboss_times, latest_start, relief_seconds, max_attempts)


func set_start_hold(owner_id: StringName, hold: bool) -> void:
	# See SURVIVAL PLAN. Only NEW events wait; a release records the finale
	# relief on the next advance (with that frame's active time).
	if owner_id == &"":
		return
	var was_held := not _start_holds.is_empty()
	if hold:
		_start_holds[owner_id] = true
	else:
		_start_holds.erase(owner_id)
	if was_held and _start_holds.is_empty():
		_hold_release_pending = true


func is_start_held() -> bool:
	return not _start_holds.is_empty()


func is_plan_mode() -> bool:
	return schedule != null and schedule.plan_mode


func is_finale_event_active() -> bool:
	# The REQUIRED finale is running: the hunter of a planned Survival run, or
	# (every other schedule) any event, exactly as before.
	if is_plan_mode():
		return is_hunter_event_active()
	return is_event_active()


func is_finale_failed() -> bool:
	return schedule != null and schedule.finale_failed()


func is_midboss_event_active() -> bool:
	return is_plan_mode() and event_kind == EventKind.REGULAR and phase != Phase.IDLE


func next_boss_time(elapsed: float) -> float:
	# The timeline's boss guard (see TimedEventController LIST TIMELINE).
	return schedule.next_boss_time(elapsed) if schedule != null else INF


func hunter_definition_problem() -> String:
	# "" when the hunter data can spawn a real, distinct boss (developer text).
	if hunter_boss == null or hunter_boss.enemy == null:
		return "no hunter BossDefinition/EnemyDefinition"
	if hunter_boss.patterns.is_empty():
		return "the hunter has no attack patterns"
	var enemy_definition := hunter_boss.enemy
	if enemy_definition.scene == null or not enemy_definition.is_boss:
		return "the hunter enemy has no scene or is not tagged is_boss"
	if boss != null and enemy_definition == boss.enemy:
		return "the hunter must not reuse the regular boss enemy"
	if optional_boss != null and enemy_definition == optional_boss.enemy:
		return "the hunter must not reuse the optional boss enemy"
	return ""


func is_survival_finale_settled() -> bool:
	# The Survival clock may be clamped to its limit: the finale fell, or this
	# run has no scheduled finale at all.
	return schedule != null and schedule.finale_settled()


func set_area_context(map_music_cue: StringName, bounds: Rect2, area_id: StringName = &"",
		blocked: Array = []) -> void:
	# See AREAS. Never touches the schedule, stage or RNG. area_id gates where
	# the hunter may start (THE HUNTER); "" keeps older callers unchanged.
	# blocked: the bounded area's solid scenery footprints (AreaBounds BLOCKED
	# FOOTPRINTS): warning and emergence points keep the boss wall margin from
	# them as from the walls. Empty keeps every older answer.
	_map_music_cue = map_music_cue
	placement_bounds = bounds
	placement_blocked.clear()
	for item: Variant in blocked:
		if item is Rect2:
			placement_blocked.append(item)
	_area_id = area_id
	if _boss_valid() and current_boss.has_method("set_arena_bounds"):
		current_boss.set_arena_bounds(bounds)
	if _boss_valid() and current_boss.has_method(&"set_blocked_zones"):
		current_boss.call(&"set_blocked_zones", placement_blocked)


func get_map_music_cue() -> StringName:
	return _map_music_cue


func is_music_restore_pending() -> bool:
	return _music_restore_pending


# ------------------------------------------------------------------ queries --

func is_event_active() -> bool:
	return phase != Phase.IDLE


func is_boss_alive() -> bool:
	return _boss_valid() and not current_boss.is_dead


func get_boss() -> Node3D:
	return current_boss if _boss_valid() else null


func is_first_boss_defeated() -> bool:
	return schedule != null and schedule.first_boss_defeated


func survival_requirement_met(elapsed: float) -> bool:
	return schedule != null and schedule.survival_requirement_met(elapsed)


func is_optional_event_active() -> bool:
	# An optional warning or fight is running right now.
	return event_kind == EventKind.OPTIONAL and phase != Phase.IDLE


func is_optional_boss(enemy: Node) -> bool:
	# True for the node spawned by the optional event, also AFTER the event
	# ended (a stale kill must never be mistaken for a regular boss kill).
	return enemy != null and is_instance_valid(enemy) and _optional_node_id != 0 \
		and enemy.get_instance_id() == _optional_node_id


func is_hunter_event_active() -> bool:
	return event_kind == EventKind.HUNTER and phase != Phase.IDLE


func is_hunter_boss(enemy: Node) -> bool:
	# True only for the node spawned by the hunter event, also AFTER it ended.
	return enemy != null and is_instance_valid(enemy) and _hunter_node_id != 0 \
		and enemy.get_instance_id() == _hunter_node_id


func is_hunter_pending(elapsed: float) -> bool:
	# Owed and past due, waiting for the first eligible surface frame.
	return schedule != null and schedule.is_hunter_pending(elapsed) and not is_hunter_event_active()


func hunter_area_allows() -> bool:
	# "" (a caller that never reported an area) counts as the home surface.
	# The REGULAR FINALE substitute may rise in any area (its world's home).
	return schedule != null and (finale_substitute or _area_id == &"" or _area_id == schedule.rules.hunter_area_id)


func get_hunter_display_name() -> String:
	return hunter_boss.display_name if hunter_boss != null else "world.boss"


func get_hunter_snapshot() -> Dictionary:
	# Plain data for the debug inspector and validation (never gameplay).
	return {
		"status": HunterStatus.keys()[hunter_status],
		"schedule_state": BossSchedule.HunterState.keys()[schedule.hunter_state] if schedule != null else "",
		"configuration_error": hunter_configuration_error,
		"event_active": is_hunter_event_active(),
		"started": hunter_events_started,
		"defeats": hunter_defeats,
		"losses": hunter_losses,
		"spawn_give_ups": hunter_spawn_give_ups,
		"spawn_retry_seconds": hunter_spawn_retry_seconds,
		"offscreen_points": hunter_offscreen_points,
		"arrival_distance": hunter_last_arrival_distance,
		"emerge_distance": hunter_last_emerge_distance,
		"area": _area_id,
		"node_id": _hunter_node_id,
		"finale_substitute": finale_substitute,
	}


func get_event_display_name() -> String:
	# The name of the CURRENT event's boss (capture BEFORE on_boss_defeated
	# resets the event kind).
	var definition := _def()
	return definition.display_name if definition != null else "world.boss"


func get_hud_state(elapsed: float) -> Dictionary:
	# Plain data for RunHUD; formatting stays in the HUD.
	var optional := is_optional_event_active()
	# REGULAR FINALE: the substitute never reports the hunter.
	var hunter := is_hunter_event_active() and not finale_substitute
	var state := {
		"phase": phase,
		"name": get_event_display_name(),
		"optional": optional,
		# WORLD OPTIONAL BOSS: its own arrival banner source ("" = the mirror's).
		"optional_banner": optional_boss.arrival_banner if optional and optional_boss != null else "",
		# The hunter (THE HUNTER): its own banner/side line; no "STAGE n".
		"hunter": hunter,
		"hunter_pending": is_hunter_pending(elapsed) and not finale_substitute,
		"hunter_name": get_hunter_display_name(),
		"hunter_failed": hunter_status == HunterStatus.FAILED,
		# An optional boss has no schedule stage; the HUD shows no "STAGE n".
		"stage": 1 if optional or hunter else current_stage,
		"warning_remaining": warning_remaining,
		"warning_total": warning_total,
		"relocation": warning_is_relocation,
		"next_in": schedule.seconds_until_next(elapsed) if schedule != null else -1.0,
		"survival": schedule != null and schedule.survival,
		"defeated": is_first_boss_defeated(),
		"health_fraction": 0.0,
		"phase_text": "",
		# SURVIVAL PLAN (Survive 15 Min): a planned finale exists (the hunter,
		# or the REGULAR FINALE substitute), a regular event is a midboss, and
		# a due finale may wait visibly. finale_hunter: that finale IS the hunter.
		"planned_finale": schedule != null and schedule.hunter_is_finale,
		"finale_hunter": schedule != null and schedule.hunter_is_finale and not finale_substitute,
		"midboss": is_midboss_event_active(),
		"finale_failed": is_finale_failed(),
		"start_held": is_start_held(),
	}
	if _boss_valid():
		state["health_fraction"] = current_boss.get_health_fraction()
		state["phase_text"] = current_boss.get_phase_text()
	return state


func get_locator_point() -> Variant:
	# World point the HUD edge arrow should follow, or null: the marked
	# emergence point during a warning, the boss itself while it lives.
	if phase == Phase.WARNING:
		return warning_point + Vector3.UP
	if phase == Phase.ACTIVE and is_boss_alive() and current_boss.is_inside_tree():
		return current_boss.global_position + Vector3.UP * 1.5
	return null


# ------------------------------------------------------------------ advance --

func advance(delta: float, elapsed: float) -> void:
	# One PLAYING frame (Arena._process, before the SpawnDirector).
	if not accepting or schedule == null or not is_finite(delta) or delta < 0.0:
		return
	_elapsed = elapsed
	if _music_restore_pending:
		_music_restore_pending = false
		_request_music(_map_music_cue)
	if _hold_release_pending:
		# SURVIVAL PLAN: a released start hold (guardian cohort) gives the
		# finale its relief window before a NEW warning.
		_hold_release_pending = false
		schedule.note_relief(elapsed)
	match phase:
		Phase.IDLE:
			if schedule.plan_mode:
				for index in schedule.update_plan(elapsed):
					plan_midboss_skipped.emit(index, StringName(schedule.midbosses[index].get("reason", &"")))
			var due := schedule.due_kind(elapsed)
			if due != BossSchedule.DueKind.NONE and is_start_held():
				# SURVIVAL PLAN: nothing NEW starts behind a live guardian cohort;
				# a due finale stays visibly pending.
				start_hold_frames += 1
				if due == BossSchedule.DueKind.HUNTER and hunter_status != HunterStatus.PENDING:
					_set_hunter_status(HunterStatus.PENDING)
			elif due == BossSchedule.DueKind.HUNTER:
				# Strict priority; it waits for the surface and a free arena.
				if hunter_area_allows() and _live_boss_count() == 0:
					_begin_hunter_event(elapsed)
				elif hunter_status != HunterStatus.PENDING:
					_set_hunter_status(HunterStatus.PENDING)
			elif due == BossSchedule.DueKind.REGULAR:
				_begin_event(elapsed)
		Phase.WARNING:
			warning_remaining = maxf(0.0, warning_remaining - delta)
			if warning_is_relocation and not _boss_valid():
				_on_boss_lost()
			elif warning_remaining <= 0.0:
				_finish_warning(delta)
		Phase.ACTIVE:
			if _boss_left_tree or not _boss_valid():
				_on_boss_lost()
	_update_marker()
	_apply_pressure()


func _begin_event(elapsed: float) -> void:
	# A REGULAR (scheduled) event. Only reached from the IDLE branch.
	if schedule.due_kind(elapsed) != BossSchedule.DueKind.REGULAR:
		return
	var stage := schedule.start_event(elapsed)
	if stage <= 0:
		return
	event_kind = EventKind.REGULAR
	# SURVIVAL PLAN: the start returned the midboss's ROLE stage.
	current_stage = stage
	midboss_spawn_retry_seconds = 0.0
	warnings_started += 1
	_begin_warning(boss.arrival_warning_seconds, false)


func _begin_hunter_event(elapsed: float) -> void:
	# THE HUNTER event (see the header). Only reached from the IDLE branch.
	if (hunter_boss == null and not finale_substitute) or schedule.due_kind(elapsed) != BossSchedule.DueKind.HUNTER:
		return
	var stage := schedule.start_event(elapsed)
	if stage <= 0 or not schedule.active_is_hunter:
		return
	event_kind = EventKind.HUNTER
	current_stage = stage
	if finale_substitute:
		# REGULAR FINALE: the role stage after the planned midbosses, never the
		# started-event count (retries and skips cannot change the boss).
		current_stage = schedule.midbosses.size() + 1
	hunter_spawn_retry_seconds = 0.0
	warnings_started += 1
	if not finale_substitute:
		hunter_events_started += 1
	_set_hunter_status(HunterStatus.WARNING)
	_begin_warning(_def().arrival_warning_seconds, false)


func _begin_warning(seconds: float, relocation: bool) -> void:
	warning_is_relocation = relocation
	warning_total = seconds
	warning_remaining = seconds
	if event_kind == EventKind.HUNTER and not relocation and hunter_boss != null and not finale_substitute:
		warning_point = _choose_hunter_point()
		if is_instance_valid(_player):
			hunter_last_arrival_distance = Vector2(warning_point.x - _player.global_position.x,
				warning_point.z - _player.global_position.z).length()
	else:
		warning_point = _choose_point()
	phase = Phase.WARNING
	GameAudio.play_sfx(_def().warning_sound)


func _finish_warning(delta: float = 0.0) -> void:
	var point := safe_emerge_point(warning_point)
	if not is_fair_emerge_point(point):
		# A bounded room offered no inside point at least
		# min_emerge_distance away this frame (only possible in a malformed,
		# tiny room). Never emerge closer: keep the warning and retry.
		_spawn_failed(delta)
		return
	if warning_is_relocation:
		if _boss_valid() and current_boss.emerge_at(point):
			relocations_completed += 1
			phase = Phase.ACTIVE
		elif not _boss_valid():
			_on_boss_lost()
		return
	# Maximum one boss: never spawn while another (even a collapsing one
	# that is still alive) exists. Retry next frame.
	if _live_boss_count() > 0 or _spawn_director == null:
		_spawn_failed(delta)
		return
	if not _spawn_director.make_room_for_special():
		_spawn_failed(delta)
		return
	var definition := _def()
	var optional := event_kind == EventKind.OPTIONAL
	# REGULAR FINALE: the substitute spawns as the regular boss of its stage.
	var substitute := event_kind == EventKind.HUNTER and finale_substitute
	var hunter := event_kind == EventKind.HUNTER and not substitute
	# An optional boss is always stage 1 with 0 kill XP (see OPTIONAL EVENTS).
	# The hunter is always stage 1 at multiplier 1.0 (THE HUNTER: its data is
	# its effective health; neither stage nor director scaling applies).
	var stage := 1 if optional or hunter else current_stage
	var health_multiplier := definition.stage_health_multiplier(stage)
	if optional:
		health_multiplier = optional_health_multiplier
	elif hunter:
		health_multiplier = 1.0
	# STAGE ESCALATION (Abomination Escalation): only a REGULAR scheduled event
	# of an Endless run may escalate; the boss adds the stage and identity gate.
	# SURVIVAL PLAN: a planned midboss counts as a regular scheduled event too
	# (its role stage decides), and so does the REGULAR FINALE substitute;
	# Survive 5 Min's unplanned finale never does.
	var regular_endless := substitute or (not optional and not hunter and event_kind == EventKind.REGULAR \
		and schedule != null and (not schedule.survival or schedule.plan_mode))
	var modifiers := {
		"health_multiplier": health_multiplier,
		"elite": false,
		"xp_reward": 0 if optional else definition.stage_xp(stage),
		"setup": _configure_spawned_boss.bind(definition, stage, regular_endless),
		# REWARD PROVENANCE (DamageSource), stamped at spawn: the optional boss
		# never earns kill currency, a boss bonus or qualified-time hits.
		"provenance": &"optional_boss" if optional else &"regular",
	}
	var enemy: Node3D = _spawn_director.spawn_definition(definition.enemy, modifiers, point)
	if enemy == null:
		_spawn_failed(delta)
		return
	current_boss = enemy
	if enemy.has_method("is_phase2") and _hazards != null and _hazards.has_method("has_unresolved_kind"):
		enemy.set("hazard_resolution_query", Callable(_hazards, "has_unresolved_kind"))
	if enemy.has_method(&"configure_stage_escalation") and _hazards != null and _hazards.has_method("has_unresolved_kind"):
		enemy.set("quake_resolution_query", Callable(_hazards, "has_unresolved_kind").bind(enemy.get_instance_id()))
	_boss_left_tree = false
	if enemy.has_method("set_arena_bounds"):
		enemy.set_arena_bounds(placement_bounds)
	# WORLD REGULAR BOSS: the solid footprints of a bounded area (opt-in hook).
	if enemy.has_method(&"set_blocked_zones"):
		enemy.call(&"set_blocked_zones", placement_blocked)
	if enemy.has_signal("relocation_requested"):
		enemy.relocation_requested.connect(_on_relocation_requested)
	enemy.tree_exiting.connect(_on_boss_tree_exiting.bind(enemy), CONNECT_ONE_SHOT)
	bosses_spawned += 1
	phase = Phase.ACTIVE
	_owned_hazard_ids.clear()
	_owned_hazard_source_id = enemy.get_instance_id()
	if enemy.has_method(&"owned_hazard_ids"):
		var owned: Array = enemy.call(&"owned_hazard_ids")
		for id: Variant in owned:
			_owned_hazard_ids.append(StringName(id))
	if optional:
		_optional_node_id = enemy.get_instance_id()
		_set_optional_status(OptionalStatus.ACTIVE)
	if hunter:
		_hunter_node_id = enemy.get_instance_id()
		hunter_last_emerge_distance = Vector2(point.x - _player.global_position.x,
			point.z - _player.global_position.z).length() if is_instance_valid(_player) else 0.0
		_set_hunter_status(HunterStatus.ACTIVE)
	_request_music(event_music_cue(definition))
	boss_spawned.emit(enemy)


func set_regular_boss_music_cue(cue: StringName) -> void:
	# WORLD BOSS MUSIC: the starting world's MapDefinition.regular_boss_music_cue,
	# set once by the Arena after configure(). Empty keeps the definition's cue.
	regular_boss_music_cue = cue


func event_music_cue(definition: BossDefinition) -> StringName:
	# The cue a spawned boss requests. Only the regular boss (scheduled events,
	# planned midbosses, the REGULAR FINALE substitute) takes the world cue; the
	# optional and hunter bosses always keep their own.
	if definition == boss and regular_boss_music_cue != &"":
		return regular_boss_music_cue
	return definition.music_cue if definition != null else &""


func _configure_spawned_boss(spawned_boss: Node3D, definition: BossDefinition, stage: int, regular_endless: bool) -> void:
	# The spawn "setup" hook (before add_child): the shipped configure_boss()
	# plus the STAGE ESCALATION decision, which the boss refuses unless its own
	# stage and identity gate pass (the Saint and the Pursuer never escalate).
	spawned_boss.configure_boss(definition, stage)
	if spawned_boss.has_method(&"configure_stage_escalation"):
		spawned_boss.call(&"configure_stage_escalation", regular_endless)


func _spawn_failed(delta: float) -> void:
	# Every failed emergence/spawn attempt retries next frame. A REGULAR event
	# keeps retrying. An OPTIONAL one gives up after
	# OPTIONAL_SPAWN_GIVE_UP_SECONDS of active play (broken data, impossible
	# room): the summon must never block the regular schedule forever.
	spawn_retries += 1
	if event_kind == EventKind.HUNTER and not warning_is_relocation:
		# THE HUNTER: an impossible spawn ends this ATTEMPT without reward
		# after hunter_spawn_give_up_seconds of active play (re-armed later).
		if is_finite(delta) and delta > 0.0:
			hunter_spawn_retry_seconds += delta
		if schedule != null and hunter_spawn_retry_seconds >= schedule.rules.hunter_spawn_give_up_seconds:
			hunter_spawn_give_ups += 1
			_end_hunter_attempt()
		return
	if event_kind == EventKind.REGULAR and not warning_is_relocation and is_plan_mode():
		# SURVIVAL PLAN: a midboss spawn that keeps failing ends this attempt as
		# a loss (re-armed or FAILED by the schedule), never a reward.
		if is_finite(delta) and delta > 0.0:
			midboss_spawn_retry_seconds += delta
		if midboss_spawn_retry_seconds >= schedule.rules.hunter_spawn_give_up_seconds:
			midboss_spawn_give_ups += 1
			midboss_spawn_retry_seconds = 0.0
			_on_boss_lost()
		return
	if event_kind != EventKind.OPTIONAL or warning_is_relocation:
		return
	if is_finite(delta) and delta > 0.0:
		optional_spawn_retry_seconds += delta
	if optional_spawn_retry_seconds >= OPTIONAL_SPAWN_GIVE_UP_SECONDS:
		_abort_optional()


# ------------------------------------------------------- optional events --

func optional_block_reason(elapsed: float) -> String:
	# "" when an optional event may begin NOW (see OPTIONAL EVENTS); otherwise
	# a short player-facing reason (shown on the disabled Summon card).
	# Each reason is a COMPLETE source sentence, translated where
	# it is displayed; it is never glued into another sentence.
	if not accepting or schedule == null:
		return LocText.mark("insight.run_is_over")
	if not optional_events_enabled:
		return LocText.mark("hud.not_available_in_this_mode")
	if not is_optional_definition_valid():
		return LocText.mark("insight.reflection_is_broken")
	if optional_status != OptionalStatus.DORMANT:
		return LocText.mark("insight.saint_already_answered_this_run")
	if phase != Phase.IDLE or is_boss_alive() or _live_boss_count() > 0:
		return LocText.mark("insight.another_boss_fight_is_underway")
	if schedule.is_due(elapsed):
		return LocText.mark("insight.scheduled_boss_is_arriving_first")
	return ""


func is_optional_definition_valid() -> bool:
	# Validated before anything is recorded, so broken data refuses the summon
	# (Leave stays available) instead of consuming the encounter.
	if optional_boss == null or optional_boss.enemy == null or optional_boss.patterns.is_empty():
		return false
	var enemy_definition := optional_boss.enemy
	if enemy_definition.scene == null or not enemy_definition.is_boss:
		return false
	return boss == null or enemy_definition != boss.enemy


func begin_optional_event(elapsed: float, anchor: Vector3, activation_id: StringName,
		insight: InsightState) -> bool:
	# Called by the Arena right after a confirmed summon (the activation id is
	# recorded and one completion slot is reserved in `insight`). Returns
	# false and changes NOTHING when the event may not begin; the Arena then
	# releases the reservation. Plays the arrival warning (see OPTIONAL EVENTS).
	if not optional_block_reason(elapsed).is_empty() or insight == null or not anchor.is_finite() \
			or activation_id == &"":
		return false
	# A caller cannot start an unconfirmed event or borrow a nonexistent hold.
	# The production model records both before handing control to this owner.
	if not insight.has_discovered(activation_id) or insight.get_reserved_count() <= 0:
		return false
	_elapsed = elapsed
	event_kind = EventKind.OPTIONAL
	optional_activation_id = activation_id
	optional_anchor = anchor
	_optional_insight = insight
	_optional_reservation_held = true
	optional_spawn_retry_seconds = 0.0
	optional_health_multiplier = 1.0
	if _spawn_director != null and _spawn_director.get("model") != null:
		var budget: SpawnBudget = _spawn_director.get("model")
		optional_health_multiplier = clampf(budget.health_multiplier(elapsed), 1.0, optional_boss.optional_health_scale_cap)
	optional_events_started += 1
	_set_optional_status(OptionalStatus.WARNING)
	_begin_warning(optional_boss.arrival_warning_seconds, false)
	return true


func commit_optional_reward() -> bool:
	# THE reward boundary of an optional victory. Returns true exactly once
	# per run, only after a genuine kill (status VICTORY) and only if the
	# completion id could be recorded with the reserved slot. A false result
	# means "grant nothing" (duplicate callback, replayed ledger id, no
	# victory). The Arena grants the bonus level + Cure only on true.
	if not accepting or optional_status != OptionalStatus.VICTORY or optional_reward_claims > 0 or _optional_insight == null \
			or optional_activation_id == &"":
		optional_reward_refusals += 1
		return false
	var completion := get_optional_completion_id()
	# Rank 0: the rank gate was checked at the summon; a later (debug) rank
	# change must not swallow a genuinely earned victory.
	if not _optional_insight.try_discover_reserved(completion, 0):
		optional_reward_refusals += 1
		_release_optional_reservation()
		return false
	# This summon's reservation was the one spent (the only holder).
	_optional_reservation_held = false
	optional_reward_claims += 1
	return true


func rearm_optional() -> bool:
	# WORLD OPTIONAL BOSS (see the header): an ABORTED or LOST event whose
	# reward was never claimed returns to DORMANT, so its owner may begin it
	# again later. Refused while an event or a live boss exists, after a
	# victory and after the result. Any transient hold was released already.
	if not accepting or optional_reward_claims > 0 or phase != Phase.IDLE or is_boss_alive():
		return false
	if optional_status != OptionalStatus.ABORTED and optional_status != OptionalStatus.LOST:
		return false
	_release_optional_reservation()
	optional_spawn_retry_seconds = 0.0
	_set_optional_status(OptionalStatus.DORMANT)
	return true


func get_optional_completion_id() -> StringName:
	if optional_activation_id == &"":
		return &""
	return StringName(String(optional_activation_id) + OPTIONAL_COMPLETION_SUFFIX)


func get_optional_snapshot() -> Dictionary:
	# Plain data for the debug inspector and validation (never gameplay).
	return {
		"source": "insight:%s" % optional_activation_id if optional_activation_id != &"" else "insight:(not summoned)",
		"definition": optional_boss.id if optional_boss != null else &"",
		"status": OptionalStatus.keys()[optional_status],
		"event_kind": EventKind.keys()[event_kind],
		"event_active": is_optional_event_active(),
		"regular_waiting": event_kind == EventKind.OPTIONAL and phase != Phase.IDLE \
			and schedule != null and schedule.is_due(_elapsed),
		"health_multiplier": optional_health_multiplier,
		"spawn_retry_seconds": optional_spawn_retry_seconds,
		"reservation_held": _optional_reservation_held,
		"started": optional_events_started,
		"defeats": optional_defeats,
		"losses": optional_losses,
		"aborts": optional_aborts,
		"reward_claims": optional_reward_claims,
		"reward_refusals": optional_reward_refusals,
		"completion_id": get_optional_completion_id(),
	}


func _set_optional_status(status: OptionalStatus) -> void:
	if optional_status == status:
		return
	optional_status = status
	optional_status_changed.emit(status)


func _release_optional_reservation() -> void:
	# Idempotent: the flag guarantees at most ONE release per summon.
	if _optional_reservation_held and _optional_insight != null:
		_optional_insight.release_slot()
	_optional_reservation_held = false


func _abort_optional() -> void:
	# The optional boss could not be spawned (see _spawn_failed). No reward,
	# reservation released, back to IDLE. Music never changed (it only
	# changes at the spawn), so nothing needs restoring.
	optional_aborts += 1
	_release_optional_reservation()
	phase = Phase.IDLE
	event_kind = EventKind.REGULAR
	warning_is_relocation = false
	current_boss = null
	_update_marker()
	_apply_pressure()
	_set_optional_status(OptionalStatus.ABORTED)


func _end_hunter_attempt() -> void:
	# A hunter attempt ended WITHOUT a kill (spawn give-up or lost actor): no
	# reward, the schedule re-arms it (RETRY) or gives up for the run
	# (FAILED). Music changed only if the boss had spawned; the caller of a
	# lost actor restores it. The REGULAR FINALE substitute shares this path
	# (the same finale slot); only its hunter status stays untouched.
	if not finale_substitute:
		hunter_losses += 1
	if schedule != null:
		schedule.finish_event(_elapsed, false)
	_evict_boss_hazards()
	phase = Phase.IDLE
	event_kind = EventKind.REGULAR
	warning_is_relocation = false
	current_boss = null
	_boss_left_tree = false
	_owned_hazard_ids.clear()
	_update_marker()
	_apply_pressure()
	if schedule != null and schedule.hunter_state == BossSchedule.HunterState.FAILED:
		_set_hunter_status(HunterStatus.FAILED)
	else:
		_set_hunter_status(HunterStatus.RETRY)


func _set_hunter_status(status: HunterStatus) -> void:
	# REGULAR FINALE: the substitute is not the hunter (no hunter status/toast).
	if hunter_status == status or finale_substitute:
		return
	hunter_status = status
	hunter_status_changed.emit(status)


func _choose_hunter_point() -> Vector3:
	# THE HUNTER's first arrival: a FIXED point arrival_distance away that is
	# OFF SCREEN when the warning starts (bounded: HUNTER_POINT_SAMPLES angles
	# at the full distance, then 1.5x). Bounded rooms use the shared ring
	# search. Falls back to the plain random point (still >= arrival_distance;
	# emergence is pushed to min_emerge_distance anyway).
	var feet := _player.global_position if is_instance_valid(_player) else Vector3.ZERO
	var start := placement_rng.randf() * TAU
	if AreaBounds.is_bounded(placement_bounds):
		var inside := AreaBounds.best_ring_point(placement_bounds, feet, hunter_boss.arrival_distance, _boss_wall_margin(), start,
			placement_blocked)
		return Vector3(inside.x, feet.y, inside.z)
	for distance_scale in [1.0, 1.5]:
		for index in range(HUNTER_POINT_SAMPLES):
			var angle := start + TAU * float(index) / float(HUNTER_POINT_SAMPLES)
			var candidate := Vector3(feet.x + cos(angle) * hunter_boss.arrival_distance * float(distance_scale), feet.y,
				feet.z + sin(angle) * hunter_boss.arrival_distance * float(distance_scale))
			if not is_point_on_screen(candidate):
				hunter_offscreen_points += 1
				return candidate
	return Vector3(feet.x + cos(start) * hunter_boss.arrival_distance, feet.y, feet.z + sin(start) * hunter_boss.arrival_distance)


func is_point_on_screen(point: Vector3) -> bool:
	# Ground point (and 1.5 m above it) inside the viewport grown by
	# HUNTER_OFFSCREEN_MARGIN. Without a usable camera nothing is on screen.
	if _camera == null or not is_instance_valid(_camera) or not _camera.is_inside_tree():
		return false
	var rect := _camera.get_viewport().get_visible_rect().grow(HUNTER_OFFSCREEN_MARGIN)
	for lift in [0.0, 1.5]:
		var probe := point + Vector3.UP * float(lift)
		if not _camera.is_position_behind(probe) and rect.has_point(_camera.unproject_position(probe)):
			return true
	return false


func safe_emerge_point(point: Vector3) -> Vector3:
	# The marked point, at the player's ground height, pushed out to at least
	# min_emerge_distance from the player's CURRENT position (spawn safety).
	# Distances come from the CURRENT event's definition (regular or optional).
	if not is_instance_valid(_player):
		return point
	var definition := _def()
	var feet := _player.global_position
	var offset := Vector3(point.x - feet.x, 0.0, point.z - feet.z)
	if offset.length() < definition.min_emerge_distance:
		if offset.length_squared() < 0.0001:
			offset = Vector3(0.0, 0.0, 1.0)
		offset = offset.normalized() * definition.min_emerge_distance
	var result := Vector3(feet.x + offset.x, feet.y, feet.z + offset.z)
	if AreaBounds.is_bounded(placement_bounds):
		# Bounded area: inside the walls (body radius + margin) AND still at
		# least min_emerge_distance from the player; if pushing out left the
		# room, take the first inside point on that ring (always exists in a
		# 96 x 72 m room), else the farthest inside point.
		# Only rings of AT LEAST the minimum radius are searched (never the
		# reduced radii of best_ring_point), then the farthest inside point;
		# is_fair_emerge_point() rejects anything that is still too close.
		var margin := _boss_wall_margin()
		if not AreaBounds.is_placeable(placement_bounds, placement_blocked, result, margin):
			var start := atan2(offset.z, offset.x)
			var found: Variant = null
			for ring_scale in [1.0, 1.25, 1.5, 2.0]:
				found = AreaBounds.ring_point(placement_bounds, feet, definition.min_emerge_distance * float(ring_scale), margin, start,
					placement_blocked)
				if found is Vector3:
					break
			if found is Vector3:
				result = found
			else:
				result = AreaBounds.farthest_inside_point(placement_bounds, feet, margin, placement_blocked)
			result.y = feet.y
	return result


func is_fair_emerge_point(point: Vector3) -> bool:
	# Inside the walls (when bounded) AND at least min_emerge_distance from
	# the player's current position. Always true for the endless desert.
	if not is_instance_valid(_player) or not AreaBounds.is_bounded(placement_bounds):
		return true
	var feet := _player.global_position
	var distance := Vector2(point.x - feet.x, point.z - feet.z).length()
	return distance >= _def().min_emerge_distance - 0.001 \
		and AreaBounds.contains(placement_bounds, point, _boss_wall_margin() - 0.001) \
		and AreaBounds.is_clear(placement_blocked, point, _boss_wall_margin() - 0.001)


func _choose_point() -> Vector3:
	# A fixed point arrival_distance from the player in a random direction.
	# In a bounded room the same single random angle is the start of a
	# bounded ring search for a point inside the walls.
	# An optional boss's FIRST arrival rises straight through the mirror
	# (direction player -> anchor); optional relocations use a random angle.
	# Optional events draw from optional_rng only (see OPTIONAL EVENTS).
	var definition := _def()
	var feet := _player.global_position if is_instance_valid(_player) else Vector3.ZERO
	var optional := event_kind == EventKind.OPTIONAL
	var rng := optional_rng if optional else placement_rng
	var angle := rng.randf() * TAU
	if optional and not warning_is_relocation:
		var toward := Vector2(optional_anchor.x - feet.x, optional_anchor.z - feet.z)
		if toward.length_squared() > 0.01:
			angle = atan2(toward.y, toward.x)
	var offset := Vector3(cos(angle), 0.0, sin(angle)) * definition.arrival_distance
	if AreaBounds.is_bounded(placement_bounds):
		var inside := AreaBounds.best_ring_point(placement_bounds, feet, definition.arrival_distance, _boss_wall_margin(), angle,
			placement_blocked)
		return Vector3(inside.x, feet.y, inside.z)
	return Vector3(feet.x + offset.x, feet.y, feet.z + offset.z)


func _def() -> BossDefinition:
	# The definition of the CURRENT (or most recently started) event.
	if event_kind == EventKind.OPTIONAL and optional_boss != null:
		return optional_boss
	if event_kind == EventKind.HUNTER and hunter_boss != null and not finale_substitute:
		return hunter_boss
	return boss


func _boss_wall_margin() -> float:
	# The boss body radius plus one metre of air to the wall.
	var radius := 1.1
	var definition := _def()
	if definition != null and definition.enemy != null:
		radius = definition.enemy.radius
	return radius + 1.0


func _on_relocation_requested(boss_node: Node3D) -> void:
	# The boss burrowed (player far away). Show a new, shorter warning near
	# the player; the same boss re-emerges there (never a second boss). This
	# also keeps a kited OPTIONAL fight alive: it follows the player instead
	# of being lost, and travel stays blocked by is_event_active().
	if boss_node != current_boss or phase != Phase.ACTIVE or not accepting:
		return
	_begin_warning(_def().relocate_warning_seconds, true)


func on_boss_defeated(enemy: Node3D, elapsed: float) -> bool:
	# Called by Arena._on_enemy_defeated for a node of group "bosses", inside
	# the single kill path (XP already awarded there). Returns true if this
	# was the current boss. An OPTIONAL boss never reaches the
	# schedule; it only sets the optional status to VICTORY (the Arena then
	# calls commit_optional_reward()).
	# Only the real death pipeline can finish an event. A stale signal or a
	# live actor passed by an external caller must never commit a victory.
	if not is_instance_valid(enemy) or enemy != current_boss or not enemy.is_dead:
		return false
	_elapsed = elapsed
	var optional := event_kind == EventKind.OPTIONAL
	var hunter := event_kind == EventKind.HUNTER
	if optional:
		optional_defeats += 1
	else:
		schedule.finish_event(elapsed, true)
		bosses_defeated += 1
		if hunter and not finale_substitute:
			hunter_defeats += 1
	current_boss = null
	phase = Phase.IDLE
	warning_is_relocation = false
	# Evict with the CURRENT event's patterns, then return to the regular kind.
	_evict_boss_hazards()
	_owned_hazard_ids.clear()
	event_kind = EventKind.REGULAR
	_update_marker()
	_apply_pressure()
	# Map music returns on the next PLAYING frame (never behind a result).
	_music_restore_pending = accepting
	if optional:
		_set_optional_status(OptionalStatus.VICTORY)
	if hunter:
		_set_hunter_status(HunterStatus.DEFEATED)
	return true


func _on_boss_lost() -> void:
	# The boss left without a kill (only tests or a bug can cause this).
	# A lost OPTIONAL boss pays nothing, releases its reserved
	# completion slot and never touches the schedule.
	var optional := event_kind == EventKind.OPTIONAL
	if event_kind == EventKind.HUNTER:
		# THE HUNTER: no reward; re-armed or FAILED by the schedule. The boss
		# music it started is handed back on the next PLAYING frame.
		bosses_lost += 1
		_end_hunter_attempt()
		_music_restore_pending = accepting
		return
	if optional:
		optional_losses += 1
		_release_optional_reservation()
	else:
		var midboss := schedule.active_midboss if schedule != null and schedule.plan_mode else -1
		if schedule != null:
			schedule.finish_event(_elapsed, false)
		bosses_lost += 1
		if midboss >= 0 and schedule.midboss_state(midboss) == BossSchedule.PlanState.FAILED:
			# SURVIVAL PLAN: attempts exhausted: visible, no reward.
			plan_midboss_skipped.emit(midboss, &"attempts")
	current_boss = null
	_boss_left_tree = false
	phase = Phase.IDLE
	warning_is_relocation = false
	_evict_boss_hazards()
	# The lost actor's declared ids are settled (see _evict_owned_ids).
	_owned_hazard_ids.clear()
	event_kind = EventKind.REGULAR
	_music_restore_pending = accepting
	if optional:
		_set_optional_status(OptionalStatus.LOST)


func _on_boss_tree_exiting(enemy: Node3D) -> void:
	if enemy == current_boss:
		_boss_left_tree = true


func shutdown() -> void:
	# Result screen: freeze for good and cancel any pending music hand-over.
	accepting = false
	_music_restore_pending = false
	# Results cancel the active encounter, including its transient ledger
	# hold. The activation remains remembered; cancellation never pays loot.
	_release_optional_reservation()
	if optional_status in [OptionalStatus.WARNING, OptionalStatus.ACTIVE]:
		_set_optional_status(OptionalStatus.ABORTED)
	# THE HUNTER: only its OWN pending telegraphs end with the run (no other
	# hazard is touched); its status stays as it was (no victory invented).
	if event_kind == EventKind.HUNTER:
		_evict_boss_hazards()
	else:
		# STAGE ESCALATION: an escalated Abomination's OWN quake bands end with
		# the run too (only its declared ids; empty for every other boss, so
		# the shipped slam/pulse behaviour at a result is unchanged).
		_evict_owned_ids()
	# WORLD REGULAR BOSS: a boss with its own attack effects (the Gravekeeper's
	# gates and souls) hides them with its evicted pieces (opt-in hook).
	if _boss_valid() and current_boss.has_method(&"clear_attack_presentation"):
		current_boss.call(&"clear_attack_presentation")
	if _marker != null:
		_marker.visible = false
	if _spawn_director != null:
		_spawn_director.set_event_pressure(false)


func debug_force_event(elapsed: float) -> void:
	# Validation hook: make the next event due now (the normal path follows).
	if accepting and phase == Phase.IDLE and schedule != null and not schedule.event_active and not schedule.finished:
		schedule.next_event_time = elapsed


# ---------------------------------------------------------------- internals --

func _boss_valid() -> bool:
	return current_boss != null and is_instance_valid(current_boss)


func _live_boss_count() -> int:
	var count := 0
	if not is_inside_tree():
		return 0
	for node in get_tree().get_nodes_in_group(&"bosses"):
		if is_instance_valid(node) and not node.is_queued_for_deletion() and not node.is_dead:
			count += 1
	return count


func _apply_pressure() -> void:
	# Instance-local add pressure for this frame (see SpawnDirector BOSS
	# EVENTS). A crowd that is larger than the event cap when the warning
	# starts is thinned gradually: at most THIN_PER_FRAME far, off-screen
	# ordinary enemies dissolve per frame (no rewards; carrier/boss exempt).
	if _spawn_director == null or schedule == null:
		return
	var active := phase != Phase.IDLE
	_spawn_director.set_event_pressure(active, schedule.rules.boss_income_scale,
		schedule.rules.boss_live_cap, schedule.rules.rescue_reserved_slots)
	if active:
		_spawn_director.thin_crowd(THIN_PER_FRAME, THIN_MIN_DISTANCE)


func _evict_boss_hazards() -> void:
	# A dead boss's pending slam/pool markers fade out at once (the CURRENT
	# event's definition: callers evict before resetting event_kind).
	var definition := _def()
	if _hazards == null or not _hazards.has_method("evict_kind") or definition == null:
		return
	for pattern in definition.patterns:
		if pattern.slam_hazard != null:
			_hazards.evict_kind(pattern.slam_hazard.id)
		if pattern.pulse_hazard != null:
			_hazards.evict_kind(pattern.pulse_hazard.id)
	# Ids the boss declared itself (owned_hazard_ids; the Gravebound Pursuer's
	# shaped pieces, an escalated Abomination's quake bands). Only those ids,
	# never another owner's hazards.
	_evict_owned_ids()


func _evict_owned_ids() -> void:
	if _hazards == null or not _hazards.has_method("evict_kind"):
		return
	if _owned_hazard_source_id == 0:
		return
	for id in _owned_hazard_ids:
		_hazards.evict_kind(id, _owned_hazard_source_id)


func _request_music(cue: StringName) -> void:
	# The single place this node changes music. GameAudio's generation tokens
	# make every older fade/hand-over stale automatically.
	music_history.append(cue)
	if music_history.size() > HISTORY_LIMIT:
		music_history.remove_at(0)
	if cue == &"":
		GameAudio.stop_music(0.6)
	else:
		GameAudio.play_music(cue)


# ------------------------------------------------------------------ marker --

func _build_marker() -> void:
	# One reusable ground marker: a ring at the emergence point, a disc that
	# grows with the countdown, and a tall translucent beam visible from far
	# away. top_level, unshaded, no shadows; hidden while not warning.
	if _marker != null:
		return
	_marker = Node3D.new()
	_marker.name = "BossArrivalMarker"
	_marker.top_level = true
	_marker.visible = false
	add_child(_marker)
	_marker_ring_material = _make_material(Color(MARKER_COLOR.r, MARKER_COLOR.g, MARKER_COLOR.b, 0.9))
	var ring := MeshInstance3D.new()
	var torus := TorusMesh.new()
	torus.inner_radius = MARKER_RING_RADIUS - 0.18
	torus.outer_radius = MARKER_RING_RADIUS
	torus.rings = 40
	ring.mesh = torus
	ring.material_override = _marker_ring_material
	ring.position.y = 0.06
	ring.scale = Vector3(1.0, 0.3, 1.0)
	ring.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_marker.add_child(ring)
	_marker_disc_material = _make_material(Color(0.55, 0.38, 0.18, 0.55))
	_marker_disc = MeshInstance3D.new()
	var disc := CylinderMesh.new()
	disc.top_radius = MARKER_RING_RADIUS
	disc.bottom_radius = MARKER_RING_RADIUS
	disc.height = 0.02
	disc.radial_segments = 32
	_marker_disc.mesh = disc
	_marker_disc.material_override = _marker_disc_material
	_marker_disc.position.y = 0.04
	_marker_disc.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_marker.add_child(_marker_disc)
	_marker_beam_material = _make_material(Color(MARKER_COLOR.r, MARKER_COLOR.g, MARKER_COLOR.b, 0.22))
	var beam := MeshInstance3D.new()
	var column := CylinderMesh.new()
	column.top_radius = 0.35
	column.bottom_radius = 0.7
	column.height = 14.0
	beam.mesh = column
	beam.material_override = _marker_beam_material
	beam.position.y = 7.0
	beam.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_marker.add_child(beam)


func build_arrival_marker_preview() -> Node3D:
	# RENDER WARM-UP ONLY (docs/ARCHITECTURE.md "Run entry and render preparation"): the ONE shipped arrival
	# marker (_build_marker: same meshes and materials) shown mid-countdown on a
	# director that was NEVER configured (no schedule, player, spawn director,
	# music or RNG). Refused on a configured director, so a live run's marker,
	# warning or schedule is never touched.
	if schedule != null:
		return null
	_build_marker()
	_marker.visible = true
	_marker_disc.scale = Vector3(0.6, 1.0, 0.6)
	return _marker


func _update_marker() -> void:
	# Derived from the warning countdown only, so it freezes with the run.
	if _marker == null:
		return
	if phase != Phase.WARNING or not accepting:
		_marker.visible = false
		return
	_marker.visible = true
	_marker.global_position = warning_point
	var progress := 1.0 - clampf(warning_remaining / maxf(warning_total, 0.001), 0.0, 1.0)
	var grow := lerpf(0.15, 1.0, progress)
	_marker_disc.scale = Vector3(grow, 1.0, grow)
	# The ring blinks faster as the emergence approaches (3 -> 9 Hz).
	var rate := lerpf(3.0, 9.0, progress)
	var blink := fmod((warning_total - warning_remaining) * rate, 1.0) < 0.55
	_marker_ring_material.albedo_color.a = 0.95 if blink else 0.35
	_marker_beam_material.albedo_color.a = 0.12 + 0.2 * progress


static func _make_material(color: Color) -> StandardMaterial3D:
	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	material.albedo_color = color
	return material
