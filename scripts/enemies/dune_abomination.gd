extends "res://scripts/enemies/enemy.gd"

# ---------------------------------------------------------------------------
# THE DUNE ABOMINATION: the first boss. A huge, hunched, infected
# desert brute with dragging club arms. It is still an Enemy (enemy.gd), so
# bullets, crits, Execution (damage only, never an instant kill), bleed,
# the saber test, knockback resistance, kill XP and the ONE `defeated`
# signal all work exactly as for every other enemy. This script adds the
# boss behavior on top through the enemy.gd hooks.
#
# STATE MACHINE (one enum, one _set_state() boundary, like the Jackal)
#   EMERGE    rises out of the sand at the point the BossDirector marked
#             during its arrival warning. Harmless: no contact infection, no
#             body push. It can already be shot.
#   APPROACH  turns towards the player at most turn_rate_degrees per second
#             and walks along its heading (catch-up speed when far away).
#             An attack may start only when ALL of these hold:
#               - the attack cooldown has elapsed (first_attack_delay after
#                 emerging, then the last pattern's cooldown, except for
#                 one fully warned follow-up after a completed sprint);
#               - the boss has been ON SCREEN for min_visible_seconds,
#                 screen_margin pixels inside the edge (no off-screen attack);
#               - some pattern's [min_range, max_range] contains the distance.
#             Far away for too long -> BURROW (relocation, see below).
#             Only this boss anticipates a moving target on the initial
#             lane and pulse ring. The lane is drawn with that lead already
#             applied. A charge still gets its full RECOVERY before the
#             short approach and one chance to chain into a slam or quake.
#   WINDUP    stands still for the pattern's windup. Aim and ground positions
#             were SNAPSHOTTED on entry and never follow the player:
#               CHARGE  a ground lane exactly as wide as the body sweep shows
#                       the path and fills up as the sprint approaches;
#               SLAM    one centre disc and a ring of pulse discs were
#                       requested from the HazardField on entry; their WARNING
#                       phase is the telegraph and their ACTIVE phase the hurt.
#             Every windup lasts at least BossAttackPattern.HARD_MIN_TELEGRAPH
#             (0.65 s). Knockback is ignored from here until RECOVERY, so
#             nothing can push the body off the marked lane.
#   ATTACK    CHARGE: committed sprint along the snapshot (not homing) until
#             charge_distance is covered, a wall or the player blocks it, or
#             a safety time. It passes ordinary enemies (_passes_enemy_bodies).
#
# BODY (enemy.gd BODY COLLISIONS)
# Present (solid, blocks the player) only in APPROACH/WINDUP/ATTACK/RECOVERY
# (is_grounded). Immovable by walking pushes and knocked neighbours
# (body_shove_resistance 1.0 in its data); an obstacle, never a pushable.
#             SLAM: planted for attack_seconds while the discs fire.
#   RECOVERY  stands still, dim purple glow: the punish window.
#   BURROW    (relocation) sinks into the sand, intangible, then HIDDEN.
#   HIDDEN    waits, intangible and invisible, until BossDirector shows a new
#             marked warning near the player and calls emerge_at().
#   DEATH     entered once from _on_death(); a long collapse, then freed.
#
# HOW IT HURTS (no second damage path; player health contract)
# Only REAL attacks hurt, each with an EXPLICIT frozen player profile:
#   CHARGE  the body during the committed sprint (ATTACK + CHARGE pattern),
#           the pattern's hp_damage / infects / attack_key frozen at the windup
#           start (abomination_burrowing_charge, saint_mirror_lunge: 40 HP, no
#           infection), at most ONE accepted hit per charge
#           (current_player_attack / commit_player_hit, geometry = the polled
#           ContactArea of the sprinting body)
#   SLAM / VOLLEY / QUAKE (and the Pursuer's pieces): HazardField hazards with
#           their own profiles, judged by the same poll
# The body is HARMLESS while it emerges, approaches, winds up, slams,
# recovers or burrows (plain body contact never infects in any state);
# no boss melee was invented. Everything goes through the ONE player judge
# (CombatController._try_contact_hit -> RunState.apply_player_hit) with the
# same 2 s immunity, Sand Step protection and cures-first order as any
# attack. This script never calls RunState and never touches the player's
# movement or camera.
#
# PAUSE / RESULT / RESTART
# Every timer is advanced from _physics_process (enemy.gd), which stops while
# the tree is paused (pause menu, upgrade modal, result screen). There is no
# Timer node; the only tweens are node-bound cosmetic ones (hit flash, death
# collapse) that pause with the tree and die with the scene on Restart/Title.
#
# BODY
# Code-built placeholder (boxes, spheres, prisms) sharing hit_material, so
# the white hit flash and the death squash cover it. The real hitbox is the
# capsule from enemy.tscn sized by data/enemies/dune_abomination.tres
# (radius 1.1 m, height 3.0 m), so bullets on the Y = 0.9 plane always hit.
#
# STAGE ESCALATION (Abomination Escalation; numbers: AbominationEscalation,
# data/bosses/dune_abomination_escalation.tres)
# The BossDirector calls configure_stage_escalation(regular) in the spawn
# setup, right after configure_boss() and BEFORE add_child(). It is decided
# ONCE and only enables when ALL hold: a REGULAR scheduled Endless event
# (never Timed Survival, the optional Saint or the hunter), stage >=
# first_stage (2: the nominal 600 s appearance; every later regular stage gets
# the SAME bounded upgrade), this node's script IS this file (the Thirsting
# Saint and the Gravebound Pursuer EXTEND it and are refused by identity) and
# the boss/enemy id is the Abomination's. Then, on this node's sanitized
# BossDefinition COPY only: approach and catch-up x1.15 (2.8 -> 3.22,
# 5.0 -> 5.75 m/s, hard capped at 6), plus the GRAVE QUAKE pattern. Charge,
# turn rate, windups, slam/pulse counts and HP/XP/recovery scaling never change.
#   GRAVE QUAKE  WINDUP: the boss raises both club arms and trembles; the six
#                ARC pieces (3 rings x 2, HazardShape.Style.QUAKE) are planned
#                around the SNAPSHOTTED centre with the gap axis on the
#                SNAPSHOTTED player bearing and requested at once (their
#                WARNING is the marker). ATTACK: planted, pounding the sand
#                once per ring beat (alternating lead arm, accent flash).
#                The boss leaves ATTACK only when the HazardField reports no
#                unresolved quake piece (quake_resolution_query, the field's
#                OWN clocks), bounded by quake_resolve_grace_seconds; and no
#                later attack may START while any quake piece is unresolved.
#   LOOK         ashen skin tint, brighter ash-green pustules, glowing cracks
#                on both clubs (6 extra shared-geometry parts), green eyes and
#                a faint green idle glow; the accent heats up during the quake.
#   CLEANUP      owned_hazard_ids() names the quake id ONLY when escalated:
#                the director evicts exactly it on death, loss and result.
#
# PIXEL PRESENTATION (Abomination pixel effects; scripts/presentation/abomination_pixel_fx.gd,
# the quake pieces: scripts/presentation/abomination_quake_view.gd)
# Opt-in ONLY when pixel_identity_ok(): this node's script resource_path IS
# ABOMINATION_SCRIPT_PATH and its boss / enemy / definition ids are the
# Abomination's - stage 1 and escalated alike (never gated on escalation). The
# Thirsting Saint and the Gravebound Pursuer extend this script and keep the
# original box lane, markers and cues (pixel_fx stays null for them).
#   CHARGE    the lane is pixel cells of the EXACT committed rectangle
#             (aim_origin - dir * get_lane_half_width(), get_lane_length(),
#             continuous snapshot yaw) from the first WINDUP frame with a
#             progressive fill; fully lit while the REAL ATTACK sprint runs;
#             hidden at RECOVERY as before. One small dust accent at the real
#             ATTACK entry; sand puffs spaced along the ACTUAL per-step
#             displacement after move_and_slide (walls / player applied), none
#             after RECOVERY, BURROW or death. No extra cue, damage or burst.
#   RELOCATE  sinking chips at the real BURROW entry, cleared at HIDDEN;
#             rising chips at every real EMERGE entry (arrival / emerge_at).
#             Targetability, intangibility, sounds and the director handoff
#             are unchanged (boss_burrow / boss_emerge still play here once).
# Everything is presentation only: no state, timer, RNG draw, slot or cue.
#
# CHARGE TRACKING (docs/ARCHITECTURE.md "Charge
# tracking"). Applies to a CHARGE pattern that opts in (Burrowing Charge,
# Mirror Lunge) of a boss BOUND to a run (enemy.gd "charge impacts (charge tracking)",
# MIGRATION BOUNDARY); frozen on WINDUP entry. Other patterns, other bosses and
# never-bound bosses keep the exact straight sprint and the ContactArea poll.
#   TRACKING   only the first tracking_window_fraction of the REAL sprint
#              (nominal distance) may turn the heading (aim_direction / facing)
#              towards the player's current position, bounded per second and
#              by a cumulative absolute budget (ChargeTracking); then locked.
#              aim_origin keeps the windup snapshot; speed, distance budget,
#              windup, reflection, recovery and cooldown are unchanged. In a
#              BOUNDED room the sprint never runs past the room's wall along
#              its CURRENT heading (it ends there, like the snapshot clip).
#   PLAYER HIT a SWEPT contact of each step's ACTUAL displacement replaces the
#              polled ContactArea (ChargeImpacts PLAYER); offered to the next
#              poll, expiring at the boss's next step; ONE accepted hit per
#              charge (unchanged ledger).
#   ENEMIES    each normal unit swept by the sprint takes enemy_damage ONCE per
#              charge through its own provenance gate (enemy-owned source and
#              instigator: enemy-interaction ASSIST / NONE routes, never player credit,
#              poison chains rooted in the enemy) and ONE forward shove
#              (resistance, terrain). Bosses, the charger itself included, are
#              immune; the player is never shoved.
#   WARNING    the windup lane stays the exact snapshot rectangle; under it the
#              subtle ChargeFanView shows everywhere the tracked sprint can
#              reach. During the sprint the lane is re-placed on the REMAINING
#              path from the body's actual position and heading (move_lane)
#              and the fan shrinks with the remaining correction; at the lock
#              the fan disappears. The rise / sink presentation is untouched.
#   END PATHS  RECOVERY after a natural end keeps only the last step's contact
#              for one poll; death, burrow, travel / result
#              (cancel_tracked_charge) void it and close the ledger.
#
# ESCALATION PHASE 2 (approved addition, ESCALATED identity only: the gate of
# STAGE ESCALATION above - this exact script and ids, a regular Endless event,
# stage >= 2; first appearances, Timed Survival, the Saint, the Pursuer and
# optional / hunter events are untouched; no health-based phase exists).
# Numbers: AbominationEscalation's escalated charge-tracking / slam-orbit exports (the shipped .tres).
#   ESCALATED TRACKING  the Burrowing Charge's frozen profile becomes 50 % of
#              the nominal sprint at <= 60 deg/s, <= 30 deg cumulative (instead
#              of 35 % / 45 / 18), frozen on WINDUP entry like every profile.
#              Speed, range, windup, recovery and the 40 HP non-infecting player
#              profile are unchanged.
#   SLAM ORBIT each admitted slam freezes ONE HazardOrbit (scripts/hazards/
#              hazard_orbit.gd): centre = the slam's snapshotted centre, the
#              existing 5.5 m ring radius, 30 deg/s, the escalation's 1.5 s
#              ACTIVE seconds, and a direction that ALTERNATES per admitted
#              orbit slam (orbit_slams_admitted: +1, -1, +1, ...; no RNG draw,
#              the ring's start angle keeps its existing single behavior_rng
#              draw). The six OUTER columns are requested through
#              orbit_hazard_requested with a private boss_pulse recipe copy
#              (only active_seconds = 1.5; warning 1.7 s, 30 HP, no infection,
#              id, caps and cue unchanged). The central boss_slam column stays
#              an ordinary static request.
#   PLANTED    the boss leaves ATTACK only after attack_seconds AND once the
#              orbit reports no live column (every column finished ACTIVE,
#              was evicted or freed), bounded by slam_orbit_hold_limit (pulse
#              warning - windup + active + cleanup grace); no attack may start
#              while the last orbit is unresolved, so no charge overlaps it.
#   MISSING    (missing-request retirement) a request the HazardField refused or dropped never
#              becomes a column. When the hold limit expires (the grace
#              boundary, slam_orbit_grace_expiries) the orbit retires exactly
#              those missing requests (HazardOrbit.retire_missing; counted in
#              slam_orbit_requests_retired, `requested` kept), so a later
#              attack is possible again; a still live registered column keeps
#              blocking until its own clock ends it. No new timer, no re-request.
# ---------------------------------------------------------------------------

enum BossState { EMERGE, APPROACH, WINDUP, ATTACK, RECOVERY, BURROW, HIDDEN, DEATH }

# The BossDirector waits for this after a burrow (see HIDDEN).
signal relocation_requested(boss_node: Node3D)
# ESCALATION PHASE 2 (SLAM ORBIT): one outer column of an escalated slam with its
# frozen HazardOrbit (CombatController._on_orbit_hazard_requested).
signal orbit_hazard_requested(definition: HazardDefinition, position: Vector3, orbit: RefCounted)

const BOSS_GROUP := &"bosses"
const TELEGRAPH_GLOW := Color(1.0, 0.32, 0.06)
const RECOVERY_GLOW := Color(0.55, 0.2, 0.85)
const LANE_COLOR := Color(1.0, 0.24, 0.08)
const SKIN_SPOT_COLOR := Color(0.62, 1.0, 0.25)
const BONE_COLOR := Color(0.88, 0.82, 0.68)
const EYE_COLOR := Color(1.0, 0.85, 0.2)
const STATE_HISTORY_LIMIT := 64
# Extra seconds a charge may last beyond distance / speed (blocked sprint).
const CHARGE_TIME_MARGIN := 0.3
# A pattern may not be chosen a third time in a row while another fits.
const MAX_PATTERN_STREAK := 2
# STAGE ESCALATION (see the header).
const ESCALATION_DEFAULT := preload("res://data/bosses/dune_abomination_escalation.tres")
const ABOMINATION_SCRIPT_PATH := "res://scripts/enemies/dune_abomination.gd"
const QUAKE_HAZARD_ID := &"abomination_quake"
# Seconds an arm stays down in the sand after each quake beat.
const QUAKE_POUND_SECONDS := 0.16
# PIXEL PRESENTATION (see the header).
const AbominationPixelFx := preload("res://scripts/presentation/abomination_pixel_fx.gd")
const PIXEL_BOSS_ID := &"dune_abomination"
const LANE_LIFT := 0.07
# CHARGE TRACKING (see the header).
const ChargeTracking := preload("res://scripts/enemies/ai/charge_tracking.gd")
const ChargeFanView := preload("res://scripts/presentation/charge_fan_view.gd")
const AbominationPixelArt := preload("res://scripts/presentation/abomination_pixel_art.gd")
# ESCALATION PHASE 2 (see the header).
const HazardOrbitModel := preload("res://scripts/hazards/hazard_orbit.gd")

@export var escalation: AbominationEscalation = ESCALATION_DEFAULT

var boss: BossDefinition
var stage: int = 1
# Recovery/cooldown factor for this stage (BossDefinition STAGES).
var recovery_scale: float = 1.0
var state: BossState = BossState.EMERGE
# Seconds of ACTIVE play spent in the current state.
var state_time: float = 0.0
# Horizontal unit heading; the body turns towards the player at a bounded
# rate and walks along this vector.
var facing := Vector3(0.0, 0.0, 1.0)
var cooldown_remaining: float = 0.0
# Continuous on-screen time (resets whenever it leaves the screen).
var visible_time: float = 0.0
# Continuous time spent farther than relocate_distance.
var far_time: float = 0.0
# The pattern being telegraphed/performed (a sanitized copy), else null.
var active_pattern: BossAttackPattern = null
var windup_seconds: float = 0.0
# SNAPSHOT taken on WINDUP entry: start point and unit direction.
var aim_origin := Vector3.ZERO
var aim_direction := Vector3.ZERO
var charge_travelled: float = 0.0
var slam_center := Vector3.ZERO
var pulse_positions: Array[Vector3] = []
var last_pattern_id: StringName = &""
var pattern_streak: int = 0
var relocation_pending := false
# Test hook: -1 uses the real camera, 0 forces "off screen", 1 "on screen".
var screen_check_override: int = -1
# BOUNDED ROOMS (area travel). The BossDirector passes the area's walls
# (empty rect = the endless desert). On WINDUP entry of a CHARGE the sprint
# length is SNAPSHOTTED as min(pattern distance, free distance to the wall
# minus the body radius), so the marked lane ends exactly where the body
# will stop instead of promising a path through the wall. Unbounded areas
# keep the full pattern distance (the open-desert behaviour is unchanged).
var arena_bounds: Rect2 = Rect2()
var charge_distance_snapshot: float = -1.0
# False while underground (BURROW, HIDDEN): bullet rays skip the capsule.
var _tangible := true

# Diagnostics for validation (never read by gameplay).
var state_history: Array[int] = [BossState.EMERGE]
var windups_started: int = 0
# ENEMY INTERACTIONS (docs/ARCHITECTURE.md "Enemy interactions"):
# the AUTHORITATIVE identity of ONE committed attack. Incremented exactly once
# at the top of _start_windup (the Abomination, the Saint and the Pursuer all
# commit through it), BEFORE any piece is requested, so every hazard piece of
# one attack (slam centre + pulses, every Grave Quake band, every Weeping Pool
# of a volley, every Pursuer cleave / furrow / ring piece) is requested under
# the SAME serial and a genuine later attack always gets a new one. The run's
# EnemyInteractions reads it ONCE when a piece is requested (frozen into the
# piece's EnemyEffectContext) and never again. Unlike windups_started (which
# counts WINDUP entries) it is never read by gameplay of this boss.
var hazard_attack_serial: int = 0
var attacks_by_id: Dictionary = {}
var last_windup_seconds: float = 0.0
var knockback_ignored: int = 0
var relocations: int = 0
var emergences: int = 0

var behavior_rng := RandomNumberGenerator.new()
var body_root: Node3D
var arm_pivots: Array[Node3D] = []
const AbominationMotion := preload("res://scripts/presentation/actors/abomination_motion.gd")
const BossMotion := preload("res://scripts/presentation/actors/boss_motion.gd")
var _sheet: BossMotion
var lane: MeshInstance3D
var lane_fill: MeshInstance3D
var lane_material: StandardMaterial3D
var lane_fill_material: StandardMaterial3D
var _body_height: float = 3.0

# STAGE ESCALATION state (see the header). escalation_tune is the sanitized
# private copy; null until configure_stage_escalation() ran.
var escalation_tune: AbominationEscalation = null
# Both encounters use the private tuning copy for interception. Never
# inherited by the Saint, the Pursuer or a foreign definition.
var _tactics: AbominationEscalation
var _finisher_pending := false
var escalation_active := false
var escalation_decided := false
# The BossDirector binds HazardField.has_unresolved_kind here (field clocks).
var quake_resolution_query: Callable = Callable()
# The CURRENT quake's pieces, centre and gap axis (snapshotted on windup).
var quake_shapes: Array[HazardShape] = []
var quake_center := Vector3.ZERO
var quake_gap_bearing: float = 0.0
# Decisions in a row where the quake fitted but another move was chosen.
var quake_skips: int = 0
var quake_hazard_struck: HazardDefinition
var quake_hazard_quiet: HazardDefinition
# Diagnostics (validation; never read by gameplay).
var escalation_base_speeds := Vector2.ZERO
var quakes_planned: int = 0
var quake_pieces_requested: int = 0
var quake_tell_cues: int = 0
var quake_resolution_waits: int = 0
var quake_grace_expiries: int = 0
var quakes_forced_by_skip: int = 0
var quake_pound_beat: int = -1
var escalation_accent_heat: float = 0.0
var _escalation_accent_material: StandardMaterial3D
var _abom_eye_material: StandardMaterial3D
var _abom_pustule_material: StandardMaterial3D
# PIXEL PRESENTATION (null for subclasses and foreign identities).
var pixel_fx: AbominationPixelFx = null
# Position at the previous charge step (ACTUAL displacement for the puffs).
var _trace_from := Vector3.ZERO
# HOW IT HURTS (player health): the frozen context of the current windup, its
# once-per-charge ledger and a diagnostic counter.
var _boss_attack: MeleeAttackContext = null
var _boss_hit_landed := false
var boss_hits_accepted: int = 0
# CHARGE TRACKING (see the header). Frozen on WINDUP entry of a
# CHARGE: whether this attack is bound (tracked / swept), its profile and its
# enemy-owned provenance.
var tracking := ChargeTracking.new()
var impacts: ChargeImpactsModel = null
var fan: ChargeFanView = null
var _charge_bound := false
var _tracking_profile: ChargeTracking.Profile = null
var _charge_provenance: HitProvenance = null
var _sweep_from := Vector3.ZERO
var _sweep_player_from := Vector3.INF
var _sweep_contact := false
var _sweep_contact_flight: int = 0
var sweep_contacts: int = 0
var sweep_contacts_voided: int = 0
var wall_room_stops: int = 0
# ESCALATION PHASE 2 (see the header). The orbit of the CURRENT / last slam, the
# run-owned alternation counter, the private orbit pulse recipe and the hold.
var current_slam_orbit: RefCounted = null
var orbit_slams_admitted: int = 0
var slam_orbit_hold_limit: float = 0.0
var _orbit_pulse_recipe: HazardDefinition = null
var escalated_tracking_attacks: int = 0
var slam_orbit_hold_steps: int = 0
var slam_orbit_grace_expiries: int = 0
# Missing-request retirement: orbit requests retired as never created at a hold expiry (diagnostic).
var slam_orbit_requests_retired: int = 0


func configure_boss(boss_definition: BossDefinition, stage_value: int) -> void:
	# Called by BossDirector BEFORE add_child() (through the SpawnDirector's
	# "setup" hook). Works on a sanitized copy; the shared data is read-only.
	boss = (boss_definition if boss_definition != null else BossDefinition.new()).sanitized()
	stage = maxi(1, stage_value)
	recovery_scale = boss.stage_recovery_scale(stage)
	add_to_group(BOSS_GROUP)


func configure_stage_escalation(regular_scheduled_event: bool) -> bool:
	# STAGE ESCALATION (see the header). Called by BossDirector in the spawn
	# setup after configure_boss() and BEFORE add_child(). Decided ONCE: a
	# second call or a call inside the tree only reports the decision.
	if escalation_decided or is_inside_tree() or boss == null:
		return escalation_active
	escalation_decided = true
	escalation_tune = (escalation if escalation != null else AbominationEscalation.new()).sanitized()
	if escalation_identity_ok():
		_tactics = escalation_tune
	if not regular_scheduled_event or not escalation_tune.applies_to_stage(stage) or not escalation_identity_ok():
		return false
	escalation_active = true
	escalation_base_speeds = Vector2(boss.approach_speed, boss.catch_up_speed)
	# The node's OWN sanitized copy; the shared BossDefinition is untouched.
	boss.approach_speed = escalation_tune.scaled_speed(boss.approach_speed)
	boss.catch_up_speed = clampf(maxf(escalation_tune.scaled_speed(boss.catch_up_speed), boss.approach_speed),
		0.5, BossDefinition.HARD_MAX_SPEED)
	if escalation_tune.quake_pattern != null and boss.patterns.size() < BossDefinition.MAX_PATTERNS:
		boss.patterns.append(escalation_tune.quake_pattern)
	quake_hazard_struck = _make_quake_hazard(escalation_tune.quake_strike_sound)
	quake_hazard_quiet = _make_quake_hazard(&"")
	return true


func escalation_identity_ok() -> bool:
	# Identity half of the gate: this exact script (not a subclass such as the
	# Thirsting Saint or the Gravebound Pursuer) AND the Abomination's ids.
	var own_script := get_script() as Script
	if own_script == null or own_script.resource_path != ABOMINATION_SCRIPT_PATH:
		return false
	var wanted: StringName = escalation_tune.boss_id if escalation_tune != null else &"dune_abomination"
	if boss == null or boss.id != wanted or boss.enemy == null or boss.enemy.id != wanted:
		return false
	return definition == null or definition.id == wanted


func pixel_identity_ok() -> bool:
	# PIXEL PRESENTATION gate (see the header): this exact script AND the
	# Abomination's boss / enemy / definition ids. Independent of escalation.
	var own_script := get_script() as Script
	if own_script == null or own_script.resource_path != ABOMINATION_SCRIPT_PATH:
		return false
	if boss == null or boss.id != PIXEL_BOSS_ID or boss.enemy == null or boss.enemy.id != PIXEL_BOSS_ID:
		return false
	return definition != null and definition.id == PIXEL_BOSS_ID


func is_escalated() -> bool:
	return escalation_active


func owned_hazard_ids() -> Array[StringName]:
	# The BossDirector evicts EXACTLY these ids on death, loss and result.
	# Only an escalated Abomination owns one (its Grave Quake bands).
	var ids: Array[StringName] = []
	if escalation_active:
		ids.append(QUAKE_HAZARD_ID)
	return ids


func get_quake_shapes() -> Array[HazardShape]:
	return quake_shapes


func quake_unresolved() -> bool:
	# True while the HazardField still holds a queued, WARNING or ACTIVE quake
	# piece (its own clocks). Rejected/evicted pieces never count.
	return quake_resolution_query.is_valid() and bool(quake_resolution_query.call(QUAKE_HAZARD_ID))


func _make_quake_hazard(sound: StringName) -> HazardDefinition:
	# Private recipe (never shared data). Both recipes share the quake id, so
	# the per-kind cap, eviction and the resolution query see every piece; only
	# ONE arc per ring carries the strike cue (bounded: one cue per ring).
	var hazard := HazardDefinition.new()
	hazard.id = QUAKE_HAZARD_ID
	# The disc radius is unused by a shaped piece (HazardShape is the area).
	hazard.radius = 0.5
	# 0: the drawn edge IS the hurt edge (player centre inside the band).
	hazard.contact_margin = 0.0
	hazard.warning_seconds = escalation_tune.quake_first_warning_seconds
	# The real band time is each piece's HazardShape.active_override.
	hazard.active_seconds = 0.5
	hazard.fade_seconds = escalation_tune.quake_fade_seconds
	hazard.max_concurrent = AbominationEscalation.MAX_PIECES
	hazard.color = escalation_tune.quake_color
	# Above ordinary puddles (0) and slam markers (1): a burst of puddles never
	# deletes a band the player is reading.
	hazard.cap_priority = 2
	hazard.activation_sound = sound
	hazard.ambient_sound = &""
	# PLAYER HIT PROFILE (player health): the tuning's explicit Grave Quake profile.
	hazard.hp_damage = escalation_tune.quake_hp_damage
	hazard.infects = escalation_tune.quake_infects
	hazard.attack_key = escalation_tune.quake_attack_key
	return hazard


func _ready() -> void:
	# Enemy._ready() sizes the capsule, builds the body (_build_body_visual)
	# and connects the contact area. The definition's spawn_sound is empty:
	# the emergence cue below replaces it.
	super()
	if boss == null:
		configure_boss(null, 1)
	add_to_group(BOSS_GROUP)
	if behavior_seed != 0:
		behavior_rng.seed = behavior_seed
	else:
		behavior_rng.randomize()
	if is_instance_valid(player):
		var to_player := player.global_position - global_position
		to_player.y = 0.0
		if to_player.length_squared() > 0.0001:
			facing = to_player.normalized()
	_build_lane()
	_enter_emerge()


# --------------------------------------------------------------- queries --

func can_infect() -> bool:
	# Legacy query (player health contract): the body can hit ONLY during a
	# real CHARGE sprint (see HOW IT HURTS); walking, winding up, slamming,
	# recovering, emerging and burrowing bodies are harmless.
	return current_player_attack() != null


func current_player_attack() -> MeleeAttackContext:
	# PLAYER HIT JUDGE question (see HOW IT HURTS): the windup's frozen CHARGE
	# profile while the sprint itself runs (ATTACK + CHARGE pattern) and this
	# charge has not landed its one accepted hit; null otherwise.
	# CHARGE TRACKING: also for the ONE poll after the sprint's final step when
	# that step really swept the player (it expires at the boss's next step).
	if is_dead or is_queued_for_deletion() or _boss_hit_landed:
		return null
	if state != BossState.ATTACK and not _sweep_contact_live():
		return null
	if active_pattern == null or active_pattern.kind != BossAttackPattern.Kind.CHARGE:
		return null
	if _boss_attack == null or not _boss_attack.affects_player():
		return null
	return _boss_attack


func is_touching_player() -> bool:
	# CHARGE TRACKING: a bound sprint touches the player only through its
	# SWEPT contact (see the header); every other state and every never-bound
	# boss keep the ContactArea overlap.
	if _charge_bound and ((state == BossState.ATTACK and _is_charge_pattern()) or _sweep_contact_live()):
		return not is_dead and _sweep_contact_live()
	return super()


func _is_charge_pattern() -> bool:
	return active_pattern != null and active_pattern.kind == BossAttackPattern.Kind.CHARGE


func _sweep_contact_live() -> bool:
	return _sweep_contact and _boss_attack != null and _sweep_contact_flight == _boss_attack.flight_id


func _void_sweep_contact() -> void:
	# Death, burrow or a cancellation: the pending swept contact is dropped.
	if _sweep_contact:
		sweep_contacts_voided += 1
	_sweep_contact = false
	_sweep_contact_flight = 0


func _charge_attack_running(flight: int) -> bool:
	# enemy.gd hook: this exact charge is still sprinting.
	return not is_dead and state == BossState.ATTACK and _is_charge_pattern() and _boss_attack != null \
		and _boss_attack.flight_id == flight


func cancel_tracked_charge() -> void:
	# Travel / result (CombatController, group ChargeTracking.CHARGER_GROUP):
	# a charge windup or sprint ends NOW, with no stale contact, impact or
	# warning; the ordinary RECOVERY follows (no damage, no cue).
	if is_dead:
		return
	_void_sweep_contact()
	if (state == BossState.WINDUP or state == BossState.ATTACK) and _is_charge_pattern():
		_set_state(BossState.RECOVERY)
	else:
		_end_tracked_charge()


func tracking_snapshot() -> Dictionary:
	# Diagnostics (tests, inspector; a new dictionary per call).
	return {"bound": _charge_bound, "profile": _tracking_profile.describe() if _tracking_profile != null else {},
		"tracking": tracking.snapshot(), "impacts": impacts.snapshot() if impacts != null else {},
		"enemy": charge_impact_snapshot(), "sweep_contact": _sweep_contact, "sweep_contacts": sweep_contacts,
		"sweep_contacts_voided": sweep_contacts_voided, "wall_room_stops": wall_room_stops,
		"fan": fan.state() if fan != null else {}, "direction": aim_direction}


func commit_player_hit(hit_attack: MeleeAttackContext) -> void:
	# The judge ACCEPTED a hit of this charge: no second one from it.
	if hit_attack != null and hit_attack == _boss_attack:
		_boss_hit_landed = true
		boss_hits_accepted += 1


func get_boss_attack() -> MeleeAttackContext:
	# The frozen context of the current / last windup (tests, inspector).
	return _boss_attack


func can_take_damage() -> bool:
	# Intangible underground; bullets skip it (no collision layer) and the
	# arena's melee test asks this method.
	if is_dead:
		return false
	return state != BossState.BURROW and state != BossState.HIDDEN


func is_attacking() -> bool:
	return state == BossState.WINDUP or state == BossState.ATTACK


func get_hit_radius_bonus() -> float:
	# Melee reach is measured to the target's CENTRE. A 1.1 m boss would
	# otherwise force the Desert Reaper almost into contact range; this
	# bonus measures reach to the boss's surface like a normal 0.45 m enemy.
	var radius := definition.radius if definition != null else 0.45
	return maxf(0.0, radius - 0.45)


func get_phase_text() -> String:
	# Short HUD hint under the boss bar: English SOURCE messages (marked);
	# the HUD translates them when it draws each frame.
	match state:
		BossState.EMERGE:
			return LocText.mark("world.emerging")
		BossState.WINDUP:
			if active_pattern != null and active_pattern.kind == BossAttackPattern.Kind.CHARGE:
				return LocText.mark("world.charge_incoming_leave_lane")
			if active_pattern != null and active_pattern.kind == BossAttackPattern.Kind.QUAKE:
				return LocText.mark("pursuer.grave_quake_walk_out_through")
			return LocText.mark("world.slam_incoming_leave_marked_circles")
		BossState.ATTACK:
			if active_pattern != null and active_pattern.kind == BossAttackPattern.Kind.QUAKE:
				return LocText.mark("pursuer.grave_quake_walk_out_through")
			return LocText.mark("world.attacking")
		BossState.RECOVERY:
			return LocText.mark("world.staggered_strike_now")
		BossState.BURROW, BossState.HIDDEN:
			return LocText.mark("world.burrowing")
		BossState.APPROACH:
			if escalation_active:
				return LocText.mark("pursuer.enraged_faster_and_it_shakes")
	return ""


func _is_despawn_exempt() -> bool:
	# The boss never vanishes through distance cleanup; it relocates instead.
	return true


func _pursuit_field_exempt() -> bool:
	# enemy.gd OBELISK ZONE PURSUIT: a boss (and the Thirsting Saint, which
	# extends this script) is never slowed. Its approach uses its own
	# approach/catch-up speeds and never calls pursuit_speed(); this keeps a
	# future call from inheriting the slow by accident.
	return true


func set_arena_bounds(bounds: Rect2) -> void:
	# See BOUNDED ROOMS.
	arena_bounds = bounds


func get_charge_distance() -> float:
	# The sprint length of the CURRENT charge (snapshot), else the pattern's.
	if charge_distance_snapshot >= 0.0:
		return charge_distance_snapshot
	return active_pattern.charge_distance if active_pattern != null else 0.0


# -------------------------------------------------------------- behavior --

func _behavior_velocity(delta: float, to_player: Vector3) -> Vector3:
	# Called by Enemy._physics_process (never while paused). Advances the
	# state clock and returns the desired horizontal velocity.
	# CHARGE TRACKING: the previous step's swept contact had its poll; it
	# expires now (offered for exactly one boss step).
	_sweep_contact = false
	state_time += delta
	cooldown_remaining = maxf(0.0, cooldown_remaining - delta)
	if _is_on_screen():
		visible_time += delta
	else:
		visible_time = 0.0
	var distance := to_player.length()
	match state:
		BossState.EMERGE:
			_update_rise_visual(state_time / boss.emerge_seconds)
			if state_time >= boss.emerge_seconds:
				_set_state(BossState.APPROACH)
			return Vector3.ZERO
		BossState.APPROACH:
			return _approach_velocity(delta, to_player, distance)
		BossState.WINDUP:
			_update_windup_visual(clampf(state_time / maxf(windup_seconds, 0.001), 0.0, 1.0))
			if state_time >= windup_seconds:
				_set_state(BossState.ATTACK)
				return _attack_velocity(delta)
			return Vector3.ZERO
		BossState.ATTACK:
			return _attack_velocity(delta)
		BossState.RECOVERY:
			if state_time >= _recovery_seconds():
				_set_state(BossState.APPROACH)
			return Vector3.ZERO
		BossState.BURROW:
			_update_rise_visual(1.0 - state_time / boss.burrow_seconds)
			if state_time >= boss.burrow_seconds:
				_set_state(BossState.HIDDEN)
			return Vector3.ZERO
	return Vector3.ZERO


func _approach_velocity(delta: float, to_player: Vector3, distance: float) -> Vector3:
	# Leash: a player who simply runs away does not leave the boss stranded
	# off-screen; after relocate_seconds it burrows and re-emerges nearby.
	if distance > boss.relocate_distance:
		far_time += delta
	else:
		far_time = 0.0
	if far_time >= boss.relocate_seconds:
		_set_state(BossState.BURROW)
		return Vector3.ZERO
	# Reach pursuit speed earlier against a runner, still within the common
	# speed cap. Keep the stationary player's normal approach window.
	var lead := Vector3.ZERO
	var pressure := 0.0
	var travel := Vector3.ZERO
	if player is CharacterBody3D:
		travel = (player as CharacterBody3D).velocity
		travel.y = 0.0
		if travel.length_squared() > PURSUIT_PROFILE.moving_speed * PURSUIT_PROFILE.moving_speed:
			var threshold := boss.catch_up_distance
			if _tactics != null:
				threshold *= _tactics.chase_distance_factor
			pressure = PURSUIT_PROFILE.chase_weight(distance, threshold)
			lead = (travel * PURSUIT_PROFILE.lead_seconds).limit_length(PURSUIT_PROFILE.max_lead) * pressure
	_turn_towards(to_player + lead, delta)
	# One opportunity only. A dodge out of reach, breaking sight or a
	# still-live field forfeits the combo, leaving the ordinary clock intact.
	if _finisher_pending and state_time >= _tactics.finisher_delay:
		_finisher_pending = false
		if cooldown_remaining > 0.0 and _can_commit_attack():
			var finisher := _charge_finisher(distance)
			if finisher != null:
				cooldown_remaining = 0.0
				if finisher.kind == BossAttackPattern.Kind.QUAKE and not AreaBounds.is_bounded(arena_bounds):
					# Redirect both escape corridors together. Retain the
					# radial way out in bounded rooms where a wall can trap it.
					to_player = to_player.rotated(Vector3.UP, deg_to_rad(_tactics.finisher_gap_degrees))
				_start_windup(finisher, to_player)
				return Vector3.ZERO
	if can_start_attack(distance):
		var pattern := choose_pattern(distance)
		if pattern != null:
			if _tactics != null and pattern.kind == BossAttackPattern.Kind.CHARGE:
				to_player += _intercept_offset(travel, distance)
			_start_windup(pattern, to_player)
			return Vector3.ZERO
	if distance < 0.5:
		return Vector3.ZERO
	var speed := boss.catch_up_speed if distance > boss.catch_up_distance else boss.approach_speed
	speed = lerpf(speed, clampf(PURSUIT_PROFILE.chase_speed, speed, BossDefinition.HARD_MAX_SPEED), pressure)
	# Walk along the heading; slower while still turning towards the target,
	# so circling the boss is a real (bounded) advantage.
	var alignment := clampf(facing.dot(to_player / distance), 0.0, 1.0)
	return facing * speed * lerpf(0.35, 1.0, alignment)


func _turn_towards(to_player: Vector3, delta: float) -> void:
	var target := Vector3(to_player.x, 0.0, to_player.z)
	if target.length_squared() < 0.0001:
		return
	target = target.normalized()
	var current := atan2(facing.x, facing.z)
	var wanted := atan2(target.x, target.z)
	var difference := wrapf(wanted - current, -PI, PI)
	var max_step := deg_to_rad(boss.turn_rate_degrees) * delta
	current += clampf(difference, -max_step, max_step)
	facing = Vector3(sin(current), 0.0, cos(current))


func can_start_attack(distance: float) -> bool:
	# The off-screen/fairness guard (see APPROACH). Public for tests.
	if cooldown_remaining > 0.0 or not _can_commit_attack():
		return false
	for pattern in boss.patterns:
		if distance >= pattern.min_range and distance <= pattern.max_range:
			return true
	return false


func _can_commit_attack() -> bool:
	if is_dead or state != BossState.APPROACH or boss.patterns.is_empty():
		return false
	if not is_instance_valid(player):
		return false
	if visible_time < boss.min_visible_seconds:
		return false
	# STAGE ESCALATION: no later attack while a quake band is still marked or
	# hurting on the HazardField's own clock (escalated bosses only).
	if escalation_active and quake_unresolved():
		return false
	# ESCALATION PHASE 2: no attack (no charge) overlaps a live orbiting slam.
	return not slam_orbit_unresolved()


func _intercept_offset(travel: Vector3, distance: float) -> Vector3:
	# A dash can change the initial lane by at most about 24 degrees.
	travel.y = 0.0
	return (travel * _tactics.intercept_seconds).limit_length(minf(_tactics.intercept_limit, distance * 0.4))


func _charge_finisher(distance: float) -> BossAttackPattern:
	var slam: BossAttackPattern
	var quake: BossAttackPattern
	for pattern in boss.patterns:
		if distance < pattern.min_range or distance > pattern.max_range:
			continue
		if pattern.kind == BossAttackPattern.Kind.SLAM:
			slam = pattern
		elif escalation_active and pattern.kind == BossAttackPattern.Kind.QUAKE:
			quake = pattern
	if quake == null:
		return slam
	# A retreat beyond the rotating columns invites a quake. Count a close
	# slam against the normal quake guarantee, even during a combo.
	if slam == null or distance > slam.pulse_ring_radius or quake_skips >= escalation_tune.quake_max_skips:
		quake_skips = 0
		return quake
	quake_skips += 1
	return slam


func choose_pattern(distance: float) -> BossAttackPattern:
	# Weighted choice among the patterns whose range fits, avoiding a third
	# repeat in a row while another candidate exists. One randf per decision.
	var candidates: Array[BossAttackPattern] = []
	for pattern in boss.patterns:
		if distance >= pattern.min_range and distance <= pattern.max_range:
			candidates.append(pattern)
	if candidates.is_empty():
		return null
	if candidates.size() > 1 and pattern_streak >= MAX_PATTERN_STREAK:
		var others: Array[BossAttackPattern] = []
		for pattern in candidates:
			if pattern.id != last_pattern_id:
				others.append(pattern)
		if not others.is_empty():
			candidates = others
	var total := 0.0
	for pattern in candidates:
		total += pattern.weight
	var roll := behavior_rng.randf() * total
	var chosen: BossAttackPattern = candidates[candidates.size() - 1]
	for pattern in candidates:
		roll -= pattern.weight
		if roll <= 0.0:
			chosen = pattern
			break
	if escalation_active:
		chosen = _apply_quake_skip_rule(chosen, candidates)
	return chosen


func _apply_quake_skip_rule(chosen: BossAttackPattern, candidates: Array[BossAttackPattern]) -> BossAttackPattern:
	# STAGE ESCALATION: the quake is reliably seen. After quake_max_skips
	# decisions in a row where it fitted (after the anti-repeat filter) but
	# lost the roll, it is chosen. It can never make a third repeat: a quake
	# with a streak of two was already filtered out of `candidates`.
	var quake: BossAttackPattern = null
	for pattern in candidates:
		if pattern.kind == BossAttackPattern.Kind.QUAKE:
			quake = pattern
	if quake == null:
		return chosen
	if chosen == quake:
		quake_skips = 0
		return chosen
	if quake_skips >= escalation_tune.quake_max_skips:
		quake_skips = 0
		quakes_forced_by_skip += 1
		return quake
	quake_skips += 1
	return chosen


func _start_windup(pattern: BossAttackPattern, to_player: Vector3) -> void:
	# SNAPSHOT everything the attack will use, then telegraph it.
	_finisher_pending = false
	# Enemy interactions: a NEW authoritative attack identity before any piece is requested.
	hazard_attack_serial += 1
	active_pattern = pattern
	windup_seconds = pattern.get_windup_seconds()
	aim_origin = global_position
	var direction := Vector3(to_player.x, 0.0, to_player.z)
	if direction.length_squared() < 0.0001:
		direction = facing
	aim_direction = direction.normalized()
	facing = aim_direction
	charge_travelled = 0.0
	charge_distance_snapshot = -1.0
	# HOW IT HURTS (player health): ONE frozen context per windup. Only a CHARGE
	# pattern's body sweep uses it; hazard-based patterns carry their own
	# profiles in their hazards and leave this context harmless.
	var sweeps := pattern.kind == BossAttackPattern.Kind.CHARGE
	_boss_attack = MeleeAttackContext.new(MeleeAttackContext.TEAM_ENEMY, get_instance_id(), windups_started + 1,
		DamageSource.NONE, pattern.infects and sweeps, false, &"", pattern.attack_key, null,
		pattern.hp_damage if sweeps else 0.0)
	_boss_hit_landed = false
	if pattern.kind == BossAttackPattern.Kind.CHARGE:
		# End the lane at the wall (see BOUNDED ROOMS).
		var free_distance := AreaBounds.distance_to_wall(arena_bounds, aim_origin, aim_direction)
		var body_radius := definition.radius if definition != null else 0.45
		charge_distance_snapshot = clampf(free_distance - body_radius - 0.1, 0.0, pattern.charge_distance)
	# CHARGE TRACKING: bound or legacy, the profile and the
	# enemy-owned provenance of THIS attack are frozen NOW.
	_void_sweep_contact()
	_charge_bound = sweeps and is_run_bound()
	_tracking_profile = ChargeTracking.make_profile(pattern.tracking_enabled, pattern.tracking_window_fraction,
		pattern.tracking_turn_rate_degrees, pattern.tracking_max_turn_degrees) if _charge_bound else ChargeTracking.Profile.new()
	if _charge_bound and _uses_escalated_tracking(pattern):
		# ESCALATION PHASE 2: the escalated identity's own profile, frozen NOW.
		_tracking_profile = ChargeTracking.make_profile(true, escalation_tune.charge_tracking_window_fraction,
			escalation_tune.charge_tracking_turn_rate_degrees, escalation_tune.charge_tracking_max_turn_degrees)
		escalated_tracking_attacks += 1
	_charge_provenance = make_charge_provenance(pattern.attack_key, _boss_attack.flight_id, pattern.enemy_damage > 0.0) \
		if _charge_bound else null
	if _charge_bound:
		if impacts == null:
			impacts = ChargeImpactsModel.new()
		add_to_group(ChargeTracking.CHARGER_GROUP)
	pulse_positions.clear()
	if pattern.id == last_pattern_id:
		pattern_streak += 1
	else:
		pattern_streak = 1
		last_pattern_id = pattern.id
	if pattern.kind == BossAttackPattern.Kind.SLAM:
		slam_center = aim_origin
		# ESCALATION PHASE 2: an escalated slam freezes its orbit NOW (before any
		# request); every other slam keeps the exact static ring.
		current_slam_orbit = _admit_slam_orbit(pattern)
		# The hazards' WARNING phase is the telegraph; the HazardField places
		# them at the player's ground height, outside this physics callback.
		if pattern.slam_hazard != null:
			hazard_requested.emit(pattern.slam_hazard, slam_center)
		if pattern.pulse_hazard != null and pattern.pulse_count > 0:
			var start_angle := behavior_rng.randf() * TAU
			if _tactics != null and player is CharacterBody3D:
				var offset := _intercept_offset((player as CharacterBody3D).velocity, to_player.length())
				if not offset.is_zero_approx():
					# Put a marked column in the strafe path. All six positions
					# still freeze together and keep their original spacing.
					var crossing := to_player + offset
					start_angle = atan2(crossing.z, crossing.x)
			for index in range(pattern.pulse_count):
				var angle := start_angle + TAU * float(index) / float(pattern.pulse_count)
				var spot := slam_center + Vector3(cos(angle), 0.0, sin(angle)) * pattern.pulse_ring_radius
				pulse_positions.append(spot)
				if current_slam_orbit != null:
					current_slam_orbit.call(&"note_requested")
					orbit_hazard_requested.emit(_orbit_pulse_recipe, spot, current_slam_orbit)
				else:
					hazard_requested.emit(pattern.pulse_hazard, spot)
	if pattern.kind == BossAttackPattern.Kind.QUAKE:
		# STAGE ESCALATION: plan every band now (snapshot); the windup IS the
		# first band's warning. The pieces are requested on WINDUP entry.
		_plan_quake()
		if escalation_active:
			windup_seconds = escalation_tune.quake_first_warning_seconds
	_set_state(BossState.WINDUP)


func _uses_escalated_tracking(pattern: BossAttackPattern) -> bool:
	# ESCALATION PHASE 2: the escalated identity's own Burrowing Charge profile.
	return escalation_active and escalation_tune != null and escalation_tune.charge_tracking_enabled \
		and pattern != null and pattern.kind == BossAttackPattern.Kind.CHARGE and escalation_identity_ok()


func _admit_slam_orbit(pattern: BossAttackPattern) -> RefCounted:
	# ESCALATION PHASE 2 (SLAM ORBIT): the frozen orbit of THIS slam, or null for
	# every non-escalated boss / disabled tuning / slam without outer columns.
	slam_orbit_hold_limit = 0.0
	if not escalation_active or escalation_tune == null or not escalation_tune.slam_orbit_enabled:
		return null
	if pattern == null or pattern.pulse_hazard == null or pattern.pulse_count <= 0 or not escalation_identity_ok():
		return null
	if _orbit_pulse_recipe == null:
		# Private copy: ONLY the active phase changes (id, warning, profile, cap,
		# cue stay the shipped boss_pulse values).
		_orbit_pulse_recipe = pattern.pulse_hazard.sanitized()
		_orbit_pulse_recipe.active_seconds = escalation_tune.slam_orbit_active_seconds
	var direction := 1.0 if orbit_slams_admitted % 2 == 0 else -1.0
	var orbit := HazardOrbitModel.make(slam_center, pattern.pulse_ring_radius, direction,
		escalation_tune.slam_orbit_rate_degrees, escalation_tune.slam_orbit_active_seconds, pattern.pulse_count,
		hazard_attack_serial, get_instance_id())
	if orbit == null:
		return null
	orbit_slams_admitted += 1
	# PLANTED bound (see the header), measured in ATTACK state time.
	var pulse_offset := maxf(0.0, _orbit_pulse_recipe.warning_seconds - pattern.get_windup_seconds())
	slam_orbit_hold_limit = maxf(pattern.attack_seconds, pulse_offset + float(orbit.get(&"active_seconds"))
		+ escalation_tune.slam_orbit_cleanup_grace_seconds)
	return orbit


func slam_orbit_unresolved() -> bool:
	# ESCALATION PHASE 2: a column of the current / last slam may still warn or hurt.
	return current_slam_orbit != null and bool(current_slam_orbit.call(&"unresolved"))


func _plan_quake() -> void:
	# GRAVE QUAKE geometry (see the header and AbominationEscalation): rings
	# around the snapshotted centre, TWO opposite gaps per ring on ONE shared
	# axis (straight radial corridors) aimed at the snapshotted player bearing.
	# Bounded: at most AbominationEscalation.MAX_PIECES pieces.
	quake_shapes.clear()
	if not escalation_active or escalation_tune == null:
		return
	quake_center = aim_origin
	var bearing := atan2(aim_direction.z, aim_direction.x)
	quake_gap_bearing = escalation_tune.gap_axis(bearing)
	# The ONE geometry model (AbominationEscalation.plan_quake), wall-clipped
	# to the current area (empty rect = the open desert).
	quake_shapes = escalation_tune.plan_quake(Vector2(aim_origin.x, aim_origin.z), bearing, arena_bounds)


func _attack_velocity(delta: float) -> Vector3:
	if active_pattern == null:
		_set_state(BossState.RECOVERY)
		return Vector3.ZERO
	if active_pattern.kind == BossAttackPattern.Kind.CHARGE:
		# Straight along the snapshot; the final step is shortened so the
		# sprint covers exactly charge_distance (never past the lane).
		# CHARGE TRACKING: a bound, opted-in sprint may first turn its heading
		# for this step's share of the tracking window, then moves the whole
		# step along it; in a bounded room it never runs past the wall along
		# the CURRENT heading (the sprint then ends at that wall).
		var remaining := maxf(0.0, get_charge_distance() - charge_travelled)
		var speed := active_pattern.charge_speed
		if delta > 0.0:
			speed = minf(speed, remaining / delta)
		var step := speed * delta
		if _charge_bound and tracking.active:
			var desired := Vector3.ZERO
			if is_run_live() and player != null and is_instance_valid(player):
				desired = player.global_position - global_position
			tracking.advance(step, desired)
			if tracking.cumulative > 0.0:
				aim_direction = tracking.heading
				facing = aim_direction
			if AreaBounds.is_bounded(arena_bounds) and delta > 0.0:
				var body_radius := definition.radius if definition != null else 0.45
				var room := maxf(0.0, AreaBounds.distance_to_wall(arena_bounds, global_position, aim_direction)
					- body_radius - 0.1)
				if step > room:
					# Ends at the wall: the nominal budget is spent at once.
					wall_room_stops += 1
					step = room
					speed = room / delta
					charge_travelled = get_charge_distance()
		charge_travelled = minf(charge_travelled + step, maxf(get_charge_distance(), charge_travelled))
		_sweep_from = global_position
		return aim_direction * speed
	if active_pattern.kind == BossAttackPattern.Kind.QUAKE and escalation_tune != null:
		# GRAVE QUAKE: planted and pounding; RECOVERY only once the field
		# resolved every band (bounded by the grace, never a permanent lock).
		_update_quake_pound()
		var hold := escalation_tune.attack_hold_seconds()
		if state_time >= hold:
			if quake_unresolved():
				if state_time < hold + escalation_tune.quake_resolve_grace_seconds:
					quake_resolution_waits += 1
					return Vector3.ZERO
				quake_grace_expiries += 1
			_set_state(BossState.RECOVERY)
		return Vector3.ZERO
	# SLAM: planted while the discs fire.
	if state_time >= active_pattern.attack_seconds:
		if active_pattern.kind == BossAttackPattern.Kind.SLAM and slam_orbit_unresolved():
			# ESCALATION PHASE 2 (PLANTED): stay until every orbiting column ended
			# its ACTIVE phase, bounded by the hold limit (never a lock).
			if state_time < slam_orbit_hold_limit:
				slam_orbit_hold_steps += 1
				return Vector3.ZERO
			slam_orbit_grace_expiries += 1
			# MISSING-REQUEST RETIREMENT: at this existing bounded
			# boundary every request that never became a column (refused by a
			# full queue, dropped or invalidated) is retired, so a finished slam
			# cannot block every later attack forever. Registered columns stay
			# authoritative: a still LIVE one keeps slam_orbit_unresolved() true
			# until its own clock ends it. Nothing is re-requested or delayed.
			if current_slam_orbit != null:
				slam_orbit_requests_retired += int(current_slam_orbit.call(&"retire_missing"))
		_set_state(BossState.RECOVERY)
	return Vector3.ZERO


func _after_move(delta: float) -> void:
	# Charge bookkeeping (nominal distance, so the path length is bounded by
	# charge_distance even if something slowed the body) and body facing.
	if state == BossState.ATTACK and active_pattern != null \
			and active_pattern.kind == BossAttackPattern.Kind.CHARGE:
		# PIXEL PRESENTATION: this step's ACTUAL displacement gets its puffs
		# before the end checks below (a wall-stopped step adds nothing).
		if pixel_fx != null:
			pixel_fx.note_travel(_trace_from, global_position)
		_trace_from = global_position
		# CHARGE TRACKING: this step's swept player / enemy contacts, BEFORE the
		# end checks, so the final step of a sprint still counts.
		if _charge_bound:
			_sweep_step()
		if state == BossState.ATTACK and _is_charge_pattern() and (charge_travelled >= get_charge_distance() - 0.001 \
				or is_on_wall() or state_time >= active_pattern.get_charge_seconds() + CHARGE_TIME_MARGIN):
			# NATURAL END: nothing is carried over. Every enemy contact was
			# judged and acted on in the SAME step that swept it (ChargeImpacts
			# SAME-STEP COVERAGE); there is no end-of-sprint catch-up.
			_finisher_pending = _tactics != null and _tactics.finisher_delay > 0.0 and charge_travelled > 0.0
			_set_state(BossState.RECOVERY)
		elif state == BossState.ATTACK and _is_charge_pattern() and _charge_bound:
			_update_tracked_warning()
	_face(facing)
	_sync_sheet()
	if pixel_fx != null:
		pixel_fx.advance(delta)


func _sweep_step() -> void:
	# CHARGE TRACKING: the swept contacts of THIS step's actual displacement
	# (_sweep_from -> the post-move position). The player contact is only
	# offered to the next poll (the judge decides); enemy impacts act now.
	if impacts == null or _boss_attack == null:
		return
	var from := _sweep_from
	var to := global_position
	if player != null and is_instance_valid(player):
		var player_now := player.global_position
		var player_before := _sweep_player_from if _sweep_player_from.is_finite() else player_now
		if not _boss_hit_landed and _boss_attack.affects_player() \
				and _sweep_charge_player(impacts, from, to, player_before, player_now):
			_sweep_contact = true
			_sweep_contact_flight = _boss_attack.flight_id
			sweep_contacts += 1
		_sweep_player_from = player_now
	_apply_charge_impacts(impacts, from, to, _charge_provenance, active_pattern.enemy_damage,
		active_pattern.enemy_shove_distance, active_pattern.enemy_shove_seconds, aim_direction, _boss_attack.flight_id)


func _update_tracked_warning() -> void:
	# CHARGE TRACKING presentation: the lane on the REMAINING path from the
	# body's actual position and heading; the fan while correction is still
	# permitted, gone at the lock.
	var remaining := maxf(0.0, get_charge_distance() - charge_travelled)
	var half_width := get_lane_half_width()
	_move_lane_to(global_position, aim_direction, remaining)
	if fan == null:
		return
	if tracking.correction_permitted():
		fan.show_fan(global_position, aim_direction, tracking.remaining_turn_possible(), half_width, remaining,
			_fan_ground_y() - global_position.y + LANE_LIFT * 0.5)
	else:
		fan.hide_fan()


func _fan_ground_y() -> float:
	# The lanes lie on the player's ground (see _show_lane).
	return player.global_position.y if player != null and is_instance_valid(player) else global_position.y


func _move_lane_to(origin: Vector3, direction: Vector3, remaining: float) -> void:
	# CHARGE TRACKING: re-place the SHOWN lane on the remaining path (the same
	# rectangle convention as _show_lane: half a width behind the centre,
	# remaining + both rounded ends). Placement only (no phase / cue change).
	# The Thirsting Saint overrides it for its own renderer.
	var half_width := get_lane_half_width()
	var length := remaining + 2.0 * half_width
	if pixel_fx != null:
		var start := origin - direction * half_width
		start.y = _fan_ground_y()
		pixel_fx.move_lane(start, direction, half_width, length, LANE_LIFT)
		return
	if lane == null or not lane.visible or not (lane.mesh is BoxMesh):
		return
	(lane.mesh as BoxMesh).size = Vector3(half_width * 2.0, 0.03, length)
	if lane_fill != null and lane_fill.mesh is BoxMesh:
		(lane_fill.mesh as BoxMesh).size = Vector3(half_width * 1.2, 0.035, length)
		lane_fill.scale = Vector3.ONE
		lane_fill.position = Vector3.ZERO
	var center := origin + direction * (remaining * 0.5)
	lane.global_position = Vector3(center.x, _fan_ground_y() + 0.07, center.z)
	lane.global_rotation = Vector3(0.0, atan2(-direction.x, -direction.z), 0.0)


func _fan_palette() -> Array:
	# [outline, base] of the boss's own lane palette (the Saint overrides it).
	return [AbominationPixelArt.LANE_GROUND[0], AbominationPixelArt.LANE_GROUND[1]]


func _show_tracking_fan() -> void:
	# CHARGE TRACKING: the whole reachable fan of the coming sprint from the
	# windup snapshot, shown together with the lane (parent and Saint). The fan
	# node is created LAZILY by the first bound, opted-in charge windup.
	if not _charge_bound or active_pattern == null or not _is_charge_pattern():
		return
	var turn := ChargeTracking.max_possible_turn(_tracking_profile, get_charge_distance(), active_pattern.charge_speed)
	if turn <= 0.0:
		if fan != null:
			fan.hide_fan()
		return
	if fan == null:
		var palette := _fan_palette()
		fan = ChargeFanView.new()
		add_child(fan)
		fan.setup(palette[0], palette[1])
	fan.show_fan(aim_origin, aim_direction, turn, get_lane_half_width(), get_charge_distance(),
		_fan_ground_y() - aim_origin.y + LANE_LIFT * 0.5)


func _end_tracked_charge() -> void:
	# CHARGE TRACKING: the tracker, the enemy ledger, the fan and the group end
	# with the attack (idempotent; a natural end keeps only the last step's
	# swept contact, see the header).
	tracking.end()
	if impacts != null:
		impacts.close()
	if fan != null:
		fan.hide_fan()
	if is_in_group(ChargeTracking.CHARGER_GROUP):
		remove_from_group(ChargeTracking.CHARGER_GROUP)


func _recovery_seconds() -> float:
	if active_pattern == null:
		return 0.5
	return active_pattern.recovery_seconds * recovery_scale


func _set_state(next: BossState) -> void:
	# The only place the state changes. Entry effects (lane, sounds, glow,
	# collision, timers) live here so every path into a state looks the same.
	if next == state or state == BossState.DEATH:
		return
	var previous := state
	if next != BossState.RECOVERY and next != BossState.APPROACH:
		_finisher_pending = false
	state = next
	state_time = 0.0
	state_history.append(next)
	if state_history.size() > STATE_HISTORY_LIMIT:
		state_history.remove_at(0)
	# ACTOR PRESENTATION: a custom visual's animation follows the state (no-op
	# for the built-in body; nothing is read back).
	_present_action(_boss_action_for(next))
	match next:
		BossState.APPROACH:
			if previous == BossState.RECOVERY and active_pattern != null:
				cooldown_remaining = active_pattern.cooldown_seconds * recovery_scale
			elif previous == BossState.EMERGE:
				cooldown_remaining = maxf(cooldown_remaining, boss.first_attack_delay)
				_update_rise_visual(1.0)
			active_pattern = null
			charge_distance_snapshot = -1.0
			far_time = 0.0
			_void_sweep_contact()
			_end_tracked_charge()
			_hide_lane()
			_reset_pose()
		BossState.WINDUP:
			windups_started += 1
			last_windup_seconds = windup_seconds
			# Nothing may push the body off its marked lane from now on.
			knockback_velocity = Vector3.ZERO
			_on_windup_entered()
		BossState.ATTACK:
			attacks_by_id[active_pattern.id] = int(attacks_by_id.get(active_pattern.id, 0)) + 1
			charge_travelled = 0.0
			# CHARGE TRACKING: the REAL sprint starts the tracker and the
			# once-per-charge enemy ledger (a bound CHARGE only).
			_sweep_from = global_position
			_void_sweep_contact()
			if _charge_bound and _is_charge_pattern() and _boss_attack != null:
				tracking.begin(_boss_attack.flight_id, aim_direction, get_charge_distance(), active_pattern.charge_speed,
					_tracking_profile)
				if impacts != null:
					impacts.begin(_boss_attack.flight_id)
				_sweep_player_from = player.global_position if player != null and is_instance_valid(player) else Vector3.INF
			if pixel_fx != null and active_pattern.kind == BossAttackPattern.Kind.CHARGE:
				# The REAL sprint starts here (presentation only, no cue).
				_trace_from = global_position
				pixel_fx.set_lane_committed()
				pixel_fx.begin_travel(global_position)
			GameAudio.play_sfx(active_pattern.attack_sound)
			_update_attack_pose()
		BossState.RECOVERY:
			_end_tracked_charge()
			_hide_lane()
			_reset_pose()
		BossState.BURROW:
			relocations += 1
			_void_sweep_contact()
			_end_tracked_charge()
			_hide_lane()
			_reset_pose()
			_set_tangible(false)
			if pixel_fx != null:
				pixel_fx.begin_burrow()
			GameAudio.play_sfx(boss.burrow_sound)
		BossState.HIDDEN:
			if body_root != null:
				body_root.visible = false
			if pixel_fx != null:
				pixel_fx.clear()
			relocation_pending = true
			relocation_requested.emit(self)
		BossState.DEATH:
			_void_sweep_contact()
			_end_tracked_charge()
			if fan != null:
				fan.clear()
			_hide_lane()
			if pixel_fx != null:
				pixel_fx.clear()
	_sync_sheet()
	refresh_base_emission()


func _on_windup_entered() -> void:
	# Override hook for subclasses (behaviour unchanged for this boss): the visible and
	# audible telegraph of a freshly entered WINDUP. The Thirsting Saint
	# overrides it to show its harmless reflections FIRST and to defer this
	# lane/cue until its strike tell begins.
	if active_pattern.kind == BossAttackPattern.Kind.CHARGE:
		_show_lane()
	elif active_pattern.kind == BossAttackPattern.Kind.QUAKE:
		_request_quake_pieces()
	GameAudio.play_sfx(active_pattern.telegraph_sound)
	if active_pattern.kind == BossAttackPattern.Kind.QUAKE:
		quake_tell_cues += 1


func _request_quake_pieces() -> void:
	# Every planned band through the ONE shaped-hazard path (CombatController
	# -> HazardField); their WARNING phase is the telegraph. The first arc of
	# each ring carries the strike cue, the other is silent.
	if quake_shapes.is_empty() or quake_hazard_struck == null:
		return
	quakes_planned += 1
	var count := mini(quake_shapes.size(), AbominationEscalation.MAX_PIECES)
	for index in range(count):
		var recipe := quake_hazard_struck if index % AbominationEscalation.GAPS_PER_RING == 0 else quake_hazard_quiet
		shaped_hazard_requested.emit(recipe, quake_shapes[index])
		quake_pieces_requested += 1


func _enter_emerge() -> void:
	# Shared by the first arrival and every re-emergence.
	emergences += 1
	_set_tangible(true)
	if body_root != null:
		body_root.visible = true
	_update_rise_visual(0.0)
	_sync_sheet()
	if pixel_fx != null:
		pixel_fx.begin_emerge()
	GameAudio.play_sfx(boss.emerge_sound)


func preview_presentation_state(next: BossState) -> bool:
	# RENDER WARM-UP ONLY (docs/ARCHITECTURE.md "Run entry and render preparation"): on a shell prepared by
	# enemy.gd build_presentation_preview() that never entered the tree, show
	# the EMISSION LAYER of `next` through the shipped _base_glow() path (the
	# WINDUP/ATTACK telegraph glow, the RECOVERY glow). No entry effect, timer,
	# cue, lane, hazard or history entry. Refused inside a tree.
	if is_inside_tree():
		return false
	state = next
	refresh_base_emission()
	return true


func emerge_at(point: Vector3) -> bool:
	# Called by BossDirector after the relocation warning. Returns false if
	# the boss is not waiting for one (stale call).
	if is_dead or state != BossState.HIDDEN:
		return false
	global_position = point
	relocation_pending = false
	far_time = 0.0
	visible_time = 0.0
	state = BossState.EMERGE
	state_time = 0.0
	state_history.append(BossState.EMERGE)
	if state_history.size() > STATE_HISTORY_LIMIT:
		state_history.remove_at(0)
	_enter_emerge()
	refresh_base_emission()
	return true


func _set_tangible(value: bool) -> void:
	# Underground: no hit layer (bullet rays skip it). The body bits follow
	# the shared hooks below (enemy.gd BODY COLLISIONS).
	_tangible = value
	_refresh_body_collision()


func is_hit_layer_enabled() -> bool:
	return _tangible


func is_grounded() -> bool:
	# Fully present only: while rising, sinking or hidden the boss never
	# blocks or shoves the player or any other body (EMERGE stays shootable).
	return state == BossState.APPROACH or state == BossState.WINDUP \
		or state == BossState.ATTACK or state == BossState.RECOVERY


func _passes_enemy_bodies() -> bool:
	# A committed CHARGE follows its marked lane through ordinary enemies;
	# walls and the player still stop it (is_on_wall ends the sprint).
	return state == BossState.ATTACK and active_pattern != null \
		and active_pattern.kind == BossAttackPattern.Kind.CHARGE


func accepts_body_shove() -> bool:
	# Bosses are immovable by walking (data: resistance 1.0); this also keeps
	# telegraphs honest should a future boss be authored as pushable.
	return super() and (state == BossState.APPROACH or state == BossState.RECOVERY)


func apply_knockback(direction: Vector3, strength: float) -> void:
	# Reduced knockback (knockback_resistance in the definition) while
	# walking or recovering; ignored entirely during a telegraph/attack (the
	# snapshot must stay valid) and while emerging/underground.
	if state == BossState.APPROACH or state == BossState.RECOVERY:
		super(direction, strength)
		return
	knockback_ignored += 1


func take_hit(damage: float = 100.0, from_bleed: bool = false) -> bool:
	# Underground the boss cannot be damaged.
	if not can_take_damage():
		return false
	return super(damage, from_bleed)


func _update_bleed(delta: float) -> void:
	# Bleed stacks PAUSE while the boss is underground (instead of ticking
	# into an intangible body and being lost) and resume when it is back.
	if not can_take_damage():
		return
	super(delta)


func _on_death() -> void:
	# Runs once, right after is_dead was set by take_hit().
	_set_state(BossState.DEATH)


func _play_hit_feedback(lethal: bool, flash_color: Color = Color.WHITE) -> void:
	# Non-lethal hits keep the shared white flash. The lethal one gets a
	# slow, readable collapse instead of the 0.08 s squash of small enemies.
	# The tween is node-bound: it pauses with the tree and dies with the scene.
	if not lethal:
		super(lethal, flash_color)
		return
	if hit_tween != null and hit_tween.is_valid():
		hit_tween.kill()
	hit_material.emission_enabled = true
	hit_material.emission = Color(1.0, 0.95, 0.8)
	hit_material.emission_energy_multiplier = 3.0
	hit_tween = create_tween()
	var target: Node3D = visual_root if visual_root != null else mesh
	hit_tween.set_parallel(true)
	if visual_binding != null:
		# ACTOR PRESENTATION: the custom visual plays its death pose; the same
		# 1.1 s collapse (unless the appearance turned procedural poses off)
		# and the flash fade mirrored to its per-instance overlay.
		visual_binding.play_death()
		_mirror_custom_status()
		if _sheet != null:
			hit_tween.tween_method(_sheet.collapse, 0.0, 1.0, 1.1)
		if visual_binding.procedural_pose:
			hit_tween.tween_property(target, "scale", Vector3(1.4, 0.25, 1.4), 1.1).set_ease(Tween.EASE_IN)
			hit_tween.tween_property(target, "position:y", -0.6, 1.1).set_ease(Tween.EASE_IN)
		hit_tween.tween_method(_set_flash_energy, 3.0, 0.0, 1.1)
	else:
		hit_tween.tween_property(target, "scale", Vector3(1.4, 0.25, 1.4), 1.1).set_ease(Tween.EASE_IN)
		hit_tween.tween_property(target, "position:y", -0.6, 1.1).set_ease(Tween.EASE_IN)
		hit_tween.tween_property(hit_material, "emission_energy_multiplier", 0.0, 1.1)
	hit_tween.set_parallel(false)
	hit_tween.tween_callback(queue_free)


func _base_glow() -> Dictionary:
	# Telegraph/attack orange > recovery purple > elite/carrier (never set
	# for a boss) > none. See EMISSION LAYERS in enemy.gd.
	# STAGE ESCALATION: the quake tell glows ash-green instead of orange, and
	# an escalated body keeps a faint green idle glow (readable at a glance).
	if escalation_active and active_pattern != null and active_pattern.kind == BossAttackPattern.Kind.QUAKE \
			and (state == BossState.WINDUP or state == BossState.ATTACK):
		return {"color": escalation_tune.quake_glow, "energy": 1.7}
	if state == BossState.WINDUP or state == BossState.ATTACK:
		return {"color": TELEGRAPH_GLOW, "energy": 1.6}
	if state == BossState.RECOVERY:
		return {"color": RECOVERY_GLOW, "energy": 0.7}
	if escalation_active and (state == BossState.APPROACH or state == BossState.EMERGE):
		return {"color": escalation_tune.quake_glow, "energy": 0.3}
	return super()


func _is_on_screen() -> bool:
	if screen_check_override >= 0:
		return screen_check_override == 1
	if not is_inside_tree() or state == BossState.HIDDEN:
		return false
	var camera := get_viewport().get_camera_3d()
	if camera == null or not camera.is_inside_tree():
		return false
	var point := global_position + Vector3.UP * 1.4
	if camera.is_position_behind(point):
		return false
	var rect := get_viewport().get_visible_rect().grow(-boss.screen_margin)
	return rect.has_point(camera.unproject_position(point))


# ----------------------------------------------------------------- visuals --

func _bind_custom_visual(root: Node3D, _radius: float, height: float) -> void:
	# ACTOR PRESENTATION: the custom visual takes the body root's place, so
	# rise / sink, lean, facing and the collapse move it; the club arms
	# (arm_pivots) and the escalation accents exist only on the built-in body.
	# Used by the Gravebound Pursuer and the Thirsting Saint as well.
	_body_height = height
	body_root = root
	_sheet = visual_binding.model as AbominationMotion


func _sync_sheet() -> void:
	if _sheet == null:
		return
	_sync_body_sheet(escalation_active)
	if state == BossState.WINDUP:
		(_sheet as AbominationMotion).windup(active_pattern.kind, state_time / maxf(windup_seconds, 0.001))
	elif state == BossState.ATTACK:
		(_sheet as AbominationMotion).strike(active_pattern.kind, state_time, escalation_tune)


func _sync_body_sheet(second_form: bool) -> void:
	_sheet.face(facing, second_form)
	match state:
		BossState.EMERGE:
			_sheet.rise(state_time / boss.emerge_seconds)
		BossState.APPROACH:
			_sheet.approach(state_time, velocity.x * velocity.x + velocity.z * velocity.z > 0.01)
		BossState.RECOVERY:
			_sheet.recovery(state_time / maxf(_recovery_seconds(), 0.001))
		BossState.BURROW:
			_sheet.rise(1.0 - state_time / boss.burrow_seconds)
		BossState.DEATH:
			_sheet.collapse(0.0)


func _custom_visual_faces_itself() -> bool:
	return true


func _boss_action_for(next: int) -> StringName:
	match next:
		BossState.WINDUP:
			return &"windup"
		BossState.ATTACK:
			return &"attack"
		BossState.RECOVERY:
			return &"recover"
		BossState.EMERGE, BossState.BURROW, BossState.HIDDEN:
			return &"special"
	return &""


func _face(direction: Vector3) -> void:
	direction.y = 0.0
	if _sheet != null or body_root == null or direction.length_squared() < 0.01:
		return
	body_root.rotation.y = atan2(-direction.x, -direction.z)


func _update_rise_visual(progress: float) -> void:
	# 0 = fully underground, 1 = standing. Visual only (the hitbox does not
	# move), which is why EMERGE/BURROW are harmless.
	if body_root == null or is_dead:
		return
	var p := clampf(progress, 0.0, 1.0)
	body_root.position.y = lerpf(-_body_height * 0.9, 0.0, p)


func _update_windup_visual(progress: float) -> void:
	# Charge: lean forward and paw; slam: raise both club arms high. The lane
	# fill is the precise countdown; the pose is the readable silhouette.
	if active_pattern == null or body_root == null:
		return
	if _sheet != null:
		if active_pattern.kind == BossAttackPattern.Kind.CHARGE:
			_update_lane(progress)
		elif active_pattern.kind == BossAttackPattern.Kind.QUAKE:
			_set_accent_heat(progress)
		return
	if active_pattern.kind == BossAttackPattern.Kind.CHARGE:
		body_root.rotation.x = -0.35 * progress
		_update_lane(progress)
		for pivot in arm_pivots:
			pivot.rotation.x = 0.6 * progress
	elif active_pattern.kind == BossAttackPattern.Kind.QUAKE:
		# GRAVE QUAKE tell: both clubs hauled high over the hump, the body
		# rocks back and trembles harder, the ash-green accent heats up.
		body_root.rotation.x = 0.24 * progress
		body_root.position.x = 0.06 * sin(state_time * 42.0) * progress
		for pivot in arm_pivots:
			pivot.rotation.x = -2.8 * progress
		_set_accent_heat(progress)
	else:
		body_root.rotation.x = 0.15 * progress
		for pivot in arm_pivots:
			pivot.rotation.x = -2.4 * progress


func _update_quake_pound() -> void:
	# GRAVE QUAKE attack pose, derived from state_time only (freezes with the
	# run): one pound per ring beat, the lead arm alternating, both clubs
	# planted for the last band; the accent flashes on every beat.
	if body_root == null or escalation_tune == null:
		return
	var stagger := escalation_tune.quake_stagger_seconds
	var last := maxi(escalation_tune.ring_count() - 1, 0)
	var beat := clampi(int(floorf(state_time / stagger)), 0, last)
	var local := state_time - stagger * float(beat)
	var lift := 0.0
	if beat < last:
		lift = smoothstep(QUAKE_POUND_SECONDS, stagger, local)
	for index in range(arm_pivots.size()):
		var lead := (index + beat) % 2 == 0
		arm_pivots[index].rotation.x = lerpf(0.95, -1.5 if lead else -0.5, lift)
	if _sheet == null:
		body_root.rotation.x = lerpf(-0.32, 0.04, lift)
		body_root.position.x = 0.0
	quake_pound_beat = beat
	_set_accent_heat(1.0 - 0.55 * smoothstep(0.0, QUAKE_POUND_SECONDS * 2.0, local))


func _set_accent_heat(heat: float) -> void:
	# Escalated look only: the club cracks and pustules glow hotter.
	if not escalation_active or escalation_tune == null:
		return
	escalation_accent_heat = clampf(heat, 0.0, 1.0)
	var color := escalation_tune.accent_color.lerp(escalation_tune.accent_hot_color, escalation_accent_heat)
	if _escalation_accent_material != null:
		_escalation_accent_material.albedo_color = color
	if _abom_pustule_material != null:
		_abom_pustule_material.albedo_color = color


func _update_attack_pose() -> void:
	if body_root == null or active_pattern == null:
		return
	if active_pattern.kind == BossAttackPattern.Kind.QUAKE:
		_update_quake_pound()
		return
	if _sheet != null:
		return
	if active_pattern.kind == BossAttackPattern.Kind.SLAM:
		# Arms smashed down into the sand.
		body_root.rotation.x = -0.3
		for pivot in arm_pivots:
			pivot.rotation.x = 0.9
	else:
		body_root.rotation.x = -0.45


func _reset_pose() -> void:
	if body_root == null:
		return
	body_root.rotation.x = 0.0
	body_root.position.x = 0.0
	for pivot in arm_pivots:
		pivot.rotation.x = 0.0
	_set_accent_heat(0.0)


func _build_body_visual(radius: float, height: float, _color: Color) -> void:
	# Hide the capsule and build a hunched brute facing -Z. Skin parts share
	# hit_material (hit flash, death collapse); bones, eyes and pustules have
	# their own materials and keep their colour.
	mesh.visible = false
	_body_height = height
	body_root = Node3D.new()
	body_root.name = "AbominationBody"
	add_child(body_root)
	visual_root = body_root
	var s := radius / 1.1
	# Body GEOMETRY is shared (SharedGeometry, immutable; the same exact
	# sizes as before): the rise/sink, lean, arm swings and the death collapse
	# are NODE transforms, and every material stays private. The charge lane
	# (_build_lane) stays PRIVATE because _show_lane() resizes it.
	# [mesh, position, rotation] for the skin: legs, hips, torso, back hump,
	# low head and jaw.
	var skin_parts := [
		[SharedGeometry.box(Vector3(0.55, 1.1, 0.6) * s), Vector3(0.5, 0.55, 0.1) * s, Vector3.ZERO],
		[SharedGeometry.box(Vector3(0.55, 1.1, 0.6) * s), Vector3(-0.5, 0.55, 0.1) * s, Vector3.ZERO],
		[SharedGeometry.box(Vector3(1.4, 0.55, 0.9) * s), Vector3(0.0, 1.25, 0.05) * s, Vector3.ZERO],
		[SharedGeometry.box(Vector3(2.0, 1.25, 1.35) * s), Vector3(0.0, 1.95, -0.1) * s, Vector3(0.35, 0.0, 0.0)],
		[SharedGeometry.ball(0.85 * s), Vector3(0.0, 2.55, 0.35) * s, Vector3.ZERO],
		[SharedGeometry.box(Vector3(0.65, 0.55, 0.65) * s), Vector3(0.0, 2.3, -0.95) * s, Vector3.ZERO],
		[SharedGeometry.box(Vector3(0.55, 0.22, 0.55) * s), Vector3(0.0, 2.0, -1.05) * s, Vector3(0.25, 0.0, 0.0)],
	]
	for part in skin_parts:
		_add_part(body_root, part[0], part[1], part[2], hit_material)
	# Two long club arms on shoulder pivots, knuckles dragging in the sand.
	for side in [-1.0, 1.0]:
		var pivot := Node3D.new()
		pivot.position = Vector3(1.2 * side, 2.35, -0.2) * s
		body_root.add_child(pivot)
		arm_pivots.append(pivot)
		_add_part(pivot, SharedGeometry.box(Vector3(0.48, 1.15, 0.48) * s), Vector3(0.1 * side, -0.55, 0.0) * s,
			Vector3(0.0, 0.0, 0.18 * side), hit_material)
		_add_part(pivot, SharedGeometry.box(Vector3(0.75, 1.0, 0.75) * s), Vector3(0.2 * side, -1.6, -0.15) * s,
			Vector3.ZERO, hit_material)
	# Bone spikes along the hump.
	var bone := _flat_material(BONE_COLOR)
	var spike := SharedGeometry.prism(Vector3(0.22, 0.55, 0.22) * s)
	for index in range(4):
		_add_part(body_root, spike, Vector3(0.0, 3.05 - 0.12 * float(index), 0.55 - 0.32 * float(index)) * s,
			Vector3(-0.3, 0.0, 0.0), bone)
	# Glowing eyes and infected pustules (do not flash with the skin).
	_abom_eye_material = _flat_material(EYE_COLOR)
	for side in [-1.0, 1.0]:
		_add_part(body_root, SharedGeometry.box(Vector3(0.12, 0.08, 0.05) * s), Vector3(0.17 * side, 2.38, -1.28) * s,
			Vector3.ZERO, _abom_eye_material)
	_abom_pustule_material = _flat_material(SKIN_SPOT_COLOR)
	var spots := [Vector3(0.85, 2.5, -0.35), Vector3(-0.9, 2.3, -0.2), Vector3(0.45, 2.9, 0.2),
		Vector3(-0.35, 2.75, 0.55), Vector3(0.7, 1.7, -0.75)]
	for spot in spots:
		_add_part(body_root, SharedGeometry.ball(0.14 * s), spot * s, Vector3.ZERO, _abom_pustule_material)
	if escalation_active:
		_build_escalation_look(s)


func _build_escalation_look(s: float) -> void:
	# STAGE ESCALATION look (bounded: 6 extra shared-geometry parts, private
	# materials): ashen skin (hit_material keeps the white hit flash, which is
	# emission), ash-green eyes and pustules, two glowing crack bands around
	# each club and two large shoulder pustules.
	hit_material.albedo_color = escalation_tune.skin_tint
	_abom_eye_material.albedo_color = escalation_tune.eye_color
	_escalation_accent_material = _flat_material(escalation_tune.accent_color)
	_abom_pustule_material.albedo_color = escalation_tune.accent_color
	var crack := SharedGeometry.box(Vector3(0.8, 0.09, 0.8) * s)
	for index in range(arm_pivots.size()):
		var side := -1.0 if index == 0 else 1.0
		for height in [-1.35, -1.85]:
			_add_part(arm_pivots[index], crack, Vector3(0.2 * side, float(height), -0.15) * s, Vector3.ZERO,
				_escalation_accent_material)
	for spot in [Vector3(1.05, 2.75, 0.1), Vector3(-1.05, 2.7, 0.15)]:
		_add_part(body_root, SharedGeometry.ball(0.21 * s), (spot as Vector3) * s, Vector3.ZERO, _escalation_accent_material)
	_set_accent_heat(0.0)


# PRIVATE (unshared, resizable) primitives. Body parts above use the shared
# SharedGeometry cache instead; keep these for anything written at runtime.
static func _box(size: Vector3) -> BoxMesh:
	var box := BoxMesh.new()
	box.size = size
	return box


static func _sphere(radius_value: float) -> SphereMesh:
	var sphere := SphereMesh.new()
	sphere.radius = radius_value
	sphere.height = radius_value * 2.0
	return sphere


static func _flat_material(color: Color) -> StandardMaterial3D:
	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.albedo_color = color
	return material


func _add_part(parent: Node3D, shape: PrimitiveMesh, position_value: Vector3, rotation_value: Vector3,
		material: Material) -> MeshInstance3D:
	var part := MeshInstance3D.new()
	part.mesh = shape
	part.material_override = material
	part.position = position_value
	part.rotation = rotation_value
	parent.add_child(part)
	return part


func _build_lane() -> void:
	# Ground telegraph for the CHARGE. It marks every position of the
	# player's CENTRE at which the moving body would bite (the same
	# "centre inside the marker" convention as the hazard discs): the body's
	# contact capsule (radius + 0.05) PLUS the player's capsule radius
	# (0.45 m), i.e. half-width 1.6 m for the shipped boss, along the whole
	# sweep including both rounded ends (charge_distance + 2 x half-width).
	# A player whose centre stays outside the lane cannot be bitten by the
	# charge. A brighter fill grows from the boss to the far end during the
	# windup. top_level: world-anchored, freed with the boss.
	# PIXEL PRESENTATION: the opted-in Abomination draws the SAME rectangle as
	# pixel cells instead (lane = the renderer's slot on the shared plane; no
	# box lane, no lane_fill). Subclasses build the box lane below unchanged.
	if pixel_identity_ok():
		pixel_fx = AbominationPixelFx.new()
		add_child(pixel_fx)
		pixel_fx.setup(self)
		lane = pixel_fx.lane_node()
		return
	lane_material = StandardMaterial3D.new()
	lane_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	lane_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	lane_material.albedo_color = Color(LANE_COLOR.r, LANE_COLOR.g, LANE_COLOR.b, 0.28)
	lane = MeshInstance3D.new()
	lane.name = "ChargeLane"
	lane.top_level = true
	lane.mesh = BoxMesh.new()
	lane.material_override = lane_material
	lane.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	lane.visible = false
	add_child(lane)
	lane_fill_material = StandardMaterial3D.new()
	lane_fill_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	lane_fill_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	lane_fill_material.albedo_color = Color(LANE_COLOR.r, LANE_COLOR.g, LANE_COLOR.b, 0.6)
	lane_fill = MeshInstance3D.new()
	lane_fill.mesh = BoxMesh.new()
	lane_fill.material_override = lane_fill_material
	lane_fill.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	lane.add_child(lane_fill)


func get_lane_half_width() -> float:
	# Half the marked lane width (see _build_lane): contact capsule radius
	# (definition radius + 0.05, enemy.gd) + the player's capsule radius.
	var radius := definition.radius if definition != null else 0.45
	return radius + 0.05 + get_player_radius()


func get_player_radius() -> float:
	# The live player's capsule radius (0.45 m in player.tscn), read from
	# its collision shape so the marker follows any future resize.
	if is_instance_valid(player):
		var shape_node := player.get_node_or_null("CollisionShape3D") as CollisionShape3D
		if shape_node != null and shape_node.shape is CapsuleShape3D:
			return (shape_node.shape as CapsuleShape3D).radius
	return 0.45


func get_lane_length() -> float:
	if active_pattern == null:
		return 0.0
	return get_charge_distance() + 2.0 * get_lane_half_width()


func _show_lane() -> void:
	if lane == null or active_pattern == null:
		return
	if pixel_fx != null:
		# The rectangle the box lane covered: from half a lane width behind the
		# snapshotted origin, get_lane_length() long, on the player's ground.
		var half_width := get_lane_half_width()
		var start := aim_origin - aim_direction * half_width
		start.y = player.global_position.y if is_instance_valid(player) else aim_origin.y
		pixel_fx.show_lane(start, aim_direction, half_width, get_lane_length(), LANE_LIFT)
		_show_tracking_fan()
		return
	var width := get_lane_half_width() * 2.0
	var length := get_lane_length()
	(lane.mesh as BoxMesh).size = Vector3(width, 0.03, length)
	(lane_fill.mesh as BoxMesh).size = Vector3(width * 0.6, 0.035, length)
	# Centre: halfway along the sprint. Local -Z points along the sprint, so
	# the start (behind the boss's back edge) is at local z = +length / 2.
	var center := aim_origin + aim_direction * (get_charge_distance() * 0.5)
	var ground_y := player.global_position.y if is_instance_valid(player) else aim_origin.y
	lane.global_position = Vector3(center.x, ground_y + 0.07, center.z)
	lane.global_rotation = Vector3(0.0, atan2(-aim_direction.x, -aim_direction.z), 0.0)
	lane.visible = true
	_update_lane(0.0)
	_show_tracking_fan()


func _update_lane(progress: float) -> void:
	if pixel_fx != null:
		pixel_fx.set_lane_progress(progress)
		return
	if lane == null or lane_fill == null or not lane.visible:
		return
	var length := get_lane_length()
	var p := clampf(progress, 0.02, 1.0)
	lane_fill.scale = Vector3(1.0, 1.0, p)
	lane_fill.position = Vector3(0.0, 0.0, length * 0.5 - length * p * 0.5)
	lane_material.albedo_color.a = 0.24 + 0.3 * progress


func _hide_lane() -> void:
	if pixel_fx != null:
		pixel_fx.hide_lane()
		pixel_fx.end_travel()
		return
	if lane != null:
		lane.visible = false


func _ground_shadow_visible() -> bool:
	return state != BossState.HIDDEN


func _allows_crowd_rest() -> bool:
	# Phase/charge motion and attack bookkeeping always resolve at full rate.
	return false


func _terrain_steering_kind() -> int:
	# TERRAIN STEERING (enemy.gd): only the APPROACH walk is ground pursuit
	# (its velocity is redirected around scenery at the same speed; the body's
	# bounded turn `facing` and every attack snapshot stay authored). EMERGE,
	# WINDUP, the committed ATTACK, RECOVERY, BURROW/HIDDEN relocation and
	# DEATH never steer. The Thirsting Saint inherits this rule.
	if state == BossState.APPROACH:
		return TerrainSteering.KIND_PURSUIT
	return TerrainSteering.KIND_NONE
