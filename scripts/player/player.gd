extends CharacterBody3D

# Character and weapon data come from CharacterDefinition/WeaponDefinition
# resources (data/characters, data/weapons) listed by the catalog. Player
# no longer contains "if this is the Scattergunner" branches: every difference
# between the pistol, scythe and shotgun is a value in a .tres file.
# Signals request gameplay objects from the arena; they are not parented
# to the moving player, so projectiles and slashes stay in world space.
#
# UPGRADES
# The old three fixed upgrade slots are gone. Player owns one UpgradeState
# (scripts/upgrades/upgrade_state.gd) holding this run's ranks; its
# WeaponStats are the final, capped numbers every attack uses. Each attack
# copies those numbers into an AttackPayload SNAPSHOT that travels with the
# signal, so an upgrade chosen mid-flight never alters existing projectiles.
# Upgrade-specific behavior is driven by stat values, not by upgrade IDs:
#   crit_chance > 0            roll a critical hit per projectile
#   double_blast_chance > 0    maybe schedule ONE weaker follow-up volley
#   whirlwind_every > 0        every Nth swing becomes a 360-degree swing
#   dash_cooldown > 0          Sand Step dash on the "dash" action (Space);
#                              a weapon may own it from rank 0
#                              (WeaponDefinition.base_dash_*, the Reaper)
#   hot_barrel_every > 0       every Nth valid trigger pull is ONE hot salvo
#   impact_damage > 0          each trigger shares one Heavy Impact budget
#   soul_harvest_every > 0     every Nth scythe kill: short walk-speed burst
#   steady_hand_bonus > 0      1 s standing still empowers the next trigger
#   shrapnel_count > 0         a regular trigger's selected pellets drop shards
#   backpedal_speed_bonus > 0  a regular trigger while backing away: walk burst
#   harvest_swing_bonus > 0    a swing hitting 3+ enemies empowers the next one
#   blood_path_seconds > 0     dash_step feeds the Blood Path (CombatController)
#
# ACTION IDS (Character Skill Expansion)
# Every valid trigger, swing and Sand Step dash gets a new positive id from
# ONE run-owned counter (_next_action_id): AttackPayload.attack_id and
# current_dash_id. Physics frames and object ids are never used as attack
# identities. A Double Blast follow-up keeps its trigger's id.
#
# STEADY HAND (stable id steady_hand; Gunslinger)
# steady_charge counts ACTIVE seconds (physics steps with combat enabled) in
# which the player wants no ground movement (no move input) and is not in a
# Sand Step phase. Any move input or dash discards the charge AND a stored
# readiness. After STEADY_CHARGE_SECONDS the next valid trigger is
# empowered by +steady_hand_bonus (AttackPayload.make_boosted: added to a
# Hot Barrel surcharge of the same trigger, never multiplied; before the
# Split Shot division; no guaranteed crit); firing while charging is
# allowed and keeps the charge. The empowered trigger consumes it and the
# charge restarts from zero. Travel discards it.
#
# BACKPEDAL (stable id backpedal; Scattergunner)
# A REGULAR trigger (never the Double Blast follow-up) whose step wants
# ground movement within BACKPEDAL_MAX_ANGLE of the opposite of the aim
# (current move input and aim; never knockback, velocity or a teleport)
# starts a BACKPEDAL_SECONDS walking bonus, at most once per
# BACKPEDAL_LOCK_SECONDS (no stacking). The bonus applies only while the
# player keeps backing away: any other step ends it at once. Both timers run
# on active time only. It is an ADDITIVE walking bonus inside the existing
# walk composition and cap (walk_multiplier_for); it changes no collision
# bit, gives no dodge and no invulnerability. Travel ends the bonus; its lock
# keeps counting only in active time.
#
# HARVEST SWING (stable id harvest_swing; Desert Reaper)
# CombatController.perform_melee reports every swing's DISTINCT direct
# targets (register_harvest_swing). An unboosted swing with at least 3 stores
# ONE charge (no stacking); the next swing consumes it at the trigger, hit or
# miss, and adds +harvest_swing_bonus to its DIRECT damage only. An
# empowered swing never stores the next charge. Travel discards it; a new
# run has a new Player.
#
# HOT BARREL (run-owned, this Player)
# hot_barrel_counter counts VALID trigger pulls of a projectile weapon:
# _perform_attack() only runs for an enabled, unpaused, ready, aimed attack,
# so blocked/paused/disabled attempts never count. Projectiles, pellets,
# impacts, ricochets and Double Blast follow-ups never count. When the counter
# reaches hot_barrel_every, THIS trigger fires one empowered salvo
# (AttackPayload.make_empowered) and the counter restarts at 0; a rank change
# never banks catch-up shots (at most one empowered salvo per trigger).
# Restart creates a new Player (counter 0); area travel keeps it.
#
# CHARACTER SKILL AUDIO (cue IDs: scripts/audio/character_skill_audio.gd)
# Every trigger/swing still plays exactly ONE base attack sound:
#   ordinary        weapon.attack_sound (or the Whirlwind sound)
#   hot only        an OWNED Gunslinger trigger (GunslingerArt.owns): the hot
#                   report GunslingerArt.HOT_REPORT (gun_shot_hot, same gun
#                   group) REPLACES gun_shot; any other weapon keeps
#                   weapon.attack_sound at HOT_SHOT_PITCH
#   steady          STEADY_SHOT (a heavier report) instead of the base report;
#                   steady + hot = STEADY_SHOT once at HOT_SHOT_PITCH, never
#                   two gunshots
#   harvest charge  HARVEST_SWING instead of the base swing sound (the
#                   Whirlwind sound included), hit or miss
# STEADY_READY plays once per false -> true readiness change (never while
# ready, never per step), HARVEST_CHARGE once per stored charge. All of them
# are requested only inside an armed physics step (combat_enabled), so pause,
# modals, travel, the secured finale and results never get a late cue.
#
# SOUL HARVEST (run-owned, this Player)
# CombatController reports every ACCEPTED scythe kill (DamageSource: direct
# melee or primary bleed) once through register_scythe_kill(). Every
# soul_harvest_every-th one starts (or REFRESHES, never stacks) a walking
# buff of soul_speed_mult for soul_seconds of active time; the duration only
# counts down in physics steps with combat enabled, so pause/modals/travel
# freeze it. get_walk_speed() applies it under MAX_WALK_MULTIPLIER together
# with blessings and identity; the Sand Step dash never uses it.
#
# The choices come from endless character LEVELS (kill XP collected as
# Mutation Shards, owned by the arena's RunState), not from fixed kill
# milestones. Player
# still owns only the weapon ranks; the character level is not stored here.
#
# CONTROLLER AIM AND INPUT
# Movement, attack and dash are read through the GameInput autoload:
#   - movement: GameInput.get_move_vector() (WASD/arrows unchanged, left
#     stick with the player's radial move deadzone);
#   - aim: the LAST MEANINGFUL AIMING INPUT decides (GameInput aim source).
#     MOUSE keeps the original camera-ray aim. STICK maps the right stick
#     from SCREEN space onto the horizontal XZ plane through the live camera
#     basis (stick up = away from the camera on screen). Inside the aim
#     deadzone the last valid stick direction is retained; before the first
#     stick input the last movement direction is used, so a pad player can
#     attack without ever touching the right stick. Optional smoothing
#     (InputSettings.aim_response) turns the aim towards the stick instead
#     of snapping. A small ground arrow shows the stick aim direction;
#   - attack/dash: GameInput.gameplay_pressed / gameplay_just_pressed, which
#     ignore a button still held from closing a menu (see GameInput).
# Holding the aim stick never fires by itself: attacking needs the attack
# action (right trigger by default), exactly like the mouse button.
#
# PRESENTATION
# CharacterDefinition decides whether the shared scene's sprite art is used
# (uses_scene_sprite / sprite_frames). Without art the coloured capsule and
# the weapon model stay visible. WeaponDefinition.model_kind chooses the
# code-built weapon: BOX (pistol, shotgun) or SCYTHE (Desert Reaper). A
# scythe swing rotates the model across the payload's REAL arc, centred on
# the aim, in WeaponDefinition.swing_seconds; the ground sector drawn by the
# arena shows the exact reach and arc of the one hit test.
# WEAPON LOOKS (docs/ARCHITECTURE.md "Weapon looks and skin accents"): the
# drawn weapon is chosen per Player instance, in this order:
#   1. appearance.weapon_scene   explicit replacement scene (unchanged)
#   2. weapon_look_override      per-instance WeaponLook (QA / tests)
#   3. appearance.weapon_look    the shipped animated weapon sprite
#   4. the code-built model      fallback when 1-3 are missing or invalid
# A replacement hides only the code-built MESHES (Box; Scythe/Shaft,
# Scythe/Head/Collar, Scythe/Head/Blade). WeaponModel, Scythe and Scythe/Head
# stay as nodes, so the swing origin, the Titan overlay parent and every
# fallback path keep working. hide_weapon_with_sprite hides the whole weapon
# only while NO replacement is shown; appearance.hide_weapon always hides it.
# Presentation only: no origin, hit test, timer, stat, RNG or sound reads it.
#
# BODY COLLISIONS (rules and layers: scripts/physics/body_contacts.gd)
# The player is blocked by grounded enemy bodies (layer value 16) and walls, and
# enemies are blocked by the player; nothing an enemy does ever moves the
# player. Walking into a pushable enemy offers it the pressing part of the
# walking velocity (at most MAX_PLAYER_SHOVE_CONTACTS contacts per step); the
# enemy's data decides how much it yields (Walker/Runner/Scarab with real
# resistance, Jackal/surfaced Scorpion slightly, a landed Vulture lightly,
# Tank/Bloated/bosses not at all) and it only moves if it has room, so a
# crowded line or a wall stops the player instead of a pushed train.
# Sand Step (dash + grace) drops the enemy-body bit: it phases through bodies,
# never walls. When protection ends inside a body, that body is excepted
# until the two separate (no pop), while contact infection is judged as
# before by the enemies' ContactAreas.
const CHARACTERS := preload("res://scripts/characters/character_catalog.gd")
const BODY := preload("res://scripts/physics/body_contacts.gd")
const ImpactContext := preload("res://scripts/combat/impact_context.gd")
signal shot_requested(origin: Vector3, direction: Vector3, payload: AttackPayload, critical: bool)
signal melee_requested(origin: Vector3, direction: Vector3, payload: AttackPayload, critical: bool)
# Sand Step feedback for the HUD/tests, and the end of contact protection so
# the arena can re-check enemies that are still overlapping the player.
signal dash_started(direction: Vector3)
signal contact_protection_ended
# Blood Path (CombatController.on_dash_step): one physics step whose phase was
# DASHING, with the body's position before and after that step's
# move_and_slide (the ACTUAL movement; walls already applied).
signal dash_step(dash_id: int, from: Vector3, to: Vector3)
# ULTIMATES (scripts/ultimates/; the run's UltimateController decides):
#   ultimate_requested   the dedicated "ultimate" action was pressed in an
#                        armed step (never fires the weapon itself)
#   trigger_fired        a REGULAR projectile trigger right after its normal
#                        salvo left (never per pellet, never a Double Blast
#                        follow-up, never a refused attempt)
#   ultimate_dash_step   one physics step of an Ultimate cutting dash, with
#                        the body's ACTUAL movement (walls applied)
signal ultimate_requested
signal trigger_fired(origin: Vector3, direction: Vector3, payload: AttackPayload)
signal ultimate_dash_step(from: Vector3, to: Vector3)
# PRESENTATION ONLY (Scattergunner pixel effects; CombatController's Scattergunner muzzle): ONE
# notice per REAL Double Blast follow-up volley, emitted right after
# _fire_volley() with that volley's actual origin, direction and payload.
# Deliberately NOT trigger_fired (which stays primary-only for the Ultimates:
# Crossfire / Dragon Breath must never see a follow-up); no Ultimate connects
# to it, and it changes no timing, RNG, count, rumble or sound.
signal follow_up_fired(origin: Vector3, direction: Vector3, payload: AttackPayload)

const ShrapnelContext := preload("res://scripts/combat/shrapnel_context.gd")
# Cue IDs and the Hot Barrel report pitch (pure script, names no autoload).
const SkillAudio := preload("res://scripts/audio/character_skill_audio.gd")
# Gunslinger pixel style ownership and its hot report (pure script).
const GunslingerArt := preload("res://scripts/presentation/gunslinger_pixel_art.gd")
# Scattergunner pixel style ownership (pure script).
const ScatterArt := preload("res://scripts/presentation/scattergunner_pixel_art.gd")
# Desert Reaper pixel style ownership (pure script): stamped into a
# swing's snapshot from the weapon resource; presentation only.
const ReaperArt := preload("res://scripts/presentation/reaper_pixel_art.gd")
# Combat-targeting provenance (pure script): the stable weapon key of a trigger.
const HitProvenance := preload("res://scripts/combat/hit_provenance.gd")
# Character Skill Expansion timings (see the header; one source of truth in
# WeaponStats, shared with the card text).
const STEADY_CHARGE_SECONDS := WeaponStats.STEADY_CHARGE_SECONDS
const BACKPEDAL_SECONDS := WeaponStats.BACKPEDAL_SECONDS
const BACKPEDAL_LOCK_SECONDS := WeaponStats.BACKPEDAL_LOCK_SECONDS
const BACKPEDAL_MAX_ANGLE := WeaponStats.BACKPEDAL_MAX_ANGLE
const HARVEST_MIN_TARGETS := WeaponStats.HARVEST_MIN_TARGETS

# SAND STEP TIMING (seconds). The dash itself lasts DASH_DURATION and moves
# dash_distance units (about 28-34 units/s instead of the normal 8). Contact
# is ignored during the dash plus DASH_GRACE afterwards: 0.28 s in total, a
# short, readable "slip through the crowd" window, not invulnerability. When
# it ends, the arena immediately checks for enemies still overlapping the
# player, so ending a dash INSIDE a zombie is still instant contact death.
const DASH_DURATION := 0.16
const DASH_GRACE := 0.12
const DASH_TIME_MARGIN := 0.05
const DASH_ACTION := &"dash"
const DASH_COLOR := Color(1.0, 0.78, 0.42)

# ULTIMATE HOOKS (owned by the run's UltimateController / its one effect;
# the Player only enforces them inside its own physics step):
#   ULTIMATE_ACTION         the dedicated, rebindable action (Q / right stick
#                           press by default); read through GameInput like
#                           Attack and Sand Step (held-input suppression)
#   attack lock             Sun Lance: the barrage IS the weapon; the normal
#                           trigger does not fire while it runs
#   melee modifier          Titan Scythe: copied into each swing's payload
#                           snapshot (never into WeaponStats or resources)
#   weapon overlay          Titan Scythe (Ultimate pixel effects, presentation only):
#                           set_ultimate_weapon_overlay() parents ONE
#                           Ultimate-owned node to the scythe head (the shaft
#                           tip) and hides the plain steel blade while it is
#                           attached; null removes it and restores the blade
#                           (hidden again under a weapon look / scene, see
#                           WEAPON LOOKS). Shaft, hands, aim and swing are
#                           untouched; Scythe/Head stays a visible node, and
#                           a look with head_texels moves it onto the drawn
#                           blade root, so the overlay is always seen and is
#                           scaled once by set_ultimate_weapon_scale.
#   ULTIMATE DASH + MUTEX   Last Harvest: begin_ultimate_dash() moves the body
#                           in THIS physics step with move_and_slide (walls
#                           stop it), phasing through enemy BODIES. It only
#                           starts from MovePhase.NORMAL; while the motion
#                           lock is held a Sand Step request is refused BEFORE
#                           its cooldown starts, so the two never move the
#                           body in the same step or spend each other's charge.
#   ULTIMATE PROTECTION     owner-keyed immunity (grant/release by owner id;
#                           is_ultimate_protected() = any owner holds it).
#                           Last Harvest holds it for its WHOLE sequence. It
#                           is NOT Sand Step contact protection (no body
#                           phasing, no protection-ended signal, no glow) and
#                           never touches RunState hit immunity, so releasing
#                           one owner can never clear another protection.
#                           CombatController refuses every contact/hazard hit
#                           while it is held.
#   SHOT STYLE              Dragon Breath: an override of the ONE trigger
#                           report (it REPLACES the base/steady report, never
#                           layers a second shot) and the incendiary flag
#                           copied into the trigger's payload (pellet flame
#                           shells, bullet.gd). Cleared at the window's end.
const ULTIMATE_ACTION := &"ultimate"
const ULTIMATE_DASH_MARGIN := 0.05

# STATUS VISUALS
# The arena owns infection and hit immunity (RunState) and pushes them here
# once per frame with set_status_visuals(). The body material (and optional
# AnimatedSprite3D) then shows, in priority order:
#   1. the warm Sand Step glow while dash protection is active;
#   2. a sickly green pulse while infected, pulsing faster when time is short;
#   3. the pale Soul Harvest glow while that walk burst is active;
#   4. a subtle violet-pink RESONANCE tint while a Resonance Gland widens the
#      shard collection radius (set_resonance_visual, pushed by the run's
#      ResonanceGlandController on start/expiry/result only; it is finite
#      because the buff is, and it never hides the player);
#   5. no glow while healthy.
# Hit immunity is shown separately by blinking the body semi-transparent; the
# resonance tint keeps that alpha.
# The pulse/blink phase comes from the arena's run clock, so it freezes with
# the pause menu and the upgrade modal like everything else.
const INFECTION_COLOR := Color(0.35, 1.0, 0.3)
const SOUL_COLOR := Color(0.55, 0.85, 1.0)
const RESONANCE_COLOR := Color(0.85, 0.45, 1.0)
const RESONANCE_EMISSION := 0.5
const RESONANCE_MODULATE := Color(1.12, 0.92, 1.2)
const IMMUNITY_BLINK_HZ := 8.0
const IMMUNITY_TRANSPARENCY := 0.55

# MOVEMENT PHASE (a deliberately tiny state machine)
#   NORMAL   -> DASHING  request_dash() succeeded (Sand Step owned and ready)
#   DASHING  -> GRACE    dash distance used up (or its safety timer ran out)
#   GRACE    -> NORMAL   DASH_GRACE elapsed; emits contact_protection_ended
# Contact protection is simply "phase != NORMAL". Making the end of
# protection ONE explicit transition is the point: the arena's overlap
# re-check hangs off that edge, so a missed timer branch can no longer leave
# the player immune until they leave and re-enter a zombie. Combat
# enable/disable is NOT part of this machine: it is the arena's flow state
# (pause/upgrade/result) projected onto the player and is orthogonal to
# movement; the dash cooldown is an independent timer for the same reason.
enum MovePhase { NORMAL, DASHING, GRACE }

# BLESSINGS
# A temporary oasis blessing (BlessingState, owned by the OasisController)
# reaches the Player ONLY as plain multipliers pushed through
# set_blessing_modifiers(); Player never stores the blessing, never changes
# movement_speed or any definition resource (a damage blessing is forwarded
# to UpgradeState, which REBUILDS the weapon stats with it, see there):
#   blessing_move_multiplier         scales WALKING velocity only. The Sand
#                                    Step dash keeps its own distance, speed
#                                    and protection window untouched.
#   blessing_attack_rate_multiplier  get_attack_interval() divides the FINAL
#                                    weapon interval (after upgrades/caps)
#                                    by it, but never below the weapon's
#                                    existing interval floor and never above
#                                    the unblessed interval.
# Both are recomputed from the live stats on every use, so an expiring or
# replaced blessing simply returns them to 1.0: nothing is divided back and
# nothing can drift or stack across frames. They are clamped here as a final
# guard (MAX_BLESSING_*). The pump cue and Double Blast keep their timing
# rules: the pump is still scheduled inside the (now shorter) cooldown.
const MAX_BLESSING_MOVE_MULTIPLIER := 1.5
const MAX_BLESSING_ATTACK_RATE_MULTIPLIER := 1.5
# Total WALKING multiplier a temporary perk (Soul Harvest) may reach together
# with blessings and identity. It never lowers what those already give.
const MAX_WALK_MULTIPLIER := 1.5

@export var movement_speed: float = 8.0
var blessing_move_multiplier: float = 1.0
var blessing_attack_rate_multiplier: float = 1.0
# PERMANENT SKILL TREE BUILD (docs/ARCHITECTURE.md "Skill trees"). The Arena
# hands the run's FROZEN SkillTreeBuild over ONCE (apply_meta_build) before
# the first physics step. meta_walk_multiplier joins the walking composition
# exactly once (walk_multiplier_for: part of the base next to the blessing
# and the identity factor, under the existing cap rule); the Sand Step and
# Ultimate dashes keep their own distance and speed. The damage total goes to
# UpgradeState (rebuild path). A Player that never receives a build (tests,
# standalone actors) stays neutral; a second build is refused.
const MAX_META_WALK_MULTIPLIER := 1.5
const SkillTreeBuild := preload("res://scripts/progression/skill_trees/skill_tree_build.gd")
var meta_walk_multiplier: float = 1.0
var meta_build_applied := false
# Character base stats: true once apply_meta_build replaced movement_speed with the
# selected character's frozen base walking speed (diagnostics / tests).
var character_walk_speed_applied := false
# CARDLESS TRAITS (docs/ARCHITECTURE.md "Passives", Traits): apply_meta_build
# creates ONE PassiveTraitRuntime from the build's frozen trait set (null
# without a build: a neutral test actor). Its walking factor (unconditional +
# Momentum) is part of the walking base in walk_multiplier_for (exactly once);
# its weapon-damage factor (Glass Cannon + an active Last Stand, ADDED) is
# frozen into each trigger's payload (AttackPayload.trait_damage_mult) and
# read only by DIRECT weapon hits; Predator's elite-and-boss factor is frozen
# next to it (trait_elite_damage_mult) and chosen at contact by the actual
# target. Berserker's attack-rate factor divides the interval each attack
# starts (get_attack_interval). Iron Skin's armour reaches the RunState via
# SkillTreeBuild.run_armour(); its walking malus is part of the walking
# factor and of get_base_walk_speed(). Health comes from the run's RunState
# (bind_trait_health, read at the moment of use; never cached, never the
# profile). The momentum clock advances only in PLAYING walking steps.
# Recovery traits: the runtime holds Vampirism's kill counter (fed by the
# Arena's kill pipeline); Second Wind and Soul Collector live in the RunState
# (bind_recovery_traits); the HUD lines read both.
# Survival traits: _stamp_trait_payload reads every PLAYER-SIDE value once
# per trigger, incl. Lone Survivor's isolation (ONE bounded scan of the
# current `enemies` group, none without the trait), and freezes Executioner's
# wounded rules with the player-side sum; the TARGET-SIDE part (Predator's
# elite / boss rule, Executioner's health threshold) is decided at contact by
# AttackPayload.direct_hit_damage. Heavyweight is plain max_hp / walk_speed.
const PassiveTraitRuntime := preload("res://scripts/progression/passives/passive_trait_runtime.gd")
var trait_runtime: PassiveTraitRuntime = null
var _trait_health: Object = null

# Only this Player owns ranks and cooldowns. A new scene always resets them,
# while RunSession remembers just the character and Endless/Survival choice.
var character_id: int = 0
var character: CharacterDefinition
var weapon: WeaponDefinition
# Only the player has this small WORLD sweep. It never pushes the actor.
@onready var _clearance := get_node_or_null(^"BarrelClearance") as ShapeCast3D
const ShotKernel := preload("res://scripts/combat/projectile_kernel.gd")
var _barrel_ray: PhysicsRayQueryParameters3D
var _barrel_gap := 1.0
var upgrades: UpgradeState
# All gameplay randomness of this player (critical hits, Double Blast).
# Validation seeds it (combat_rng.seed = ...) for reproducible checks.
var combat_rng := RandomNumberGenerator.new()
var shot_cooldown: float = 0.0
var weapon_pivot: Node3D
var weapon_mesh: MeshInstance3D
var weapon_tween: Tween
var body_material: StandardMaterial3D

# The arena switches this off while an upgrade modal is being opened and
# permanently once the run has a result. It blocks new attacks and freezes
# the delayed follow-up cue below, so no sound or shot can belong to a run
# that has already ended. Scene reload creates a new Player set to true.
# WEAPON LOOKS: every disarm (pause, modal, travel, secured finale, result)
# returns the weapon art to its resting frame at once (presentation only).
var combat_enabled := true:
	set(value):
		combat_enabled = value
		if not value:
			_rest_weapon_look()
# Set only by the debug fixture overlay. GUI event consumption alone cannot
# stop Input.is_action_pressed polling, so pointer and typing gates are explicit.
var debug_pointer_blocked := false
var debug_typing := false

# Seconds until the weapon's delayed follow-up sound (shotgun pump), or a
# negative value when nothing is scheduled. It is counted down inside
# _physics_process, which Godot stops while the tree is paused, and it is
# destroyed with this node on Restart or Back to Title. That ties the cue to
# this live Player and run instead of to a global timer that could outlive it.
var follow_up_remaining: float = -1.0

# DOUBLE BLAST: at most ONE pending follow-up volley. It is a snapshot with
# is_follow_up = true, and only non-follow-up attacks may roll a new one, so
# a follow-up can never trigger itself. Like the pump cue it freezes with
# pause/upgrade selection and dies with this node.
var pending_volley: AttackPayload = null
var pending_volley_direction := Vector3.ZERO
var pending_volley_remaining: float = -1.0
var double_blast_count: int = 0

# WHIRLWIND: counts ordinary swings; the Nth swing is radial and resets it.
var swing_counter: int = 0
var _cut_facing := Vector3.ZERO
var _cut_left := 0.0
var whirlwind_count: int = 0

# HOT BARREL (see header): valid trigger pulls since the last hot salvo.
var hot_barrel_counter: int = 0
var hot_salvos: int = 0
# Valid projectile triggers in total (diagnostics for validation).
var projectile_triggers: int = 0

# SOUL HARVEST (see header).
var soul_kill_counter: int = 0
var soul_buff_remaining: float = 0.0
var soul_buff_multiplier: float = 1.0
var soul_procs: int = 0
var soul_kills_counted: int = 0

# ACTION IDS (see header): the last id handed out; 0 = none yet.
var action_serial: int = 0
var current_dash_id: int = 0
# STEADY HAND (see header).
var steady_charge: float = 0.0
var steady_ready := false
var steady_shots: int = 0
# false -> true readiness changes (each requests STEADY_READY once).
var steady_ready_transitions: int = 0
# BACKPEDAL (see header). backpedal_bonus is the bonus of the running burst.
var backpedal_remaining: float = 0.0
var backpedal_bonus: float = 0.0
var backpedal_lock_remaining: float = 0.0
var backpedal_procs: int = 0
# HARVEST SWING (see header).
var harvest_ready := false
var harvest_charges_stored: int = 0
var harvest_swings_empowered: int = 0
# This physics step's DESIRED ground movement (move input; zero while typing).
var _step_move_direction := Vector3.ZERO

# SAND STEP state. dash_cooldown_remaining counts from the START of a dash.
var move_phase: MovePhase = MovePhase.NORMAL
var dash_time_remaining: float = 0.0
var dash_protection_remaining: float = 0.0
var dash_cooldown_remaining: float = 0.0
var dash_direction := Vector3.ZERO
var dash_speed: float = 0.0
var dash_distance_left: float = 0.0
var dash_count: int = 0
# Last non-zero movement input, the final fallback direction for a dash.
var last_move_direction := Vector3.FORWARD
var _dash_action_available := false

# ULTIMATE HOOKS (see the constants above).
var _ultimate_action_available := false
var ultimate_attack_locked := false
var ultimate_melee_modifier: Dictionary = {}
var ultimate_motion_locked := false
var ultimate_dash_active := false
var ultimate_dash_direction := Vector3.ZERO
var ultimate_dash_speed: float = 0.0
var ultimate_dash_left: float = 0.0
var ultimate_dash_time: float = 0.0
var ultimate_shot_sound: StringName = &""
var ultimate_incendiary := false
# true only while a REGULAR trigger's salvo is spawned (_fire_trigger_volley):
# its trigger_fired notice follows in the same call. Never set for a follow-up.
var trigger_volley_open := false
var _ultimate_protection: Dictionary = {}
# Titan Scythe presentation overlay on the scythe head (see ULTIMATE HOOKS).
var _ultimate_weapon_overlay: Node3D = null
# Diagnostics (validation; gameplay never reads them).
var ultimate_shot_reports: int = 0
var ultimate_protection_grants: int = 0
var ultimate_protection_releases: int = 0
var ultimate_requests: int = 0
var ultimate_dashes: int = 0
var sand_steps_refused_by_lock: int = 0
var attacks_suppressed: int = 0
# The pitch of the latest attack's ONE report (Titan Scythe lowers it).
var last_report_pitch: float = 1.0

# Body collisions (see BODY COLLISIONS). The restore flag is set when contact
# protection ends and handled in the next movement step, inside physics.
var _body_release: BODY.OverlapRelease = BODY.OverlapRelease.new()
var _body_restore_pending := false
# Position after the last physics step (idle guard in _physics_process). INF
# forces the first step to resolve motion.
var _motion_anchor := Vector3.INF
# Diagnostics for validation (never read by gameplay).
var body_shoves_sent: int = 0
var body_restore_overlaps: int = 0

# Status pushed by the arena (see STATUS VISUALS). warning: 0 calm,
# 1 urgent, 2 critical. Read by validation as plain values.
var status_infected := false
var status_warning: int = 0
var status_immune := false
# Resonance Gland buff active (see STATUS VISUALS item 4).
var status_resonance := false
var _status_clock: float = 0.0
var body_mesh: MeshInstance3D
# Optional 2.5D sprite representation; driven by movement/aim facing and kept
# synchronized with the status visuals above.
var body_sprite: AnimatedSprite3D
var _last_facing := "down"
# ACTOR PRESENTATION (docs/ARCHITECTURE.md "Actor presentation"): the
# character's ActorAppearance (shared, read-only) and, when its visual_scene
# replaced the capsule / scene sprite, the runtime binding of that visual.
# Presentation only: shots, pellets, swings, collision and contact keep the
# actor-space values above. Diagnostics: appearance_problems (a rejected
# visual), weapon_appearance (the instanced weapon look, if any).
const ActorVisualBindingScript := preload("res://scripts/presentation/actors/actor_visual_binding.gd")
const ActorVisualAuditScript := preload("res://scripts/presentation/actors/actor_visual_audit.gd")
# Seconds a custom visual holds its attack animation after a trigger / swing.
const CUSTOM_ATTACK_SECONDS := 0.25
var appearance: ActorAppearance = null
var visual_binding: ActorVisualBindingScript = null
var appearance_problems := PackedStringArray()
var weapon_appearance: Node3D = null
# WEAPON LOOKS (see PRESENTATION). weapon_look_override: set it before the
# Player enters the tree, or call set_weapon_look_override() later; it is
# never written back to a shared resource. weapon_look: the resolved look of
# THIS instance (also the source of ultimate_accent()); weapon_look_view: the
# shown sprite (null = code-built model or a weapon scene).
const WeaponLookViewScript := preload("res://scripts/presentation/actors/weapon_look_view.gd")
const ShotgunArt := preload("res://scripts/presentation/actors/shotgun_art.gd")
const SidearmArt := preload("res://scripts/presentation/actors/sidearm_art.gd")
const GunslingerMotion := preload("res://scripts/presentation/actors/gunslinger_motion.gd")
const ReaperMotion := preload("res://scripts/presentation/actors/desert_reaper_motion.gd")
const ScytheArt := preload("res://scripts/presentation/actors/scythe_art.gd")
var _gun_motion: GunslingerMotion
var _reaper_motion: ReaperMotion
var _last_pointer := Vector2.ZERO
const ScytheTrailScript := preload("res://scripts/presentation/scythe_trail.gd")
var blade_trail: ScytheTrailScript
var weapon_look_override: WeaponLook = null
var weapon_look: WeaponLook = null
var weapon_look_view: WeaponLookViewScript = null
var _builtin_weapon_parts: Array[Node3D] = []
var _builtin_weapon_hidden := false
var _scythe_head_rest := Transform3D.IDENTITY

# Controller aim state (see CONTROLLER AIM AND INPUT). The stick
# direction belongs to this Player, so every new run starts without one.
var stick_aim_direction := Vector3.ZERO
var aim_indicator: MeshInstance3D
# Last aim direction used this physics step (validation reads it).
var current_aim_direction := Vector3.ZERO
# REAL GAMEPLAY INPUT (permanent economy, UltimateCombatActivity input
# window): incremented once per physics step in which, with combat enabled,
# the player moves (move input), changes the aim by more than
# ACTIVITY_AIM_DOT, presses dash or the Ultimate, or HOLDS the attack action
# (a held trigger is real play). Only a counter: nothing else reads input
# for it, and gameplay never depends on it.
var input_activity_steps: int = 0
var _activity_aim := Vector3.ZERO
const ACTIVITY_AIM_DOT := 0.9994
const AIM_INDICATOR_DISTANCE := 1.35
# Aim smoothing: response 1.0 turns at AIM_SMOOTH_MIN_RATE (rad/s-like
# exponential rate); response 0.0 snaps instantly.
const AIM_SMOOTH_MIN_RATE := 6.0
const AIM_SMOOTH_MAX_RATE := 40.0


func _ready() -> void:
	character_id = clampi(RunSession.selected_character, 0, CHARACTERS.count() - 1)
	character = CHARACTERS.get_definition(character_id)
	weapon = character.weapon
	# A fresh, empty rank table for this run (see UpgradeState).
	upgrades = UpgradeState.new(character)
	combat_rng.randomize()
	# Guard against a project without the action, which would otherwise spam
	# errors every physics step instead of simply disabling the key.
	_dash_action_available = InputMap.has_action(DASH_ACTION)
	_ultimate_action_available = InputMap.has_action(ULTIMATE_ACTION)
	# Duplicate material before tinting: selecting a character must not
	# recolor shared resources used by another scene or future instance.
	body_mesh = get_node_or_null("MeshInstance3D") as MeshInstance3D
	if body_mesh != null:
		body_material = StandardMaterial3D.new()
		body_material.albedo_color = character.body_color
		body_mesh.material_override = body_material
	# Generalized sprite selection: the shared
	# scene's sprite sheet is the Gunslinger's art, not a universal
	# replacement. CharacterDefinition.uses_sprite_art() decides per character
	# (see PRESENTATION); Jean-Luc's frames, import settings and the sprite/
	# shadow nodes stay untouched. Characters without art keep their distinct
	# body colour and their visible weapon (the Reaper's scythe included).
	var supplied_sprite := get_node_or_null("AnimatedSprite3D") as AnimatedSprite3D
	var uses_sprite := character.uses_sprite_art() and supplied_sprite != null
	var frames := character.effective_sprite_frames()
	if uses_sprite and frames != null:
		supplied_sprite.sprite_frames = frames
	if supplied_sprite != null:
		supplied_sprite.visible = uses_sprite
	body_sprite = supplied_sprite if uses_sprite else null
	var shadow := get_node_or_null("Shadow") as Sprite3D
	if shadow != null:
		PixelShadows.configure_sprite(shadow)
	if body_mesh != null:
		body_mesh.visible = not uses_sprite
	# ACTOR PRESENTATION: a custom visual scene replaces capsule and sprite.
	_bind_custom_visual(supplied_sprite, shadow)
	_build_weapon_model()
	if weapon.model_kind == WeaponDefinition.ModelKind.SCYTHE:
		blade_trail = ScytheTrailScript.new()
		blade_trail.name = "ScytheTrail"
		add_child(blade_trail)
		blade_trail.setup(weapon_mesh)
	_build_aim_indicator()
	# Solid enemy bodies block the player from the first frame.
	_refresh_body_collision()


func _build_weapon_model() -> void:
	# Rotate this pivot to aim, not the CharacterBody3D itself. The arena's
	# camera is a child of Player and must not orbit whenever the mouse moves.
	weapon_pivot = Node3D.new()
	weapon_pivot.name = "WeaponPivot"
	add_child(weapon_pivot)
	weapon_pivot.position = Vector3(0, 0.95, 0)
	# weapon_mesh is the SWING ORIGIN: an empty MeshInstance3D exactly at the
	# pivot (the hands). The visible model is its child, so a melee swing
	# rotates the whole weapon around the hands, and hiding weapon_mesh hides
	# every part of it (the merge check reads weapon_mesh.visible).
	weapon_mesh = MeshInstance3D.new()
	weapon_mesh.name = "WeaponModel"
	weapon_pivot.add_child(weapon_mesh)
	if weapon.model_kind == WeaponDefinition.ModelKind.SCYTHE:
		var scythe := _build_scythe()
		weapon_mesh.add_child(scythe)
		for path: NodePath in [^"Shaft", ^"Head/Collar", ^"Head/Blade"]:
			_builtin_weapon_parts.append(scythe.get_node(path) as Node3D)
		_scythe_head_rest = (scythe.get_node(^"Head") as Node3D).transform
	else:
		var block := MeshInstance3D.new()
		block.name = "Box"
		# The box dimensions and color are presentation data on the weapon.
		# Its local -Z axis is "forward" because look_at() points -Z at the
		# target.
		var shape := BoxMesh.new()
		shape.size = weapon.model_size
		var material := StandardMaterial3D.new()
		material.albedo_color = weapon.model_color
		shape.material = material
		block.mesh = shape
		block.position.z = -shape.size.z * 0.5 - 0.3
		weapon_mesh.add_child(block)
		_builtin_weapon_parts.append(block)
	_apply_weapon_appearance()
	_compose_weapon_presentation()


func _compose_weapon_presentation() -> void:
	# The visibility rules of WEAPON LOOKS (see PRESENTATION); idempotent, so
	# set_weapon_look_override() can call it again at runtime.
	_detach_weapon_look()
	weapon_look = weapon_look_override if weapon_look_override != null \
		else (appearance.weapon_look if appearance != null else null)
	if weapon_appearance == null and weapon_look != null:
		_attach_weapon_look()
	var replaced := weapon_appearance != null or weapon_look_view != null
	_set_builtin_weapon_visible(not replaced)
	# The legacy rule: sprite art that already draws a weapon hides the
	# code-built one so it does not clip through the 2.5D art. A replacement
	# stays visible (it is meant to be seen with a body sprite).
	var sprite_body := body_sprite != null or (visual_binding != null and visual_binding.is_sprite_visual())
	var hidden := sprite_body and character.hide_weapon_with_sprite and not replaced
	weapon_mesh.visible = not (hidden or (appearance != null and appearance.hide_weapon))


func _attach_weapon_look() -> void:
	var problems := weapon_look.problems()
	if not problems.is_empty():
		appearance_problems.append_array(problems)
		push_warning("Player: the %s weapon look was rejected (%s); the code-built weapon is kept."
			% [character.id, "; ".join(problems)])
		return
	var accent := GameProgress.cosmetic_tint(character.id, "weapon")
	var scythe_sheet := _reaper_motion != null and weapon_look_override == null
	if scythe_sheet or accent != Color.WHITE:
		weapon_look = weapon_look.duplicate()
		weapon_look.ultimate_accent = accent
	if scythe_sheet:
		var scythe := GameProgress.COSMETICS.equipped(GameProgress.get_profile(), character.id, "weapon")
		ScytheArt.apply(weapon_look, scythe.id if scythe != null else &"")
		# Each frame already contains its skin palette. Keep the accent for FX.
		accent = Color.WHITE
	if visual_binding != null and visual_binding.model != null:
		if visual_binding.model.has_method(&"set_outfit_tint"):
			visual_binding.model.call(&"set_outfit_tint", GameProgress.cosmetic_tint(character.id, "outfit"))
	var view := WeaponLookViewScript.new()
	view.setup(weapon_look, weapon_mesh, weapon_pivot, body_sprite)
	if visual_binding != null:
		if _gun_motion != null:
			var equipped := GameProgress.COSMETICS.equipped(GameProgress.get_profile(), character.id, "weapon")
			var skin_id: StringName = equipped.id if equipped != null else &""
			view.is_shotgun = _gun_motion.shotgun
			view.sidearm_index = ShotgunArt.index_of(skin_id) if view.is_shotgun else SidearmArt.index_of(skin_id)
			view.allow_sidearm = weapon_look_override == null
		view.bind_rig(visual_binding)
		view.grip_anchor = visual_binding.anchor_node(&"weapon")
	weapon_mesh.add_child(view)
	view.modulate = Color(accent, view.modulate.a)
	if view.held != null:
		view.held.modulate = accent
	weapon_look_view = view
	_place_scythe_head(weapon_look.head_reach())


func _detach_weapon_look() -> void:
	if weapon_look_view != null and is_instance_valid(weapon_look_view):
		weapon_mesh.position = Vector3.ZERO
		weapon_mesh.remove_child(weapon_look_view)
		weapon_look_view.queue_free()
	weapon_look_view = null
	_place_scythe_head(0.0)


func _place_scythe_head(reach: float) -> void:
	# The code-built head (the Titan overlay parent) sits on the shown art's
	# blade root while a look with head_texels is shown; 0 = its rest place.
	var scythe := weapon_mesh.get_node_or_null(^"Scythe") as Node3D
	var head := scythe.get_node_or_null(^"Head") as Node3D if scythe != null else null
	if head == null:
		return
	head.transform = _scythe_head_rest
	if reach > 0.0:
		var target := Vector3(weapon_look.anchor.x, weapon_look.anchor.y, weapon_look.anchor.z - reach)
		head.position = scythe.transform.affine_inverse() * target


func _set_builtin_weapon_visible(shown: bool) -> void:
	# Only the code-built MESHES; their structural parents stay visible. The
	# plain blade stays hidden while a Titan overlay replaces it.
	_builtin_weapon_hidden = not shown
	for part in _builtin_weapon_parts:
		if is_instance_valid(part):
			part.visible = shown
	if has_ultimate_weapon_overlay():
		var blade := weapon_mesh.get_node_or_null(^"Scythe/Head/Blade") as Node3D
		if blade != null:
			blade.visible = false


func set_weapon_look_override(look: WeaponLook) -> void:
	# Per-instance look (QA tinted placeholders, tests); null returns to the
	# appearance's look. Shared resources are never written.
	weapon_look_override = look
	if weapon_mesh != null:
		_compose_weapon_presentation()


func ultimate_accent(ultimate_id: StringName) -> Color:
	# The cosmetic tint of `ultimate_id`'s player-owned art (WHITE = shipped
	# palette). Read by UltimateEffect.begin; presentation only.
	return weapon_look.accent_for(ultimate_id) if weapon_look != null else Color.WHITE


func _present_weapon_attack() -> void:
	if is_instance_valid(weapon_look_view):
		weapon_look_view.play_attack()


# The FX draw pass may follow the current frame of an animated barrel.
# Do not redirect projectile spawns, LOS checks or delayed volleys here.
func visual_muzzle(direction: Vector3, fallback: Vector3) -> Vector3:
	if is_instance_valid(weapon_look_view) and weapon_look_view.is_visible_in_tree():
		return weapon_look_view.muzzle_point(direction, fallback)
	return fallback


func _rest_weapon_look() -> void:
	if _gun_motion != null:
		_gun_motion.holster()
	if _reaper_motion != null:
		_reaper_motion.holster()
	if blade_trail != null:
		blade_trail.clear()
		if weapon_tween != null and weapon_tween.is_valid():
			weapon_tween.kill()
		weapon_mesh.rotation = Vector3.ZERO
		if is_instance_valid(weapon_look_view):
			weapon_look_view.reset_guard()
	if is_instance_valid(weapon_look_view) and not weapon_look_view.is_resting():
		weapon_look_view.rest()


func _bind_custom_visual(supplied_sprite: AnimatedSprite3D, shadow: Sprite3D) -> void:
	# A valid custom visual scene replaces the capsule and the scene sprite; a
	# rejected one (physics / gameplay nodes, foreign scripts) keeps the
	# compatible look and reports why. Called once from _ready.
	appearance = character.appearance
	if not character.uses_custom_visual():
		return
	var binding := ActorVisualBindingScript.new()
	if not binding.bind(self, appearance):
		appearance_problems = binding.problems
		push_warning("Player: the %s appearance visual was rejected (%s); the built-in look is kept."
			% [character.id, "; ".join(binding.problems)])
		return
	visual_binding = binding
	_gun_motion = binding.model as GunslingerMotion
	_reaper_motion = binding.model as ReaperMotion
	if _gun_motion != null or _reaper_motion != null:
		var outfit := GameProgress.COSMETICS.equipped(GameProgress.get_profile(), character.id, "outfit")
		var outfit_id: StringName = outfit.id if outfit != null else &""
		if _reaper_motion != null:
			_reaper_motion.set_outfit(outfit_id)
		else:
			_gun_motion.set_outfit(outfit_id)
		_last_pointer = get_viewport().get_mouse_position()
	if body_mesh != null:
		body_mesh.visible = false
	if supplied_sprite != null:
		supplied_sprite.visible = false
	body_sprite = null
	if shadow != null and not appearance.shadow_visible:
		shadow.visible = false


func _apply_weapon_appearance() -> void:
	# Optional weapon scene (ActorAppearance weapon group; it wins over a
	# weapon look). It is a child of the weapon swing node, so it turns with
	# the real aim and swing; _compose_weapon_presentation hides the code-built
	# meshes. Never an origin: shots and swings read actor space.
	if appearance == null or appearance.weapon_scene == null:
		return
	var instance: Node = null
	if appearance.weapon_scene.can_instantiate():
		instance = appearance.weapon_scene.instantiate()
	var report := ActorVisualAuditScript.audit_instance(instance)
	if instance is Node3D and (report["errors"] as PackedStringArray).is_empty():
		weapon_appearance = instance as Node3D
		weapon_appearance.name = "WeaponAppearance"
		weapon_mesh.add_child(weapon_appearance)
	else:
		appearance_problems.append_array(report["errors"] as PackedStringArray)
		push_warning("Player: the %s weapon appearance was rejected (%s); the code-built weapon is kept."
			% [character.id, "; ".join(report["errors"] as PackedStringArray)])
		if instance != null:
			instance.free()


func _update_custom_visual(delta: float, move_dir: Vector3, aim_dir: Vector3) -> void:
	# Facing, directional sprites and idle / move of a custom visual (the
	# legacy sprite rule: the aim while firing, else the movement).
	if visual_binding == null:
		return
	var firing := combat_enabled and not _pointer_blocked() and not debug_typing \
		and GameInput.gameplay_pressed(&"shoot") and aim_dir != Vector3.ZERO
	var rigged := visual_binding.model.has_method(&"set_rig_motion")
	var facing_vec := aim_dir if (firing or rigged) and not aim_dir.is_zero_approx() else move_dir
	if facing_vec.length_squared() > 0.001:
		visual_binding.set_direction(facing_vec)
		if appearance.face_movement and not visual_binding.is_sprite_visual():
			visual_binding.root.rotation.y = atan2(-facing_vec.x, -facing_vec.z)
	visual_binding.update_locomotion(velocity, delta, false, facing_vec)
	if _gun_motion != null or _reaper_motion != null:
		# Anticipate a strike on explicit aim input. A stationary mouse ray or
		# a remembered stick direction alone should never keep the gun drawn.
		var pointer := get_viewport().get_mouse_position()
		var aiming := GameInput.get_aim_vector().length_squared() > 0.0001 if GameInput.is_stick_aim() else pointer != _last_pointer
		_last_pointer = pointer
		aiming = combat_enabled and not _pointer_blocked() and not debug_typing and aiming
		var pace := Vector3(velocity.x, 0.0, velocity.z) / maxf(movement_speed, 0.01)
		var action := visual_binding.requested_state() if combat_enabled else &"idle"
		if _reaper_motion != null:
			_reaper_motion.advance_motion(delta, pace, aim_dir, aiming or firing or weapon_mesh.scale.x > 1.01, action)
		else:
			_gun_motion.advance_motion(delta, pace, aim_dir, aiming or firing, action)
	if rigged:
		var state := visual_binding.requested_state()
		var travel := Vector3.ZERO if state in [&"idle", &"death"] else move_dir
		visual_binding.model.call(&"set_rig_motion", travel, aim_dir)
		if aim_dir.length_squared() > 0.001:
			visual_binding.set_direction(aim_dir)


func _present_custom_attack() -> void:
	if visual_binding != null:
		visual_binding.pulse_action(&"attack", CUSTOM_ATTACK_SECONDS)


func get_visual_anchor_position(anchor: StringName) -> Vector3:
	# A COSMETIC anchor (weapon / effect / overhead) for effects: the custom
	# visual's anchor node, else the appearance's actor-space fallback height.
	# Never an attack origin.
	var node: Node3D = null
	if visual_binding != null:
		node = visual_binding.anchor_node(anchor)
	if node != null and node.is_inside_tree():
		return node.global_position
	var height := appearance.fallback_height(anchor) if appearance != null else 0.9
	return global_position + Vector3.UP * height


func _build_scythe() -> Node3D:
	# A clearly identifiable, original code-built scythe (no art assets):
	#   shaft   a long dark-wood cylinder along local -Z (the aim direction),
	#           held near its end so most of it extends forward
	#   collar  a small metal band where the blade meets the shaft
	#   blade   a flat curved steel crescent at the far end, perpendicular to
	#           the shaft and sweeping back towards the holder, readable from
	#           the tilted top-down camera
	# The returned node "Scythe" carries the shaft's transform; the shaft
	# mesh is its child "Shaft" and "Head" holds collar and blade, so a weapon
	# look can hide the meshes while Scythe/Head stays a visible parent (the
	# Titan overlay). The swing rotates the whole scythe around the pivot.
	var length := maxf(0.6, weapon.model_size.z)
	var radius := clampf(weapon.model_size.x * 0.5, 0.015, 0.08)
	var shaft := Node3D.new()
	shaft.name = "Scythe"
	var shaft_mesh := MeshInstance3D.new()
	shaft_mesh.name = "Shaft"
	shaft.add_child(shaft_mesh)
	var tube := CylinderMesh.new()
	tube.top_radius = radius
	tube.bottom_radius = radius * 1.15
	tube.height = length
	var wood := StandardMaterial3D.new()
	wood.albedo_color = weapon.model_color
	wood.roughness = 0.8
	tube.material = wood
	shaft_mesh.mesh = tube
	# CylinderMesh is vertical: lay it along -Z; the grip end sits 0.25 m
	# behind the pivot, the head end at -(length - 0.25).
	shaft.rotation_degrees = Vector3(-90.0, 0.0, 0.0)
	shaft.position = Vector3(0.0, 0.0, -length * 0.5 + 0.25)
	# Children are placed in shaft-local space; undo the shaft rotation once.
	var head := Node3D.new()
	head.name = "Head"
	head.rotation_degrees = Vector3(90.0, 0.0, 0.0)
	head.position = Vector3(0.0, length * 0.5, 0.0)
	shaft.add_child(head)
	var steel := StandardMaterial3D.new()
	steel.albedo_color = Color(0.86, 0.88, 0.9)
	steel.metallic = 0.6
	steel.roughness = 0.3
	steel.emission_enabled = true
	steel.emission = Color(0.35, 0.36, 0.38)
	steel.cull_mode = BaseMaterial3D.CULL_DISABLED
	var collar := MeshInstance3D.new()
	collar.name = "Collar"
	var band := BoxMesh.new()
	band.size = Vector3(radius * 3.2, radius * 3.2, 0.12)
	band.material = steel
	collar.mesh = band
	head.add_child(collar)
	var blade := MeshInstance3D.new()
	blade.name = "Blade"
	blade.mesh = _scythe_blade_mesh(steel)
	head.add_child(blade)
	return shaft


static func _scythe_blade_mesh(material: Material) -> ArrayMesh:
	# Flat crescent in the head's local XZ plane: it leaves the shaft tip
	# sideways (+X) and curves back towards the holder (+Z), thick at the
	# root and tapering to a point. Two arcs (outer edge, inner edge).
	var outer := PackedVector3Array()
	var inner := PackedVector3Array()
	var segments := 14
	for index in range(segments + 1):
		var t := float(index) / float(segments)
		var angle := lerpf(-0.15, 1.45, t)
		var outer_radius := 0.95
		var width := lerpf(0.26, 0.0, t)
		var center := Vector3(0.0, 0.0, 0.62)
		outer.append(center + Vector3(sin(angle) * outer_radius, 0.0, -cos(angle) * outer_radius))
		inner.append(center + Vector3(sin(angle) * (outer_radius - width), 0.0, -cos(angle) * (outer_radius - width)))
	var vertices := PackedVector3Array()
	for index in range(segments):
		vertices.append_array(PackedVector3Array([outer[index], outer[index + 1], inner[index],
			inner[index], outer[index + 1], inner[index + 1]]))
	var normals := PackedVector3Array()
	normals.resize(vertices.size())
	normals.fill(Vector3.UP)
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_NORMAL] = normals
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	mesh.surface_set_material(0, material)
	return mesh


func _build_aim_indicator() -> void:
	# A small flat arrow on the ground that shows the STICK aim direction
	# (mouse players already see the crosshair). Cosmetic only, no physics.
	aim_indicator = MeshInstance3D.new()
	aim_indicator.name = "AimIndicator"
	var geometry := ImmediateMesh.new()
	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	material.cull_mode = BaseMaterial3D.CULL_DISABLED
	material.albedo_color = Color(1.0, 0.88, 0.55, 0.75)
	geometry.surface_begin(Mesh.PRIMITIVE_TRIANGLES, material)
	for vertex in [Vector3(0.0, 0.0, -0.35), Vector3(0.22, 0.0, 0.1), Vector3(-0.22, 0.0, 0.1)]:
		geometry.surface_add_vertex(vertex)
	geometry.surface_end()
	aim_indicator.mesh = geometry
	aim_indicator.visible = false
	add_child(aim_indicator)
	aim_indicator.position = Vector3(0.0, 0.08, 0.0)


func _physics_process(delta: float) -> void:
	# Input.get_vector() normalizes diagonal input. Map its Y axis to world
	# Z because the arena is horizontal on X/Z, with world Y reserved for height.
	# GameInput applies the radial stick deadzone; keys
	# still report full strength, so keyboard movement is unchanged.
	var input_direction: Vector2 = GameInput.get_move_vector()
	if debug_typing:
		input_direction = Vector2.ZERO
	var move_direction := Vector3(input_direction.x, 0.0, input_direction.y)
	if move_direction.length_squared() > 0.0001:
		last_move_direction = move_direction.normalized()
	_step_move_direction = move_direction

	# Aim even between attacks. A direction of zero means the mouse ray
	# has no useful intersection, so skip aiming/firing safely in that case.
	# The stick aims instead when it was the last aiming input.
	var direction := _compute_aim_direction(delta)
	current_aim_direction = direction
	_update_aim_indicator(direction)
	_note_input_activity(move_direction, direction)

	# Dash timers run before movement so a dash started this step moves now.
	# A new dash needs combat enabled: no dashing out of a result screen or
	# during the frame in which an upgrade modal is being opened.
	_update_dash_timers(delta)
	if combat_enabled and not debug_typing and not _pointer_blocked() and _dash_action_available \
			and GameInput.gameplay_just_pressed(DASH_ACTION):
		request_dash(choose_dash_direction(move_direction, direction))
	# The dedicated Ultimate action (see ULTIMATE HOOKS): only a request; the
	# run's UltimateController validates flow, loadout, charge and mutex. It
	# is read before movement, so an accepted cutting dash moves this step.
	if combat_enabled and not debug_typing and _ultimate_action_available \
			and GameInput.gameplay_just_pressed(ULTIMATE_ACTION):
		ultimate_requests += 1
		ultimate_requested.emit()
	# After the phase is final for this step: phase through bodies while
	# protected, restore blocking (with overlap release) when it ended.
	_update_body_collision(delta)

	# Blood Path watches every step that STARTS dashing (the last one may
	# switch to GRACE below, before its final move_and_slide).
	var dashing_step := move_phase == MovePhase.DASHING
	# An Ultimate cutting dash step (never a Sand Step: the mutex forbids both).
	var ultimate_step := ultimate_dash_active and move_phase == MovePhase.NORMAL
	# CARDLESS TRAITS (Momentum): only the walking branch below may count.
	var walking_step := false
	if move_phase == MovePhase.DASHING:
		# Move by the remaining distance at most, so the dash covers exactly
		# dash_distance regardless of how physics steps divide its duration.
		var step_speed := minf(dash_speed, dash_distance_left / maxf(delta, 0.0001))
		dash_distance_left = maxf(0.0, dash_distance_left - step_speed * delta)
		velocity.x = dash_direction.x * step_speed
		velocity.z = dash_direction.z * step_speed
		if dash_distance_left <= 0.0001:
			_end_dash()
	elif ultimate_step:
		# Same distance rule as Sand Step: exactly the requested length.
		var cut_speed := minf(ultimate_dash_speed, ultimate_dash_left / maxf(delta, 0.0001))
		ultimate_dash_left = maxf(0.0, ultimate_dash_left - cut_speed * delta)
		ultimate_dash_time = maxf(0.0, ultimate_dash_time - delta)
		velocity.x = ultimate_dash_direction.x * cut_speed
		velocity.z = ultimate_dash_direction.z * cut_speed
	else:
		# Backpedal ends at once when this step does not back away.
		_refresh_backpedal(move_direction, direction)
		# Walking only: a blessing never touches the dash branch above.
		var walk_speed := get_walk_speed()
		velocity.x = input_direction.x * walk_speed
		velocity.z = input_direction.y * walk_speed
		walking_step = true
	var intended := Vector3(velocity.x, 0.0, velocity.z)
	if not is_on_floor():
		velocity += get_gravity() * delta
	# A stationary grounded character is an obstacle, not a passive object
	# carried by tiny neighbour recovery corrections. Keep aim/actions/timers
	# running, but do not ask the motion solver to depenetrate an idle body.
	# Falling, every intentional walking/dash movement and the first step
	# after anything else moved us (travel, discovery or debug placement:
	# is_on_floor() would be stale there) still resolve fully.
	var moved_externally := global_position.distance_squared_to(_motion_anchor) > 0.000001
	var step_start := global_position
	if velocity.length_squared() > 0.000001 or not is_on_floor() or moved_externally:
		move_and_slide()
		_shove_enemy_bodies(intended)
	_motion_anchor = global_position
	# CARDLESS TRAITS (Momentum): one observation per PLAYING step. Real walking
	# = the walking branch with input whose body advanced along it inside THIS
	# step's move_and_slide (a jump before step_start, a dash, an Ultimate dash
	# or a wall push never counts and resets the clock). Frozen (no call) while
	# combat is disabled: pause, choices, travel, SECURED, RESULT.
	if trait_runtime != null and combat_enabled and trait_runtime.has_momentum():
		trait_runtime.observe_motion(delta, not debug_typing
			and PassiveTraitRuntime.is_voluntary_step(walking_step, intended, global_position - step_start, delta))
	if dashing_step and current_dash_id > 0:
		# The ACTUAL movement of this dash step (walls already applied).
		dash_step.emit(current_dash_id, step_start, global_position)
	if ultimate_step:
		# Ultimate cutting dash: its own signal (never dash_step, so Blood Path
		# and Sand Step procs never see it).
		ultimate_dash_step.emit(step_start, global_position)
		if ultimate_dash_left <= 0.0001 or ultimate_dash_time <= 0.0:
			_end_ultimate_dash()
	# Keep the torso and blade on the resolved arc while feet and live input
	# remain independent. A new accepted strike can immediately take over.
	_cut_left = maxf(0.0, _cut_left - delta)
	# The arena camera moves with the player. Keep the same screen pixel
	# under the sights after a dash, shove or collision response.
	if _gun_motion != null and global_position != step_start and _gun_motion.cursor_target.is_finite():
		direction = _get_aim_direction(get_viewport().get_mouse_position())
		current_aim_direction = direction
	var shown_aim := _cut_facing if _cut_left > 0.0 else direction
	_update_sprite_animation(move_direction, shown_aim)
	_update_custom_visual(delta, move_direction, shown_aim)

	if shown_aim != Vector3.ZERO:
		weapon_pivot.look_at(weapon_pivot.global_position + shown_aim, Vector3.UP)
	if combat_enabled and weapon.muzzle_forward > 0.0:
		_update_clearance(-weapon_pivot.global_basis.z, delta)
	if not combat_enabled:
		return
	_update_soul_harvest(delta)
	_update_backpedal_timers(delta)
	_update_steady_hand(delta, move_direction)
	_update_follow_up(delta)
	_update_pending_volley(delta)
	shot_cooldown = maxf(0.0, shot_cooldown - delta)
	if not _pointer_blocked() and not debug_typing and GameInput.gameplay_pressed(&"shoot") \
			and shot_cooldown <= 0.0 and direction != Vector3.ZERO:
		if ultimate_attack_locked:
			# Sun Lance runs: the barrage replaces the trigger (no extra shot).
			attacks_suppressed += 1
		else:
			_perform_attack(direction)


func _note_input_activity(move_direction: Vector3, aim: Vector3) -> void:
	# See REAL GAMEPLAY INPUT. Reads only the actions this step already uses.
	if not combat_enabled or debug_typing:
		return
	var active := move_direction.length_squared() > 0.0001
	if not active and aim != Vector3.ZERO and _activity_aim != Vector3.ZERO:
		# The first aim of a run is only a reference, not an input.
		active = _activity_aim.dot(aim) < ACTIVITY_AIM_DOT
	if not active:
		active = GameInput.gameplay_pressed(&"shoot") or GameInput.gameplay_just_pressed(DASH_ACTION) \
			or GameInput.gameplay_just_pressed(ULTIMATE_ACTION)
	if aim != Vector3.ZERO:
		_activity_aim = aim
	if active:
		input_activity_steps += 1


func _pointer_blocked() -> bool:
	# The debug fixture blocks MOUSE attacks over its panel/top bar. A stick
	# aim does not point at the panel, so it is not blocked by the pointer.
	return debug_pointer_blocked and not GameInput.is_stick_aim()


func _compute_aim_direction(delta: float) -> Vector3:
	# See CONTROLLER AIM AND INPUT in the header.
	if not GameInput.is_stick_aim():
		return _get_aim_direction(get_viewport().get_mouse_position())
	if _gun_motion != null:
		_gun_motion.cursor_target = Vector3.INF
	var stick: Vector2 = GameInput.get_aim_vector()
	if stick.length_squared() > 0.0001:
		var target := screen_to_world_direction(stick)
		if target != Vector3.ZERO:
			stick_aim_direction = _smooth_aim(stick_aim_direction, target, delta)
	if stick_aim_direction != Vector3.ZERO:
		return stick_aim_direction
	# No stick input yet: attack where the player last moved.
	return last_move_direction.normalized() if last_move_direction.length_squared() > 0.0001 else Vector3.FORWARD


func screen_to_world_direction(screen: Vector2) -> Vector3:
	# Camera-space mapping onto the horizontal plane: the camera's right axis
	# and its up axis projected onto XZ. For the tilted top-down camera
	# "stick up" therefore points away from the camera on screen. y is
	# screen-down, as Godot reports joystick axes.
	var camera := get_viewport().get_camera_3d()
	var right := Vector3.RIGHT
	var up := Vector3.FORWARD
	if camera != null:
		right = camera.global_basis.x
		right.y = 0.0
		up = camera.global_basis.y
		up.y = 0.0
		if up.length_squared() < 0.0001:
			up = -camera.global_basis.z
			up.y = 0.0
		if right.length_squared() < 0.0001 or up.length_squared() < 0.0001:
			right = Vector3.RIGHT
			up = Vector3.FORWARD
	# Invert the orthographic projection. Normalizing the camera's flattened
	# up axis alone would pull every diagonal towards the horizontal.
	var vertical := up.normalized()
	if camera != null:
		vertical /= maxf(absf(camera.global_basis.y.dot(vertical)), 0.001)
	var world := right.normalized() * screen.x + vertical * -screen.y
	world.y = 0.0
	return world.normalized() if world.length_squared() > 0.0001 else Vector3.ZERO


func _smooth_aim(current: Vector3, target: Vector3, delta: float) -> Vector3:
	var response: float = clampf(GameInput.settings.aim_response, 0.0, 1.0)
	if current == Vector3.ZERO or response <= 0.0 or delta <= 0.0:
		return target
	# Exponential approach of the ANGLE (stays on the XZ plane; never flips
	# through a vertical axis like a 3D slerp of opposite vectors could).
	var rate := lerpf(AIM_SMOOTH_MAX_RATE, AIM_SMOOTH_MIN_RATE, response)
	var weight := 1.0 - exp(-rate * delta)
	var from_angle := atan2(current.x, current.z)
	var to_angle := atan2(target.x, target.z)
	var angle := lerp_angle(from_angle, to_angle, weight)
	return Vector3(sin(angle), 0.0, cos(angle))


func _update_aim_indicator(direction: Vector3) -> void:
	if aim_indicator == null:
		return
	var show_arrow: bool = combat_enabled and direction != Vector3.ZERO and GameInput.is_stick_aim()
	aim_indicator.visible = show_arrow
	if show_arrow:
		aim_indicator.position = direction * AIM_INDICATOR_DISTANCE + Vector3(0.0, 0.08, 0.0)
		aim_indicator.basis = Basis.looking_at(direction, Vector3.UP)


func _update_follow_up(delta: float) -> void:
	# Fire the pending mechanical cue once when its countdown crosses zero.
	if follow_up_remaining < 0.0:
		return
	follow_up_remaining -= delta
	if follow_up_remaining <= 0.0:
		follow_up_remaining = -1.0
		GameAudio.play_sfx(weapon.follow_up_sound)


func _update_clearance(aim: Vector3, delta: float) -> void:
	if _clearance == null or not is_instance_valid(weapon_look_view):
		return
	# Reuse one small world-only probe. NPCs must never make the pose jitter.
	_clearance.target_position = _clearance.global_basis.inverse() * aim * weapon.muzzle_forward
	_clearance.force_shapecast_update()
	var safe := _clearance.get_closest_collision_safe_fraction() if _clearance.is_colliding() else 1.0
	# Tuck immediately on approach, ease out on retreat. No stale physics on a shot.
	_barrel_gap = minf(safe, move_toward(_barrel_gap, 1.0, delta * weapon_look_view.look.raise_speed))
	weapon_look_view.wall_fold = 1.0 - _barrel_gap


func projectile_muzzle(eye: Vector3, aim: Vector3) -> Vector3:
	# A fresh ray for each volley, including delayed shots with their own heading.
	# The first close target or wall must remain in front of every pellet.
	if weapon.muzzle_forward <= 0.0 or not is_inside_tree() or aim.is_zero_approx():
		return eye
	if _barrel_ray == null:
		_barrel_ray = ShotKernel.make_ray(1 | 4) # WORLD and ENEMY_HIT, as on Bullet.
	_barrel_ray.from = eye
	_barrel_ray.to = eye + aim.normalized() * weapon.muzzle_forward
	if not get_world_3d().direct_space_state.intersect_ray(_barrel_ray).is_empty():
		return eye
	return _barrel_ray.to


func _update_pending_volley(delta: float) -> void:
	# Release the Double Blast follow-up once its short delay has passed.
	# It leaves from the player's CURRENT position (the player may have moved
	# a little) in the direction snapshotted at the trigger.
	if pending_volley == null:
		return
	pending_volley_remaining -= delta
	if pending_volley_remaining > 0.0:
		return
	var volley := pending_volley
	pending_volley = null
	pending_volley_remaining = -1.0
	double_blast_count += 1
	volley.shooter_eye = global_position + Vector3.UP * 0.9
	if _gun_motion != null and _gun_motion.shotgun:
		_gun_motion.snap_shot(pending_volley_direction)
	var volley_origin := projectile_muzzle(volley.shooter_eye, pending_volley_direction)
	_fire_volley(volley_origin, pending_volley_direction, volley)
	# Presentation-only notice of THIS real volley (see follow_up_fired).
	follow_up_fired.emit(volley_origin, pending_volley_direction, volley)
	# One sound for the whole follow-up volley, never one per pellet.
	GameAudio.play_sfx(weapon.double_blast_sound)


func _perform_attack(direction: Vector3) -> void:
	# This method resolves one attack request, not the held-input cadence.
	# Snapshot current stats into a payload, so an upgrade cannot change
	# a projectile already in flight or an attack already being resolved.
	var stats := upgrades.get_stats()
	var origin := global_position + Vector3.UP * 0.9
	# ACTOR PRESENTATION: the custom visual's attack animation (presentation
	# only; the origin above stays the actor-space shot height).
	_present_custom_attack()
	if _gun_motion != null:
		_gun_motion.snap_shot(direction)
	# WEAPON LOOKS: one attack animation per real trigger / swing (never per
	# pellet, never for a Double Blast follow-up); a retrigger restarts it.
	_present_weapon_attack()
	var payload := AttackPayload.from_stats(stats)
	# One unique id per trigger/swing (see ACTION IDS).
	payload.attack_id = _next_action_id()
	# PROVENANCE (combat targeting): the stable key of THIS weapon resource, frozen
	# into the snapshot at the trigger (metadata only; never a display name,
	# never re-read from the player later).
	payload.weapon_key = HitProvenance.weapon_key_for(weapon)
	# CARDLESS TRAITS: the live trait weapon-damage factor (Glass Cannon, an
	# active Last Stand; added, clamped once) frozen into THIS trigger. Only its
	# direct PROJECTILE / MELEE hits read it (never bleed, Heavy Impact, the
	# reference volley of skills and Ultimates, or a Titan ULTIMATE share).
	# Lone Survivor's isolation is part of that sum: ONE scan of the current
	# enemies per trigger (none without the trait), shared by every factor below.
	_stamp_trait_payload(payload)
	var sound := weapon.attack_sound
	# The ONE base report's pitch (see CHARACTER SKILL AUDIO).
	var sound_pitch := 1.0
	match weapon.attack_style:
		WeaponDefinition.AttackStyle.MELEE_ARC:
			# Harvest Swing: a stored charge is consumed by THIS swing, hit or
			# miss (see HARVEST SWING).
			var harvest_consumed := false
			if harvest_ready and stats.harvest_swing_bonus > 0.0:
				harvest_ready = false
				harvest_swings_empowered += 1
				payload.harvest_bonus = stats.harvest_swing_bonus
				harvest_consumed = true
			if stats.whirlwind_every > 0:
				# Count swings; the Nth one is radial and counts as ONE attack
				# (one sound, one hit per enemy, one cooldown).
				swing_counter += 1
				if swing_counter >= stats.whirlwind_every:
					swing_counter = 0
					payload.is_whirlwind = true
					whirlwind_count += 1
					if weapon.whirlwind_sound != &"":
						sound = weapon.whirlwind_sound
			if harvest_consumed:
				# The heavy swing REPLACES the base swing sound (one sound).
				sound = SkillAudio.HARVEST_SWING
			# Titan Scythe: a compositional modifier copied into THIS swing's
			# snapshot only (see ULTIMATE HOOKS); removing it restores the
			# next swing exactly.
			if not ultimate_melee_modifier.is_empty():
				_apply_titan_modifier(payload)
				# Titan Scythe audio only: the swing's ONE report plays deeper while
				# the Titan modifier is set (never a second cue).
				sound_pitch = clampf(float(ultimate_melee_modifier.get("swing_pitch", 1.0)), 0.5, 1.0)
			# Reaper pixel style: frozen into THIS swing's snapshot
			# from the weapon resource itself; never read by damage or procs.
			payload.shot_style = ReaperArt.style_for_weapon(weapon)
			melee_requested.emit(origin, direction, payload, _roll_critical(payload))
			_cut_facing = direction
			if not direction.is_zero_approx():
				weapon_pivot.look_at(weapon_pivot.global_position + direction, Vector3.UP)
			_animate_swing(payload)
		_:
			projectile_triggers += 1
			# Dragon Breath (SHOT STYLE): flame shells for every pellet of THIS
			# trigger, its boosted copy and its Double Blast follow-up.
			payload.incendiary = ultimate_incendiary
			# Pixel style (Gunslinger or Scattergunner): frozen into THIS
			# trigger's snapshot (and its boosted / follow-up copies) from the
			# weapon resource itself; presentation only.
			var shot_style := GunslingerArt.style_for_weapon(weapon)
			if shot_style == &"":
				shot_style = ScatterArt.style_for_weapon(weapon)
			payload.shot_style = shot_style
			# Heavy Impact: ONE budget per original trigger, shared by every
			# pellet, Pierce hit and the Double Blast follow-up below. Its
			# presentation provenance is frozen here (never re-derived later).
			if stats.impact_damage > 0.0:
				payload.impact = ImpactContext.new(stats.impact_damage,
					ScatterArt.STYLE_ID if ScatterArt.owns(payload) else &"")
			# Hot Barrel: count this valid trigger pull (see HOT BARREL).
			var salvo := payload
			var hot := false
			if stats.hot_barrel_every > 0:
				hot_barrel_counter += 1
				if hot_barrel_counter >= stats.hot_barrel_every:
					hot_barrel_counter = 0
					hot_salvos += 1
					hot = true
					# A heavier report: the same one shot sound, lower pitch
					# (played once below with the trigger's ONE report).
					sound_pitch = SkillAudio.HOT_SHOT_PITCH
			# Steady Hand: a ready charge empowers THIS trigger (see STEADY
			# HAND); with Hot Barrel both surcharges are added once.
			var steady := 0.0
			if steady_ready and stats.steady_hand_bonus > 0.0:
				steady = stats.steady_hand_bonus
				steady_ready = false
				steady_charge = 0.0
				steady_shots += 1
				# The stronger report REPLACES the base report (hot keeps its
				# pitch): one gunshot, never two (see CHARACTER SKILL AUDIO).
				sound = SkillAudio.STEADY_SHOT
			elif hot and GunslingerArt.owns(payload):
				# An owned hot trigger: its own hot report REPLACES gun_shot
				# (same gun group, one voice); no extra layer, no pitch shift.
				sound = GunslingerArt.HOT_REPORT
				sound_pitch = 1.0
			if hot or steady > 0.0:
				salvo = payload.make_boosted(stats, hot, steady)
			# Shrapnel Charge: the regular trigger's selected pellets share
			# one budget; the Double Blast follow-up below never gets one.
			if stats.shrapnel_count > 0 and stats.shrapnel_fraction > 0.0:
				salvo.shrapnel = ShrapnelContext.new(payload.attack_id, salvo.projectile_count, stats.shrapnel_count,
					stats.shrapnel_fraction * payload.reference_damage)
			# Backpedal: measured on this step's DESIRED movement and aim.
			_try_start_backpedal(stats, direction)
			if ultimate_shot_sound != &"":
				# Dragon Breath's incendiary report REPLACES the trigger's one
				# report (Hot Barrel keeps its lower pitch): still ONE cue.
				sound = ultimate_shot_sound
				ultimate_shot_reports += 1
			# The salvo plus ONE notice per accepted regular trigger, after its
			# normal salvo (Crossfire / Dragon Breath; the follow-up below never
			# emits it). See _fire_trigger_volley.
			_fire_trigger_volley(origin, direction, salvo)
			# Double Blast: roll only for a primary trigger, only when no
			# follow-up is already pending. Bounded to one extra volley.
			# Built from the ORDINARY payload: never empowered.
			if stats.double_blast_chance > 0.0 and pending_volley == null \
					and combat_rng.randf() < stats.double_blast_chance:
				pending_volley = payload.make_follow_up(stats.double_blast_pellet_fraction)
				pending_volley_direction = direction
				pending_volley_remaining = stats.double_blast_delay
	# Exactly ONE attack sound per trigger, outside the pellet loop:
	# a five-pellet shotgun blast must not play five overlapping blasts.
	last_report_pitch = sound_pitch
	GameAudio.play_sfx(sound, sound_pitch)
	# An attack-rate blessing shortens the cooldown from the live
	# stats (see BLESSINGS); without one this is exactly stats.interval.
	shot_cooldown = get_attack_interval(stats)
	# Schedule the optional pump/reload cue inside the existing cooldown.
	# A fraction below 1.0 guarantees it lands before the next shot is
	# allowed, even after Fast Pump ranks shorten the interval.
	if weapon.follow_up_sound != &"":
		follow_up_remaining = shot_cooldown * weapon.follow_up_delay_fraction


func _fire_trigger_volley(origin: Vector3, direction: Vector3, salvo: AttackPayload) -> void:
	# A REGULAR trigger's salvo and its ONE trigger_fired notice, in the same
	# call. trigger_volley_open is true only while this salvo's pellets are
	# spawned, so a listener (Crossfire's guaranteed aim carrier) may hold them
	# for the notice that is GUARANTEED to follow in this call. Nothing about
	# count, spread, RNG, rumble, sound or timing changes.
	salvo.shooter_eye = origin
	origin = projectile_muzzle(origin, direction)
	trigger_volley_open = true
	_fire_volley(origin, direction, salvo)
	trigger_volley_open = false
	trigger_fired.emit(origin, direction, salvo)


func _fire_volley(origin: Vector3, direction: Vector3, payload: AttackPayload) -> void:
	# Count and spread come from the snapshot too, so a follow-up volley
	# matches the trigger it belongs to.
	# Only reached when a real volley is emitted. GameInput owns active-pad,
	# intensity and disabled checks; the pump sound never triggers this pulse.
	if weapon.rumble_seconds > 0.0:
		GameInput.rumble(weapon.rumble_weak, weapon.rumble_strong, weapon.rumble_seconds)
	var count := maxi(1, payload.projectile_count)
	for index in range(count):
		var angle := _projectile_angle(index, count, payload.spread_degrees)
		if payload.shrapnel != null:
			# The pellet index the CombatController may grant a shard ticket.
			payload.shrapnel.begin_pellet(index)
		shot_requested.emit(origin, direction.rotated(Vector3.UP, angle), payload, _roll_critical(payload))


func _roll_critical(payload: AttackPayload) -> bool:
	# Consume RNG only when a chance exists, so characters without Deadeye
	# keep identical random sequences for Double Blast tests.
	return payload.crit_chance > 0.0 and combat_rng.randf() < payload.crit_chance


func _apply_titan_modifier(payload: AttackPayload) -> void:
	# Titan Scythe (UltimateCatalog TITAN_SCYTHE): real reach x reach_mult,
	# arc x arc_mult capped at arc_cap (never below the normal arc; a
	# Whirlwind stays a full circle), direct damage x damage_mult. Written to
	# THIS swing's snapshot only; CombatController.perform_melee splits the
	# normal and the amplified share (see its TITAN SCYTHE comment).
	var reach_mult := clampf(float(ultimate_melee_modifier.get("reach_mult", 1.0)), 1.0, 3.0)
	var arc_mult := clampf(float(ultimate_melee_modifier.get("arc_mult", 1.0)), 1.0, 3.0)
	var arc_cap := clampf(float(ultimate_melee_modifier.get("arc_cap", 300.0)), 10.0, 300.0)
	payload.titan_reach = payload.reach * reach_mult
	if payload.is_whirlwind:
		payload.titan_arc = 360.0
	else:
		payload.titan_arc = clampf(payload.arc_degrees * arc_mult, payload.arc_degrees, maxf(payload.arc_degrees, arc_cap))
	payload.titan_damage_mult = clampf(float(ultimate_melee_modifier.get("damage_mult", 1.0)), 1.0, 3.0)


func _start_blade_trail(payload: AttackPayload, duration: float) -> void:
	if blade_trail == null or weapon_appearance != null or not weapon_mesh.is_visible_in_tree():
		return
	if weapon_look_view != null:
		weapon_look_view.sync_pose()
	blade_trail.strike(duration, payload.titan_reach > payload.reach, ultimate_accent(&"titan_scythe"), payload.is_whirlwind)


func _animate_swing(payload: AttackPayload) -> void:
	# The arena has already resolved this attack. Only the artwork changes.
	if weapon_tween != null and weapon_tween.is_valid():
		weapon_tween.kill()
	weapon_tween = create_tween()
	var duration := clampf(weapon.swing_seconds, 0.05, 0.4)
	var art := weapon_look_view
	var chain := art != null and art.look.shoulder_carry and not payload.is_whirlwind
	var reverse := chain and art.next_backhand
	var swing_arc := payload.titan_arc if payload.titan_arc > 0.0 else payload.arc_degrees
	var half_arc := deg_to_rad(clampf(swing_arc, 10.0, 300.0) * (0.5 if not reverse else -0.5))
	var opening := 0.0 if payload.is_whirlwind else half_arc
	var end := -TAU if payload.is_whirlwind else -half_arc
	var cut := duration + (0.08 if payload.is_whirlwind else 0.0)
	_cut_left = cut if art != null and not _cut_facing.is_zero_approx() else 0.0
	if _reaper_motion != null:
		_reaper_motion.snap_cut(_cut_facing, cut, reverse)
	if art != null:
		art.take_guard(chain and not reverse, reverse)
	# Roll the edge around the haft between successive cuts. This also rotates
	# the attached Titan crescent and trail. A full spin ends the sequence.
	weapon_mesh.rotation = Vector3(0, opening, PI if reverse else 0.0)
	_start_blade_trail(payload, cut)
	weapon_tween.tween_property(weapon_mesh, "rotation:y", end, cut).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
	if payload.is_whirlwind:
		weapon_tween.tween_callback(func() -> void: weapon_mesh.rotation = Vector3.ZERO)
	elif chain:
		weapon_tween.tween_property(weapon_mesh, "rotation:z", 0.0 if reverse else PI, duration * 0.72).set_trans(Tween.TRANS_SINE)
	else:
		weapon_tween.tween_property(weapon_mesh, "rotation:y", 0.0, duration * 0.4)


func _projectile_angle(index: int, count: int, spread: float) -> float:
	# FAN_STEP (pistol) broadens a fan by spread_degrees per extra slot.
	# FIXED_TOTAL (shotgun) adds density within a fixed total spread.
	# A single projectile always flies straight ahead in either mode.
	if count <= 1:
		return 0.0
	if weapon.spread_mode == WeaponDefinition.SpreadMode.FIXED_TOTAL:
		return deg_to_rad(-spread * 0.5 + spread * float(index) / float(count - 1))
	return deg_to_rad((float(index) - float(count - 1) * 0.5) * spread)


# ------------------------------------------------------------- Sand Step --

func has_dash() -> bool:
	return upgrades.get_stats().has_dash()


func is_dashing() -> bool:
	return move_phase == MovePhase.DASHING


func movement_intent() -> Vector3:
	# Charge tracking (Cistern Scarab flanker, read by FlankHeading): this physics
	# step's DELIBERATE ground movement (m/s): the move input x walk speed, or
	# the Sand Step direction x dash speed while dashing. Knockback, collision
	# displacement, travel and teleports are never part of it. Read-only.
	if move_phase == MovePhase.DASHING:
		return Vector3(dash_direction.x, 0.0, dash_direction.z) * dash_speed
	return Vector3(_step_move_direction.x, 0.0, _step_move_direction.z) * get_walk_speed()


func look_direction() -> Vector3:
	# Cistern Scarab flanker: the current aim / look direction (zero when unusable). Read-only.
	return Vector3(current_aim_direction.x, 0.0, current_aim_direction.z)


func is_contact_protected() -> bool:
	# True during the dash and its short grace period (see DASH_GRACE).
	return move_phase != MovePhase.NORMAL


func _set_move_phase(next: MovePhase) -> void:
	# The only place the movement phase changes (see MOVEMENT PHASE above).
	# Entry effects keep the glow, timers and the protection-ended signal in
	# one spot, so protection can never be left on by a missed code path.
	if next == move_phase:
		return
	var previous := move_phase
	move_phase = next
	match next:
		MovePhase.DASHING:
			# Refresh visuals immediately so both the mesh material and the
			# sprite modulate show the warm Sand Step glow on frame one.
			_refresh_body_visual()
		MovePhase.GRACE:
			# Dash finished: the grace window starts in the same step, so the
			# protection is continuous rather than flickering off for a frame.
			dash_time_remaining = 0.0
			dash_distance_left = 0.0
			dash_protection_remaining = DASH_GRACE
		MovePhase.NORMAL:
			dash_time_remaining = 0.0
			dash_distance_left = 0.0
			dash_protection_remaining = 0.0
			# Back to the infection tint (or no glow) instead of switching the
			# emission off blindly; see STATUS VISUALS.
			_refresh_body_visual()
			if previous != MovePhase.NORMAL:
				# Body blocking returns in the next movement step, excepting
				# any body we ended inside (see BODY COLLISIONS).
				_body_restore_pending = true
				# The arena re-checks enemies still overlapping the player.
				contact_protection_ended.emit()


func get_dash_cooldown_total() -> float:
	return upgrades.get_stats().dash_cooldown


func choose_dash_direction(move_direction: Vector3, aim_direction: Vector3) -> Vector3:
	# Movement keys first (dash where you are running), else towards the
	# mouse aim, else the last direction the player moved in.
	if move_direction.length_squared() > 0.0001:
		return move_direction.normalized()
	if aim_direction.length_squared() > 0.0001:
		return aim_direction.normalized()
	return last_move_direction


func request_dash(direction: Vector3) -> bool:
	# Starts a dash if Sand Step is owned and ready. Returns false otherwise
	# (locked, cooling down, already dashing, or no usable direction).
	# Only from NORMAL: no dash chaining out of a dash or its grace window.
	var stats := upgrades.get_stats()
	# DASH MUTEX (see ULTIMATE HOOKS): refused BEFORE anything is spent while
	# a Last Harvest sequence owns the body's motion.
	if ultimate_motion_locked or ultimate_dash_active:
		if stats.has_dash():
			sand_steps_refused_by_lock += 1
		return false
	if not stats.has_dash() or dash_cooldown_remaining > 0.0 or move_phase != MovePhase.NORMAL:
		return false
	direction.y = 0.0
	if direction.length_squared() < 0.0001:
		return false
	dash_direction = direction.normalized()
	dash_speed = stats.dash_distance / DASH_DURATION
	dash_distance_left = stats.dash_distance
	# The distance normally ends the dash after DASH_DURATION; the timer is a
	# safety net with a small margin (for example when a wall blocks it).
	dash_time_remaining = DASH_DURATION + DASH_TIME_MARGIN
	dash_cooldown_remaining = stats.dash_cooldown
	dash_count += 1
	# A new dash identity for Blood Path's per-dash hit lists (ACTION IDS).
	current_dash_id = _next_action_id()
	_set_move_phase(MovePhase.DASHING)
	GameAudio.play_sfx(&"sand_step")
	dash_started.emit(dash_direction)
	return true


func cancel_transient_actions() -> void:
	# Area travel: called by the travel sequence the moment a travel is
	# committed. Things that would otherwise CONTINUE into the new area are
	# cancelled; everything that belongs to the run is PRESERVED.
	#   cancelled  the pending Double Blast volley (an old shot must never
	#              appear in, or hit anything of, the new area), the delayed
	#              pump cue, a running Sand Step dash/grace (the physical move)
	#              and the current velocity
	#   preserved  shot_cooldown, dash_cooldown_remaining, ranks, the
	#              Whirlwind swing counter, blessing multipliers, RNG,
	#              the Backpedal lock (it keeps counting in active time)
	#   cleared    (Character Skill Expansion) the Steady Hand charge and
	#              readiness, a stored Harvest Swing charge and a running
	#              Backpedal burst
	# Ending the dash goes through _set_move_phase(), so the normal
	# contact_protection_ended signal fires; the arena ignores it outside
	# PLAYING, and the arrival protection covers the first seconds anyway.
	pending_volley = null
	pending_volley_direction = Vector3.ZERO
	pending_volley_remaining = -1.0
	follow_up_remaining = -1.0
	steady_charge = 0.0
	steady_ready = false
	harvest_ready = false
	_end_backpedal()
	if move_phase != MovePhase.NORMAL:
		_set_move_phase(MovePhase.NORMAL)
	dash_direction = Vector3.ZERO
	dash_speed = 0.0
	# An Ultimate cutting dash never continues into the new area (its owner
	# also cancels the whole sequence and releases the lock).
	cancel_ultimate_dash()
	velocity = Vector3.ZERO
	# Presentation: no attack animation continues into the new area.
	_rest_weapon_look()


func _end_dash() -> void:
	# Called when the dash distance is used up (or its safety timer ends).
	if move_phase == MovePhase.DASHING:
		_set_move_phase(MovePhase.GRACE)


func _update_dash_timers(delta: float) -> void:
	# Phase timers (DASHING safety timer, GRACE window) and the independent
	# cooldown. Physics processing stops while the tree is paused, so all of
	# them freeze under pause/upgrade/result screens.
	match move_phase:
		MovePhase.DASHING:
			dash_time_remaining = maxf(0.0, dash_time_remaining - delta)
			if dash_time_remaining <= 0.0:
				_end_dash()
		MovePhase.GRACE:
			dash_protection_remaining = maxf(0.0, dash_protection_remaining - delta)
			if dash_protection_remaining <= 0.0:
				_set_move_phase(MovePhase.NORMAL)
	if dash_cooldown_remaining > 0.0:
		dash_cooldown_remaining = maxf(0.0, dash_cooldown_remaining - delta)
		if dash_cooldown_remaining <= 0.0 and has_dash():
			# A soft cue tells the player Sand Step is ready again.
			GameAudio.play_sfx(&"sand_step_ready")


# --------------------------------------------------------------- ultimates --
# Narrow hooks for the run's UltimateController (see ULTIMATE HOOKS). None of
# them changes stats, resources, cooldowns or Sand Step contact protection.

func set_ultimate_attack_lock(locked: bool) -> void:
	ultimate_attack_locked = locked


func set_ultimate_shot_style(sound: StringName, incendiary: bool) -> void:
	# Dragon Breath (SHOT STYLE). (&"", false) restores the normal report and
	# plain pellets for the very next trigger.
	ultimate_shot_sound = sound
	ultimate_incendiary = incendiary


func grant_ultimate_protection(owner_id: StringName) -> void:
	# ULTIMATE PROTECTION: idempotent per owner id.
	if owner_id == &"" or _ultimate_protection.has(owner_id):
		return
	_ultimate_protection[owner_id] = true
	ultimate_protection_grants += 1


func release_ultimate_protection(owner_id: StringName) -> void:
	# Releases ONLY this owner id; other owners (and every other protection) stay.
	if _ultimate_protection.erase(owner_id):
		ultimate_protection_releases += 1


func is_ultimate_protected() -> bool:
	return not _ultimate_protection.is_empty()


func ultimate_protection_owners() -> Array[StringName]:
	var owner_ids: Array[StringName] = []
	for owner_id: StringName in _ultimate_protection:
		owner_ids.append(owner_id)
	return owner_ids


func set_ultimate_melee_modifier(modifier: Dictionary) -> void:
	ultimate_melee_modifier = modifier.duplicate()


func set_ultimate_weapon_scale(scale_factor: float) -> void:
	# Presentation only (the giant Titan Scythe); 1.0 restores the model.
	if weapon_mesh != null:
		var old_scale := weapon_mesh.scale.x
		weapon_mesh.scale = Vector3.ONE * clampf(scale_factor, 0.5, 3.0) if is_finite(scale_factor) else Vector3.ONE

		if not is_equal_approx(old_scale, weapon_mesh.scale.x) and is_instance_valid(weapon_look_view):
			weapon_look_view.reset_guard()


func set_ultimate_weapon_overlay(overlay: Node3D) -> bool:
	# WEAPON OVERLAY (see ULTIMATE HOOKS; presentation only). Returns true when
	# `overlay` is now attached to the scythe head. A previous overlay is freed;
	# null (or a weapon without a scythe head) restores the plain blade.
	if _ultimate_weapon_overlay != null and is_instance_valid(_ultimate_weapon_overlay) \
			and _ultimate_weapon_overlay != overlay:
		if _ultimate_weapon_overlay.get_parent() != null:
			_ultimate_weapon_overlay.get_parent().remove_child(_ultimate_weapon_overlay)
		_ultimate_weapon_overlay.queue_free()
	_ultimate_weapon_overlay = null
	var head := weapon_mesh.get_node_or_null(^"Scythe/Head") as Node3D if weapon_mesh != null else null
	var blade := head.get_node_or_null(^"Blade") as Node3D if head != null else null
	if overlay == null or head == null:
		# Restore the blade's OWN state: hidden again while a weapon look /
		# scene replaces the code-built meshes (never a second blade).
		if blade != null:
			blade.visible = not _builtin_weapon_hidden
		if overlay != null and is_instance_valid(overlay):
			overlay.queue_free()
		return false
	if overlay.get_parent() != head:
		if overlay.get_parent() != null:
			overlay.get_parent().remove_child(overlay)
		head.add_child(overlay)
	_ultimate_weapon_overlay = overlay
	if blade != null:
		blade.visible = false
	return true


func has_ultimate_weapon_overlay() -> bool:
	return _ultimate_weapon_overlay != null and is_instance_valid(_ultimate_weapon_overlay)


func set_ultimate_motion_lock(locked: bool) -> void:
	ultimate_motion_locked = locked
	if not locked and ultimate_dash_active:
		_end_ultimate_dash()


func phases_enemy_bodies() -> bool:
	# Sand Step (dash + grace) or an Ultimate cutting dash: walk THROUGH enemy
	# bodies. Only Sand Step is contact protection (is_contact_protected).
	return is_contact_protected() or ultimate_dash_active


func is_ultimate_dashing() -> bool:
	return ultimate_dash_active


func begin_ultimate_dash(direction: Vector3, distance: float, seconds: float) -> bool:
	# Starts ONE cutting dash from MovePhase.NORMAL only (never during a Sand
	# Step dash or its grace, never while another cutting dash runs).
	if ultimate_dash_active or move_phase != MovePhase.NORMAL:
		return false
	direction.y = 0.0
	if direction.length_squared() < 0.0001 or not (distance > 0.0) or not (seconds > 0.0):
		return false
	ultimate_dash_direction = direction.normalized()
	ultimate_dash_speed = distance / seconds
	ultimate_dash_left = distance
	ultimate_dash_time = seconds + ULTIMATE_DASH_MARGIN
	ultimate_dash_active = true
	ultimate_dashes += 1
	_refresh_body_collision()
	return true


func cancel_ultimate_dash() -> void:
	# Ends a running cutting dash at once (no catch-up movement or hits).
	if ultimate_dash_active:
		_end_ultimate_dash()


func _end_ultimate_dash() -> void:
	ultimate_dash_active = false
	ultimate_dash_left = 0.0
	ultimate_dash_time = 0.0
	ultimate_dash_speed = 0.0
	# Body blocking returns next step, excepting a body we ended inside.
	_body_restore_pending = true


# -------------------------------------------------------- body collisions --

func is_body_present() -> bool:
	return true


func get_body_radius() -> float:
	var shape_node := get_node_or_null("CollisionShape3D") as CollisionShape3D
	if shape_node != null and shape_node.shape is CapsuleShape3D:
		return (shape_node.shape as CapsuleShape3D).radius
	return 0.45


func get_body_release_count() -> int:
	return _body_release.size()


func _update_body_collision(delta: float) -> void:
	# Called from _physics_process once the movement phase of this step is
	# final. Restoration happens here (inside physics) so the overlap query
	# and the mask change land before this step's move_and_slide.
	if not phases_enemy_bodies() and _body_restore_pending:
		_body_restore_pending = false
		_release_overlapping_bodies()
	if not _body_release.is_empty():
		_body_release.update(self, get_body_radius(), delta)
	_refresh_body_collision()


func _refresh_body_collision() -> void:
	# Walls (and anything else in the scene mask) always; solid enemy bodies
	# only outside Sand Step protection.
	var mask := collision_mask & ~(BODY.ENEMY_BODY | BODY.ENEMY_PRESENT)
	if not phases_enemy_bodies():
		mask |= BODY.ENEMY_PRESENT
	if collision_mask != mask:
		collision_mask = mask


func _release_overlapping_bodies() -> void:
	# Protection ended: except every solid body we are still inside (bounded
	# query, at most OverlapRelease.MAX_ENTRIES) until we separate, instead
	# of being popped out. Contact infection is unaffected (areas).
	if not is_inside_tree():
		return
	var shape_node := get_node_or_null("CollisionShape3D") as CollisionShape3D
	if shape_node == null or shape_node.shape == null:
		return
	var query := PhysicsShapeQueryParameters3D.new()
	query.shape = shape_node.shape
	query.transform = shape_node.global_transform
	query.collision_mask = BODY.ENEMY_PRESENT
	query.collide_with_areas = false
	query.collide_with_bodies = true
	var excluded: Array[RID] = [get_rid()]
	query.exclude = excluded
	var hits := get_world_3d().direct_space_state.intersect_shape(query, BODY.OverlapRelease.MAX_ENTRIES)
	for hit in hits:
		var other := hit.get("collider") as CollisionObject3D
		if other != null and BODY.is_present(other) and _body_release.add(self, other):
			body_restore_overlaps += 1


func _shove_enemy_bodies(intended: Vector3) -> void:
	# After move_and_slide: offer each blocking enemy the part of the walking
	# velocity that pressed into it. The enemy's data and room decide whether
	# and how far it yields (see BODY COLLISIONS). Never during Sand Step or
	# an Ultimate cutting dash (both phase through bodies).
	if phases_enemy_bodies():
		return
	var planar := Vector3(intended.x, 0.0, intended.z)
	if planar.length_squared() < 0.0001:
		return
	var count := mini(get_slide_collision_count(), BODY.MAX_SLIDE_SCAN)
	var handled := 0
	for index in range(count):
		if handled >= BODY.MAX_PLAYER_SHOVE_CONTACTS:
			break
		var collision := get_slide_collision(index)
		var other := collision.get_collider() as Node
		if other == null or not other.has_method("receive_body_shove"):
			continue
		var normal := BODY.flat_direction(collision.get_normal())
		if normal == Vector3.ZERO:
			continue
		var into := -planar.dot(normal)
		if into <= 0.0:
			continue
		handled += 1
		if float(other.receive_body_shove(-normal * into, self)) > 0.0:
			body_shoves_sent += 1


# --------------------------------------------------------- status visuals --

func set_status_visuals(infected: bool, warning: int, immune: bool, clock: float) -> void:
	# Called by the arena every PLAYING frame (and once when the run ends).
	# clock = the arena's active run time, so blinking freezes with pauses.
	status_infected = infected
	status_warning = warning
	status_immune = immune
	_status_clock = clock
	_refresh_body_visual()


func set_resonance_visual(active: bool) -> void:
	# Called by the run's ResonanceGlandController when the buff starts, ends
	# or the run ends (not per frame). Lowest-priority tint (STATUS VISUALS).
	if status_resonance == active:
		return
	status_resonance = active
	_refresh_body_visual()


func _refresh_body_visual() -> void:
	# Composes dash glow, infection pulse and immunity blink (see STATUS
	# VISUALS). Cheap: a few material/modulate writes per frame.
	var blink_off := status_immune and fmod(_status_clock * IMMUNITY_BLINK_HZ, 1.0) < 0.5
	var rate := 1.5 * pow(2.0, float(clampi(status_warning, 0, 2)))
	var wave := 0.5 + 0.5 * sin(_status_clock * TAU * rate)

	if body_material != null:
		if move_phase != MovePhase.NORMAL:
			body_material.emission_enabled = true
			body_material.emission = DASH_COLOR
			body_material.emission_energy_multiplier = 1.4
		elif status_infected:
			# Calm 1.5 Hz pulse, 3 Hz when urgent, 6 Hz when critical.
			body_material.emission_enabled = true
			body_material.emission = INFECTION_COLOR
			body_material.emission_energy_multiplier = 0.35 + 1.1 * wave
		elif soul_buff_remaining > 0.0:
			# Soul Harvest: a pale spirit glow on THIS player's own material.
			body_material.emission_enabled = true
			body_material.emission = SOUL_COLOR
			body_material.emission_energy_multiplier = 0.9
		elif status_resonance:
			# Resonance Gland: a subtle violet-pink glow, below every other cue.
			body_material.emission_enabled = true
			body_material.emission = RESONANCE_COLOR
			body_material.emission_energy_multiplier = RESONANCE_EMISSION
		else:
			body_material.emission_enabled = false
		if body_mesh != null:
			body_mesh.transparency = IMMUNITY_TRANSPARENCY if blink_off else 0.0

	if body_sprite != null:
		# AnimatedSprite3D has no emission channel on default unshaded materials,
		# so modulate tints/brightens the sprite directly in priority order.
		var alpha := IMMUNITY_TRANSPARENCY if blink_off else 1.0
		if move_phase != MovePhase.NORMAL:
			body_sprite.modulate = Color(1.4, 1.15, 0.7, alpha)
		elif status_infected:
			body_sprite.modulate = Color(0.5, 1.0 + 0.5 * wave, 0.5, alpha)
		elif soul_buff_remaining > 0.0:
			body_sprite.modulate = Color(0.85, 1.1, 1.3, alpha)
		elif status_resonance:
			body_sprite.modulate = Color(RESONANCE_MODULATE.r, RESONANCE_MODULATE.g, RESONANCE_MODULATE.b, alpha)
		else:
			body_sprite.modulate = Color(1.0, 1.0, 1.0, alpha)

	if visual_binding != null:
		_refresh_custom_visual_status(blink_off, wave)


func _refresh_custom_visual_status(blink_off: bool, wave: float) -> void:
	# ACTOR PRESENTATION: the SAME status priority as the capsule material and
	# the scene sprite above, written only to the custom visual's per-instance
	# overlay / sprite modulate (never to its shared materials).
	var alpha := IMMUNITY_TRANSPARENCY if blink_off else 1.0
	var tint := Color(1.0, 1.0, 1.0, alpha)
	var glow := Color.BLACK
	var energy := 0.0
	if move_phase != MovePhase.NORMAL:
		tint = Color(1.4, 1.15, 0.7, alpha)
		glow = DASH_COLOR
		energy = 1.4
	elif status_infected:
		tint = Color(0.5, 1.0 + 0.5 * wave, 0.5, alpha)
		glow = INFECTION_COLOR
		energy = 0.35 + 1.1 * wave
	elif soul_buff_remaining > 0.0:
		tint = Color(0.85, 1.1, 1.3, alpha)
		glow = SOUL_COLOR
		energy = 0.9
	elif status_resonance:
		tint = Color(RESONANCE_MODULATE.r, RESONANCE_MODULATE.g, RESONANCE_MODULATE.b, alpha)
		glow = RESONANCE_COLOR
		energy = RESONANCE_EMISSION
	if visual_binding.is_sprite_visual():
		visual_binding.apply_sprite_modulate(tint)
	else:
		visual_binding.apply_status(energy > 0.0, glow, energy)
		visual_binding.apply_transparency(IMMUNITY_TRANSPARENCY if blink_off else 0.0)
	visual_binding.set_status_active(status_infected)


func _update_sprite_animation(move_dir: Vector3, aim_dir: Vector3) -> void:
	# Selects the 4-way walk cycle ("walk_down", "walk_up", "walk_left",
	# "walk_right") from aim direction while firing and movement direction
	# otherwise, resting on frame 0 when idle.
	if body_sprite == null:
		return

	var facing_vec := aim_dir if (combat_enabled and not _pointer_blocked() and not debug_typing \
		and GameInput.gameplay_pressed(&"shoot") and aim_dir != Vector3.ZERO) else move_dir
	if facing_vec.length_squared() > 0.001:
		if absf(facing_vec.x) > absf(facing_vec.z):
			_last_facing = "right" if facing_vec.x > 0.0 else "left"
		else:
			_last_facing = "down" if facing_vec.z > 0.0 else "up"

	var is_moving := Vector2(velocity.x, velocity.z).length() > 0.1
	var target_anim := "walk_" + _last_facing
	if body_sprite.sprite_frames != null and body_sprite.sprite_frames.has_animation(target_anim):
		if is_moving:
			if body_sprite.animation != target_anim or not body_sprite.is_playing():
				body_sprite.play(target_anim)
		else:
			body_sprite.animation = target_anim
			body_sprite.stop()
			body_sprite.frame = 0


# -------------------------------------------------------------- upgrades --

func is_melee() -> bool:
	return weapon.attack_style == WeaponDefinition.AttackStyle.MELEE_ARC


func get_stats() -> WeaponStats:
	return upgrades.get_stats()


func get_weapon_level() -> int:
	# 1 + every bought rank, like before (three ranks => level 4).
	return 1 + upgrades.get_total_ranks()


# ------------------------------------------------------------- blessings --

func set_blessing_modifiers(move_multiplier: float, attack_rate_multiplier: float,
		damage_multiplier: float = 1.0) -> void:
	# Called by the oasis controller when a blessing starts, changes or ends
	# (see BLESSINGS). Non-finite or below-neutral values fall back to 1.0.
	# The damage factor (Desert Hunter) is not stored here: UpgradeState
	# rebuilds the weapon stats with it (see its TEMPORARY DESERT BLESSING
	# DAMAGE), so every weapon and damage-derived value follows it once.
	blessing_move_multiplier = clampf(move_multiplier, 1.0, MAX_BLESSING_MOVE_MULTIPLIER) \
		if is_finite(move_multiplier) else 1.0
	blessing_attack_rate_multiplier = clampf(attack_rate_multiplier, 1.0, MAX_BLESSING_ATTACK_RATE_MULTIPLIER) \
		if is_finite(attack_rate_multiplier) else 1.0
	if upgrades != null:
		upgrades.set_blessing_damage_multiplier(damage_multiplier)


func get_blessing_damage_multiplier() -> float:
	return upgrades.blessing_damage_multiplier if upgrades != null else 1.0


func get_unblessed_stats() -> WeaponStats:
	# Weapon stats without the temporary damage blessing (card previews).
	return upgrades.build_unblessed_stats()


func apply_meta_build(build: SkillTreeBuild) -> bool:
	# See PERMANENT SKILL TREE BUILD. Plain numbers are copied; the build
	# object is not kept, so nothing can change the run's values later.
	# Base stats (docs/ARCHITECTURE.md "Character base stats"): a build carrying
	# the selected character's base profile REPLACES the neutral
	# movement_speed (8 m/s) with that character's frozen base walking speed
	# (Gunslinger 8.0, Desert Reaper 8.5, Scattergunner 7.5). It is the ONLY
	# base of the walking composition, so it counts exactly once: get_walk_speed()
	# = movement_speed x walk_multiplier_for(...) (Walking Speed ranks,
	# blessing, identity, perks and caps unchanged). Sand Step / Ultimate
	# dashes never read movement_speed. A neutral build keeps 8 m/s.
	if meta_build_applied or build == null or upgrades == null:
		return false
	meta_build_applied = true
	var walk := build.walk_multiplier()
	meta_walk_multiplier = clampf(walk, 1.0, MAX_META_WALK_MULTIPLIER) if is_finite(walk) else 1.0
	if build.has_character_profile():
		var base_speed := build.walk_speed()
		if is_finite(base_speed) and base_speed > 0.0:
			movement_speed = base_speed
			character_walk_speed_applied = true
	upgrades.set_meta_damage_multiplier(build.damage_multiplier())
	# CARDLESS TRAITS: one runtime per run from the frozen set; the card
	# previews show the unconditional weapon-damage part (Glass Cannon).
	trait_runtime = PassiveTraitRuntime.new(build.traits())
	upgrades.set_trait_damage_preview_factor(trait_runtime.static_weapon_damage_factor())
	return true


func bind_trait_health(source: Object) -> bool:
	# CARDLESS TRAITS: the run's RunState (reads its live `hp` / `max_hp` at the
	# moment of use). ONCE; a second bind is refused.
	if _trait_health != null or source == null:
		return false
	_trait_health = source
	return true


func _trait_health_values() -> PackedFloat64Array:
	# [hp, max_hp] of the bound RunState; [1, 1] (never low) without one.
	var values := PackedFloat64Array([1.0, 1.0])
	if _trait_health == null or not is_instance_valid(_trait_health):
		return values
	var hp: Variant = _trait_health.get("hp")
	var top: Variant = _trait_health.get("max_hp")
	if (hp is float or hp is int) and (top is float or top is int):
		values[0] = float(hp)
		values[1] = float(top)
	return values


func get_trait_walk_factor() -> float:
	# The live walking factor of the equipped traits (1.0 without any).
	if trait_runtime == null or trait_runtime.is_empty():
		return 1.0
	var health := _trait_health_values()
	return trait_runtime.walk_factor(health[0], health[1])


func get_trait_weapon_damage_factor() -> float:
	# The live direct weapon-damage factor of the equipped traits (1.0 without),
	# incl. Lone Survivor's isolation from the CURRENT enemies (one scan).
	if trait_runtime == null or trait_runtime.is_empty():
		return 1.0
	var health := _trait_health_values()
	return trait_runtime.weapon_damage_factor(health[0], health[1], get_trait_isolation_distance())


func get_trait_elite_weapon_damage_factor() -> float:
	# The live direct weapon-damage factor against an elite or a boss (Predator
	# added into the same channel); equals the plain factor without Predator.
	if trait_runtime == null or trait_runtime.is_empty():
		return 1.0
	var health := _trait_health_values()
	return trait_runtime.elite_weapon_damage_factor(health[0], health[1], get_trait_isolation_distance())


func get_trait_isolation_distance() -> float:
	# LONE SURVIVOR: the horizontal distance of the nearest living enemy on this
	# player's level, from the CURRENT enemy group and positions (INF = none
	# within the radius); 0.0 without an isolation trait (nothing scanned).
	if trait_runtime == null or not trait_runtime.has_isolation() or not is_inside_tree():
		return 0.0
	return trait_runtime.nearest_enemy_distance(global_position, get_tree().get_nodes_in_group(&"enemies"))


func trait_debug_snapshot() -> Dictionary:
	# Debug overlay / tests (read-only): the runtime snapshot at the bound
	# health plus the current isolation; {} without a build. Changes no
	# gameplay state (only the scan diagnostics count this query).
	if trait_runtime == null:
		return {}
	var health := _trait_health_values()
	var isolation := get_trait_isolation_distance()
	var result := trait_runtime.snapshot(health[0], health[1])
	result["isolation_distance"] = isolation
	result["isolated"] = trait_runtime.has_isolation() and isolation > trait_runtime.isolation_radius()
	result["live_weapon_damage_factor"] = trait_runtime.weapon_damage_factor(health[0], health[1], isolation)
	return result


func is_trait_isolated() -> bool:
	# Lone Survivor's live state (false without the trait): HUD / tests.
	if trait_runtime == null or not trait_runtime.has_isolation():
		return false
	return get_trait_isolation_distance() > trait_runtime.isolation_radius()


func _stamp_trait_payload(payload: AttackPayload) -> void:
	# CARDLESS TRAITS at the trigger (see the header): every PLAYER-SIDE value
	# is read ONCE here (health, momentum, Lone Survivor's isolation) and frozen;
	# every TARGET-SIDE value (Predator's elite / boss rule, Executioner's
	# health threshold) is resolved later at contact by the actual target.
	# Without traits nothing is scanned and the payload keeps its neutral
	# defaults (1.0 / 0.0 / empty).
	if trait_runtime == null or trait_runtime.is_empty():
		payload.trait_damage_mult = 1.0
		return
	var health := _trait_health_values()
	var isolation := get_trait_isolation_distance()
	payload.trait_damage_mult = trait_runtime.weapon_damage_factor(health[0], health[1], isolation)
	# Predator: the elite-and-boss factor (the same sum plus its bonus, one
	# clamp) frozen next to it; the hit picks it only when its ACTUAL target
	# is an elite or a boss. Left at 0.0 (= unused) without an elite bonus.
	if trait_runtime.has_elite_bonus():
		payload.trait_elite_damage_mult = trait_runtime.elite_weapon_damage_factor(health[0], health[1], isolation)
	# Executioner: its [percent, value] rules plus the sums they are added to
	# at contact (one clamp). Left empty without the trait.
	if trait_runtime.has_wounded_rules():
		payload.trait_wounded_rules = trait_runtime.wounded_rules()
		payload.trait_damage_sum = trait_runtime.weapon_damage_sum(health[0], health[1], isolation)
		payload.trait_elite_bonus = trait_runtime.elite_bonus()


func get_trait_attack_rate_factor() -> float:
	# The live basic attack-rate factor of the equipped traits (Berserker; 1.0
	# without). Read from the bound RunState's CURRENT hp / max_hp each time.
	if trait_runtime == null or trait_runtime.is_empty():
		return 1.0
	var health := _trait_health_values()
	return trait_runtime.attack_rate_factor(health[0], health[1])


func reset_trait_motion() -> void:
	# Area travel: the momentum clock starts again in the new area.
	if trait_runtime != null:
		trait_runtime.reset_motion()


func trait_hud_lines() -> Array:
	# One LocText line per equipped trait for the HUD identity block (empty
	# without traits): the name; Last Stand "(active)" / "(inactive)";
	# Momentum with its current walking bonus; Berserker with its current
	# attack-rate bonus; Predator with its elite-and-boss bonus; Vampirism
	# with its kill counter; Second Wind "(ready)" / "(used)" from the bound
	# RunState's charges; Soul Collector with its run-level XP bonus; Gambler
	# with its Luck bonus, Purified Blood with its countdown slow-down and
	# Overdrive with its Ultimate charge gain; Lone Survivor "(active)" /
	# "(inactive)" from the current enemies and Executioner with its bonus and
	# threshold (Heavyweight: the name).
	var lines: Array = []
	if trait_runtime == null:
		return lines
	var health := _trait_health_values()
	var entries := trait_runtime.hud_entries(health[0], health[1], _trait_rescues_left(), get_trait_isolation_distance())
	for entry: Dictionary in entries:
		var shown := LocText.msg(String(entry["name"]))
		match StringName(entry["kind"]):
			&"low_health", &"isolation":
				# Last Stand; PassiveTraitRuntime.HUD_ISOLATION (Lone Survivor)
				lines.append(LocText.msg("mutation.name_active" if bool(entry["active"]) else "mutation.name_inactive", {"name": shown}))
			&"wounded_target":
				# PassiveTraitRuntime.HUD_WOUNDED_TARGET (Executioner)
				lines.append(LocText.msg("king.name_percent_percent_vs_enemies", {"name": shown,
					"percent": LocText.format_number(float(entry["bonus"]) * 100.0, 0, 0),
					"threshold": int(entry.get("threshold", 0))}))
			&"momentum":
				lines.append(LocText.msg("king.name_percent_percent_walking_speed", {"name": shown,
					"percent": LocText.format_number(float(entry["bonus"]) * 100.0, 0, 0)}))
			&"missing_health":
				lines.append(LocText.msg("king.name_percent_percent_attack_rate", {"name": shown,
					"percent": LocText.format_number(float(entry["bonus"]) * 100.0, 0, 0)}))
			&"elite":
				# PassiveTraitRuntime.HUD_ELITE
				lines.append(LocText.msg("king.name_percent_percent_vs_elites", {"name": shown,
					"percent": LocText.format_number(float(entry["bonus"]) * 100.0, 0, 0)}))
			&"kill_heal":
				# PassiveTraitRuntime.HUD_KILL_HEAL
				lines.append(LocText.msg("king.name_count_kills_kills", {"name": shown,
					"count": int(entry.get("count", 0)), "kills": int(entry.get("kills", 0))}))
			&"lethal_rescue":
				# PassiveTraitRuntime.HUD_RESCUE
				lines.append(LocText.msg("king.name_ready" if bool(entry["active"]) else "king.name_used", {"name": shown}))
			&"run_xp":
				# PassiveTraitRuntime.HUD_RUN_XP
				lines.append(LocText.msg("king.name_percent_percent_xp", {"name": shown,
					"percent": LocText.format_number(float(entry["bonus"]) * 100.0, 0, 0)}))
			&"luck":
				# PassiveTraitRuntime.HUD_LUCK
				lines.append(LocText.msg("king.name_percent_percent_luck", {"name": shown,
					"percent": LocText.format_number(float(entry["bonus"]) * 100.0, 0, 0)}))
			&"infection_slow":
				# PassiveTraitRuntime.HUD_INFECTION_SLOW
				lines.append(LocText.msg("king.name_infection_percent_percent_slower", {"name": shown,
					"percent": LocText.format_number(float(entry["bonus"]) * 100.0, 0, 0)}))
			&"ultimate_charge":
				# PassiveTraitRuntime.HUD_ULTIMATE_CHARGE
				lines.append(LocText.msg("king.name_percent_percent_ultimate_charge", {"name": shown,
					"percent": LocText.format_number(float(entry["bonus"]) * 100.0, 0, 0)}))
			_:
				lines.append(shown)
	return lines


func _trait_rescues_left() -> int:
	# The bound RunState's remaining lethal rescues (Second Wind); 0 without.
	if _trait_health == null or not is_instance_valid(_trait_health):
		return 0
	var left: Variant = _trait_health.get("rescue_charges")
	return int(left) if left is int else 0


func get_base_walk_speed() -> float:
	# The permanent walking speed (character base x skill tree), before any
	# mutation, blessing or temporary perk: the "before" of oasis, mutation and
	# identity previews. A trait's UNCONDITIONAL walking factor (Iron Skin -8 %)
	# is part of it (the same value a run walks with); live trait walking
	# bonuses (Momentum) stay out. Bit-exact without such a trait.
	var base := movement_speed * meta_walk_multiplier
	if trait_runtime != null:
		var static_walk := trait_runtime.static_walk_factor()
		if static_walk != 1.0:
			base *= static_walk
	return base


func get_walk_speed() -> float:
	# Identity modifies WALKING only. Dash length and dash velocity retain
	# their upgrade-defined limits; oasis blessings multiply independently.
	return movement_speed * get_walk_multiplier()


func get_walk_multiplier() -> float:
	# Blessing x identity as before; an active Soul Harvest multiplies on top
	# but the TOTAL never exceeds MAX_WALK_MULTIPLIER because of it (a value
	# already above the cap from blessing/identity alone is kept, not cut).
	var mutation_move := 1.0
	if upgrades.mutations != null:
		mutation_move = upgrades.mutations.multiplier(&"move_multiplier")
	return walk_multiplier_for(mutation_move)


func walk_multiplier_for(mutation_move: float) -> float:
	# The ONE walking composition, used by the live value above AND by the
	# mutation card previews for a HYPOTHETICAL mutation walking factor: the
	# active walking blessing (Swift Sands) and the temporary walking perks
	# under MAX_WALK_MULTIPLIER, exactly as gameplay applies them. Read-only:
	# no blessing, burst, timer or rank is touched.
	# Temporary perks are ADDED to each other (Soul Harvest's x1.25 is +0.25,
	# an active Backpedal adds its bonus), then applied once to the base and
	# capped: with Soul Harvest alone this is exactly base x soul_mult as
	# before; a value already above the cap from blessing/identity is kept.
	var clean := mutation_move if is_finite(mutation_move) and mutation_move > 0.0 else 1.0
	# The permanent skill tree walking total is part of the base (exactly once).
	var base := blessing_move_multiplier * clean * meta_walk_multiplier
	# CARDLESS TRAITS: the traits' ONE walking factor (their values already
	# added), part of the base like the skill tree; skipped when neutral so a
	# run without a trait stays bit-exact.
	var trait_walk := get_trait_walk_factor()
	if trait_walk != 1.0:
		base *= trait_walk
	var extra := 0.0
	if soul_buff_remaining > 0.0 and soul_buff_multiplier > 1.0:
		extra += soul_buff_multiplier - 1.0
	if is_backpedal_active():
		extra += backpedal_bonus
	if extra > 0.0:
		return minf(base * (1.0 + extra), maxf(base, MAX_WALK_MULTIPLIER))
	return base


func walk_speed_for(mutation_move: float) -> float:
	# The current walking speed this Player WOULD have with that mutation
	# walking factor (see walk_multiplier_for). Read-only.
	return movement_speed * walk_multiplier_for(mutation_move)


# ---------------------------------------------------------- soul harvest --

func register_scythe_kill() -> bool:
	# One ACCEPTED scythe kill (CombatController guards duplicates). Returns
	# true when this kill started/refreshed the buff. Without Soul Harvest it
	# counts nothing, so taking the card later starts from zero.
	var stats := upgrades.get_stats()
	if stats.soul_harvest_every <= 0:
		return false
	soul_kills_counted += 1
	soul_kill_counter += 1
	if soul_kill_counter < stats.soul_harvest_every:
		return false
	soul_kill_counter = 0
	soul_procs += 1
	# Refresh (not stack): the latest proc's duration and multiplier.
	soul_buff_remaining = stats.soul_seconds
	soul_buff_multiplier = stats.soul_speed_mult
	GameAudio.play_sfx(&"sand_step_ready", 1.35)
	_refresh_body_visual()
	return true


func is_soul_harvest_active() -> bool:
	return soul_buff_remaining > 0.0


func _update_soul_harvest(delta: float) -> void:
	# Active time only (called after the combat_enabled gate).
	if soul_buff_remaining <= 0.0:
		return
	soul_buff_remaining = maxf(0.0, soul_buff_remaining - delta)
	if soul_buff_remaining <= 0.0:
		soul_buff_multiplier = 1.0
		_refresh_body_visual()


# ----------------------------------------------- character skill expansion --

func _next_action_id() -> int:
	# See ACTION IDS: unique, positive, increasing within this run's Player.
	action_serial += 1
	return action_serial


func _update_steady_hand(delta: float, move_direction: Vector3) -> void:
	# Active time only (called after the combat_enabled gate). See STEADY HAND.
	var stats := upgrades.get_stats()
	if stats.steady_hand_bonus <= 0.0:
		steady_charge = 0.0
		steady_ready = false
		return
	if move_direction.length_squared() > 0.0001 or move_phase != MovePhase.NORMAL:
		# Moving or a Sand Step phase discards the charge and the readiness.
		steady_charge = 0.0
		steady_ready = false
		return
	if steady_ready:
		return
	steady_charge = minf(STEADY_CHARGE_SECONDS, steady_charge + maxf(delta, 0.0))
	if steady_charge >= STEADY_CHARGE_SECONDS - 0.000001:
		steady_ready = true
		# The false -> true change only (ready steps return above): one
		# discreet cue, never a loop (see CHARACTER SKILL AUDIO).
		steady_ready_transitions += 1
		GameAudio.play_sfx(SkillAudio.STEADY_READY)


func is_steady_hand_ready() -> bool:
	return steady_ready and upgrades.get_stats().steady_hand_bonus > 0.0


func get_steady_hand_progress() -> float:
	# 0..1 of the stand-still charge (HUD).
	if steady_ready:
		return 1.0
	return clampf(steady_charge / STEADY_CHARGE_SECONDS, 0.0, 1.0)


static func is_backpedal_direction(move_direction: Vector3, aim_direction: Vector3) -> bool:
	# Backing away: the DESIRED ground movement lies within BACKPEDAL_MAX_ANGLE
	# of the opposite of the aim (horizontal plane).
	var move := Vector3(move_direction.x, 0.0, move_direction.z)
	var aim := Vector3(aim_direction.x, 0.0, aim_direction.z)
	if move.length_squared() < 0.0001 or aim.length_squared() < 0.0001:
		return false
	return move.normalized().dot(-aim.normalized()) >= cos(deg_to_rad(BACKPEDAL_MAX_ANGLE)) - 0.0001


func _try_start_backpedal(stats: WeaponStats, aim_direction: Vector3) -> bool:
	# A REGULAR trigger only (never the Double Blast follow-up). See BACKPEDAL.
	if stats.backpedal_speed_bonus <= 0.0 or backpedal_lock_remaining > 0.0 or move_phase != MovePhase.NORMAL:
		return false
	if not is_backpedal_direction(_step_move_direction, aim_direction):
		return false
	backpedal_remaining = BACKPEDAL_SECONDS
	backpedal_bonus = stats.backpedal_speed_bonus
	backpedal_lock_remaining = BACKPEDAL_LOCK_SECONDS
	backpedal_procs += 1
	return true


func _refresh_backpedal(move_direction: Vector3, aim_direction: Vector3) -> void:
	# Before this step's walking velocity: a step that does not back away
	# (forward, sideways, standing) ends the burst at once.
	if backpedal_remaining > 0.0 and not is_backpedal_direction(move_direction, aim_direction):
		_end_backpedal()


func _update_backpedal_timers(delta: float) -> void:
	# Active time only (called after the combat_enabled gate).
	var step := maxf(delta, 0.0)
	if backpedal_lock_remaining > 0.0:
		backpedal_lock_remaining = maxf(0.0, backpedal_lock_remaining - step)
	if backpedal_remaining > 0.0:
		backpedal_remaining = maxf(0.0, backpedal_remaining - step)
		if backpedal_remaining <= 0.0:
			_end_backpedal()


func _end_backpedal() -> void:
	backpedal_remaining = 0.0
	backpedal_bonus = 0.0


func is_backpedal_active() -> bool:
	# Walking bonus only while armed and the player may act (a disarmed
	# player, e.g. in the secured finale, gets no burst).
	return backpedal_remaining > 0.0 and backpedal_bonus > 0.0 and combat_enabled


func register_harvest_swing(direct_targets: int, empowered: bool) -> bool:
	# CombatController.perform_melee, once per swing. Returns true when this
	# swing stored the (single) charge. See HARVEST SWING.
	if upgrades.get_stats().harvest_swing_bonus <= 0.0 or empowered or harvest_ready:
		return false
	if direct_targets < HARVEST_MIN_TARGETS:
		return false
	harvest_ready = true
	harvest_charges_stored += 1
	# One short charge cue per stored charge (inside the armed swing step).
	GameAudio.play_sfx(SkillAudio.HARVEST_CHARGE)
	return true


func is_harvest_swing_ready() -> bool:
	return harvest_ready and upgrades.get_stats().harvest_swing_bonus > 0.0


func get_attack_interval_floor() -> float:
	# The existing floor of WeaponStats: the weapon's own minimum and the
	# absolute hard minimum, whichever is larger.
	return maxf(weapon.minimum_interval, WeaponStats.HARD_MIN_INTERVAL)


func get_attack_interval(stats: WeaponStats = null) -> float:
	# The cooldown one attack starts. BlessingState.blessed_interval() is
	# the shared formula (also used by the reward card preview).
	# CARDLESS TRAITS (Berserker): the live attack-rate factor (from the bound
	# RunState's CURRENT health, recomputed for every attack, so healing
	# reverses it at once) multiplies the blessing's rate ONCE, so the final
	# interval is interval / (blessing x (1 + bonus)), never below the
	# weapon's existing floor. Bit-exact without such a trait.
	if stats == null:
		stats = upgrades.get_stats()
	var rate := blessing_attack_rate_multiplier
	var trait_rate := get_trait_attack_rate_factor()
	if trait_rate != 1.0:
		rate *= trait_rate
	return BlessingState.blessed_interval(stats.interval, rate, get_attack_interval_floor())


func get_upgrade_rank(id: StringName) -> int:
	return upgrades.get_rank(id)


func get_hot_barrel_shots_left() -> int:
	# -1 without Hot Barrel; 0 means "the next valid trigger is hot".
	var every := upgrades.get_stats().hot_barrel_every
	if every <= 0:
		return -1
	return maxi(0, every - hot_barrel_counter - 1)


func get_whirlwind_swings_left() -> int:
	# -1 without Whirlwind; 0 means "the next swing is a Whirlwind".
	var every := upgrades.get_stats().whirlwind_every
	if every <= 0:
		return -1
	return maxi(0, every - swing_counter - 1)


func apply_upgrade(id: StringName) -> bool:
	# UI checks are not enough: validate at the gameplay boundary as well.
	# UpgradeState.apply() re-checks pool, cap, prerequisites and effect;
	# only a successful rank change lets the run consume a pending level-up.
	var had_dash := has_dash()
	if not upgrades.apply(id):
		return false
	if not had_dash and has_dash():
		# Unlocking Sand Step makes it ready immediately.
		dash_cooldown_remaining = 0.0
	# (A shorter Whirlwind period needs no counter fix: the ">=" test in
	# _perform_attack simply makes the next swing the Whirlwind.)
	return true


func _get_aim_direction(mouse_position: Vector2) -> Vector3:
	# Project a camera ray onto the horizontal plane through capsule centers.
	# This compensates for the tilted orthographic view while keeping every
	# shot horizontal. The same direction drives the scythe's angular hit test.
	if _gun_motion != null:
		_gun_motion.cursor_target = Vector3.INF
	var camera := get_viewport().get_camera_3d()
	if camera == null:
		return Vector3.ZERO
	var origin := global_position + Vector3.UP * 0.9
	var target = Plane(Vector3.UP, origin.y).intersects_ray(
		camera.project_ray_origin(mouse_position), camera.project_ray_normal(mouse_position)
	)
	if target == null:
		return Vector3.ZERO
	if _gun_motion != null:
		_gun_motion.cursor_target = target
	var direction: Vector3 = target - origin
	direction.y = 0.0
	return direction.normalized() if direction.length_squared() >= 0.001 else Vector3.ZERO
