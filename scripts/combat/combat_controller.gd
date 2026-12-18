class_name CombatController
extends Node

# ---------------------------------------------------------------------------
# CombatController: world-space attack resolution and the ONE contact-hit
# judging path of a run. Created and wired by the Arena.
#
# OWNS
#   - projectile creation (Player.shot_requested) with the live-bullet bound
#   - melee resolution (Player.melee_requested): one sector test per living
#     enemy per swing, bleed and knockback (same maths as MeleeArc)
#   - the contact poll and _try_contact_hit() (the ONE player judge, see
#     PLAYER HIT JUDGE): Sand Step protection, the explicit frozen attack
#     profile, global immunity / HP / infection via RunState.apply_player_hit(),
#     and the immediate hit feedback (sound, HUD flash, rumble)
#   - hazard requests from enemies (forwarded to HazardField when the flow
#     accepts same-frame events)
#   - clearing transient actors for an area swap (no death, no XP, no drops)
#   - WEAPON DEATH PROCS of accepted kills (on_kill_accepted, called by the
#     Arena's kill pipeline AFTER its duplicate guard): Soul Harvest counting
#     and the bounded Bleeding Edge spread queue (scripts/combat/
#     bleed_spread.gd, advanced once per PLAYING physics step). The killing
#     DamageSource kind decides; secondary kills (inherited bleed, Heavy
#     Impact) never start a proc, so nothing chains. Every queued proc copies
#     the victim's frozen DeathContext (combat lifecycle, death_context_of: id and
#     death point at the lethal hit; never the node), so a corpse moved or
#     freed later can never move a spread or a Powder Mark explosion. The
#     frozen killing kind is authoritative too: a listener rewriting the
#     legacy Enemy.death_cause after a genuine death changes no proc and no
#     Arena kill classification. The CALLER grants proc permission explicitly
#     (on_kill_accepted procs_permitted, default true): the Arena's enemy-interactions
#     enemy-field branch passes false, so such a death is cleanup only
#     (claim consumed, residual bleed released, Powder Mark removed without
#     a blast) whatever its frozen killing kind.
#     Queued Powder Mark explosions and HazardField requests (the Bloated
#     death puddle) each use their OWN DeferredEffectQueue instance
#     (scripts/combat/deferred_effect_queue.gd): separate caps, budgets and
#     order; the Arena's kill dedupe (XP, drops, Coins, mastery,
#     achievements, Ultimate charge) stays in the Arena, outside any queue.
#   - the CHARACTER SKILL EXPANSION effects, each a bounded run-owned model
#     advanced in the same PLAYING physics step as the spread queue and
#     cleared with the area (clear_transient_actors) and the secured finale
#     (cancel_pending_effects):
#       powder_marks  Powder Mark counting/marks/explosion queue
#                     (scripts/combat/powder_marks.gd)
#       shrapnel      Shrapnel Charge ground shards (shrapnel_field.gd)
#       blood_trail   Blood Path dash contact and trail (blood_trail.gd)
#     plus Harvest Swing counting in perform_melee (distinct DIRECT targets
#     of ONE swing, reported to the Player). Their damage uses
#     Enemy.take_attributed_hit with its own secondary DamageSource kind, so
#     every kill still goes through the Arena's ONE kill pipeline.
#   - CHARACTER SKILL AUDIO routing (skill_audio, scripts/audio/
#     character_skill_audio.gd): the effect models emit signals for their
#     SUCCESSFUL events (mark set, blast resolved, shard dropped/struck, trail
#     activated); this controller reports them, plus ONE Bleeding Edge
#     application cue per swing with >= 1 accepted application
#     (Enemy.apply_bleed == true) and ONE quieter inherited cue per step in
#     which the spread queue really transferred bleed. Bleed ticks, Blood
#     Path extensions, renewals, enqueues, overflows and refused drops report
#     nothing. Audio never changes damage, timing, caps or procs; the router
#     is cleared with the area and the secured finale like the models.
#   - GUNSLINGER PIXEL FX (pixel_fx, scripts/presentation/gunslinger_pixel_fx.gd;
#     presentation only, silent): its child renderer. Fed with
#       owned bullets   spawn_bullet registers every ACCEPTED owned bullet
#       muzzle          Player.trigger_fired of an owned trigger, only when
#                       that trigger's attack id had >= 1 accepted bullet
#                       (one per trigger, never per pellet; a capped or
#                       refused trigger shows none)
#       hits / sparks   bullet.gd on_pixel_contact / on_pixel_ricochet (REAL
#                       contacts and redirects of owned bullets)
#       blasts          PowderMarks.blast_shown (a RESOLVED explosion)
#     advanced with the PLAYING physics step (advance_effects) and cleared
#     with the area, the secured finale and the run result.
#   - SCATTERGUNNER PIXEL FX (scatter_fx, scripts/presentation/
#     scattergunner_pixel_fx.gd; presentation only, silent): a second child
#     renderer with its own atlas, fed with
#       owned pellets   spawn_bullet registers every ACCEPTED owned pellet
#       muzzle          ONE per accepted volley: the primary through
#                       Player.trigger_fired, the real delayed Double Blast
#                       volley through Player.follow_up_fired (never
#                       trigger_fired). The gate is the IDENTITY of the
#                       volley's own payload object (_accepted_volley_id, set
#                       by spawn_bullet): a primary and its follow-up share
#                       one attack id, so the attack id alone would draw a
#                       ghost muzzle for a follow-up whose pellets were ALL
#                       refused at the bullet cap
#       hits            bullet.gd on_scatter_contact (REAL contacts)
#       Heavy Impact    ImpactContext.note_collision of a styled context
#                       (Enemy._try_impact, after a CLAIM_OK impact's damage),
#                       plus the decorative heavy_impact_collision cue through
#                       skill_audio (one request per physics frame, flow gate)
#       shards          the live ShrapnelField records (sprites) and
#                       ShrapnelField.shard_hit_at (strike accent)
#       Backpedal       Player.backpedal_procs growth (polled by the renderer)
#     advanced, cleared and freed exactly like pixel_fx.
#   - DESERT REAPER PIXEL FX (reaper_fx, scripts/presentation/
#     reaper_pixel_fx.gd; presentation only, silent): a third child renderer
#     with its own atlas and pooled ground-sector slots, fed with
#       swing        perform_melee of an OWNED swing (ReaperArt.owns: the
#                    Player's scythe stamp) that is NOT a Titan Scythe swing:
#                    the real centre / aim / reach / arc (Whirlwind = 360) and
#                    a CONSUMED Harvest charge, in the same call that resolves
#                    the damage. Unstyled payloads keep the original
#                    MeleeSlash node; so does a Titan swing unless
#                    the run's Titan Scythe effect presents it (Ultimate pixel effects:
#                    titan_swing_sink, an open cut arc instead of the sector)
#       bleed        each ACCEPTED primary application of an owned swing
#                    (Enemy.apply_bleed == true; never a refused one)
#       transfer     BleedSpread.transfer_observer: each ACCEPTED inherited
#                    transfer, after the recipient took it
#       Sand Step    every Player.dash_step (before the Blood Path gate)
#       polled       Soul Harvest activations, the stored Harvest charge
#     advanced, cleared and freed exactly like pixel_fx. Blood Path strips stay
#     owned by BloodTrail (pixel band material, see blood_trail.gd VISUALS).
#   - ENEMY SPECIALIST PIXEL FX: owned by each Jackal / Vulture /
#     Scorpion (scripts/presentation/enemy_specialist_pixel_fx.gd); this
#     controller only clears them with the other attack presentation (group
#     call in clear_attack_presentation: result, travel, secured finale).
#   - DUNE ABOMINATION PIXEL FX: owned by the Abomination itself
#     (scripts/presentation/abomination_pixel_fx.gd); cleared by the same
#     group call. Grave Quake views belong to their hazard nodes.
#   - HOSTILE PROJECTILES (Bloated poison spit; hostile, scripts/combat/
#     hostile_projectiles.gd): the run-owned pool (12 spit nodes) and the
#     run-wide warning budget (2) of the Bloated poison spit, bound to every
#     enemy that asks (track_enemy -> bind_hostile_projectiles, before it
#     enters the tree). Advanced ONLY by the Arena's PLAYING physics step
#     (advance_hostile, after the passives), cleared on AREA_TRAVEL and the
#     area swap (cancel_hostile_for_travel / clear_transient_actors), closed
#     for good on SECURED / RESULT (close_hostile_attacks). A spit's physical
#     player contact reaches THIS controller's one judge (judge_hostile_hit
#     -> _try_contact_hit): protections, immunity, cures first, exactly like
#     a bite. Scrap Guardian shields are its interceptor (set by the Arena).
#   - WALKER FLESH PROJECTILES (flesh throw; flesh_hostile, a SECOND,
#     configured HostileProjectiles instance "FleshProjectiles",
#     docs/ARCHITECTURE.md "Walker flesh throw"): 2 warnings / 6 flights / 4 puffs, 4 start
#     rays per step, pooled warning art. Bound to every tracked enemy
#     (track_enemy -> bind_flesh_projectiles, before it enters the tree; only
#     an actor with a FleshThrowAttack module, the Walker, uses it). Separate
#     from the poison pool so neither can starve the other (open totals: 12
#     poison + 6 flesh flights). EXACTLY the same lifecycle as the poison pool:
#     advance_hostile steps BOTH after the same passive step (shields already
#     moved), the interceptor is handed to BOTH, travel clears / secured /
#     RESULT close BOTH. A flesh ball's physical player contact reaches THIS
#     controller's one judge through judge_flesh_hit -> _try_contact_hit with
#     the BALL as the source (its frozen context decides can_infect: an
#     explicit infects = false is refused before register_hit / cures); the
#     Walker's own body contact stays migrated (never re-enabled). ONE
#     JUDGEMENT PER FLIGHT: the flesh pool opens exactly one offer per ball
#     flight and the ball's can_infect() CLAIMS it on the first question in
#     _try_contact_hit, i.e. before register_hit, cures, feedback and
#     hit_accepted (SpitProjectile ONE-SHOT JUDGE OFFER). A listener that
#     clears the immunity and calls judge_flesh_hit with the same ball again
#     is refused like any other non-infecting source: one hit per flight.
#     This judge stays the one path; nothing here is copied.
#   - ENEMY MELEE (enemy_melee, scripts/combat/
#     enemy_melee_service.gd, docs/ARCHITECTURE.md "Enemy melee"): the run-owned slot budget
#     (6), pooled warnings and hit resolver of the Walker / Runner / Tank /
#     Scarab strikes, bound to every tracked enemy (track_enemy ->
#     bind_enemy_melee, before it enters the tree; only actors with a
#     MeleeAttack module use it). Resolved at the START of poll_contact_hits,
#     i.e. in the Arena's PLAYING step AFTER the cure pickups; each candidate
#     reaches THIS controller's one judge with its FROZEN AttackContext
#     (judge_melee_hit -> _try_contact_hit(source, attack)). Cleared with the
#     hostile projectiles on travel (cancel_hostile_for_travel) and closed with
#     them on SECURED / RESULT (close_hostile_attacks).
#   - ENEMY INTERACTIONS (enemy_interactions, scripts/combat/
#     enemy_interactions.gd, docs/ARCHITECTURE.md "Enemy interactions"): the
#     run's ONE active gameplay clock (tick at the START of advance_effects,
#     bound to every tracked enemy for the 5 s assist), the FREEZING of every
#     opted-in hazard request inside _on_hazard_requested /
#     _on_shaped_hazard_requested (Bloated death poison, selected boss ground
#     attacks; a refused poison follow-up creates NO field), and the bounded,
#     fair enemy target work of ACTIVE opted-in pieces (resolve at the END of
#     advance_effects, behind the flow gate). Cleared with the hostile pools on
#     travel (new epoch), closed with them on SECURED / RESULT. The player
#     contact of every hazard is untouched (the one judge, the piece's own
#     player hit profile).
#   - WEAPON DEATH PRESENTATION (weapon_death_fx, scripts/presentation/
#     weapon_death_fx.gd, docs/ARCHITECTURE.md "Weapon-dependent death
#     presentation"; presentation only, silent): the run's ONE bounded pooled
#     renderer of the pistol / shotgun / scythe deaths of ordinary base
#     Walkers. Its admission is bound to every tracked enemy (track_enemy ->
#     bind_weapon_death, before it enters the tree) and is called ONLY by the
#     enemy's own lethal transaction, before `defeated`, with value-only
#     requests from the frozen DeathContext. perform_melee freezes ONE
#     DeathVisualHint per real swing (weapon key, attack id, aim, swing
#     centre) and hands it to every NORMAL-shape MELEE hit of that swing
#     (Enemy.take_attributed_visual_hit: the SAME legacy transaction). Advanced
#     with the PLAYING physics step (advance_effects), cleared on travel entry /
#     the area swap / the result / the secured finale (clear_attack_presentation,
#     cancel_hostile_for_travel) and closed for the rest of the run on SECURED /
#     RESULT (close_hostile_attacks). It never decides damage, death, procs,
#     rewards or loot.
# DOES NOT OWN
#   - flow transitions (it only reads RunFlow) and the run result: an accepted
#     hit is reported through hit_accepted; the Arena interrupts channels and
#     decides a fatal result
#   - kills, XP and drops (the Arena's kill pipeline receives `defeated`)
#
# CONTACT HITS
#   Sand Step protection postpones contacts; so does an Ultimate-owned
#   protection (Player.is_ultimate_protected(): Last Harvest's whole dash
#   sequence). This judge is the ONE damage entry of the player: enemy and
#   boss contacts AND ground hazards all arrive here (poll and
#   _try_contact_hit), so both protections cover every real path. Otherwise
#   a contact is an accepted hit unless the 2 s global immunity runs. Several zombies touching
#   in the same physics step count once: the first accepted hit starts the
#   immunity synchronously. body_entered is only a diagnostic, because Godot
#   emits it before _physics_process; the poll judges every overlap after the
#   cure pickups of the same step (see Arena SIMULTANEOUS EVENTS).
#   EXPLICIT ATTACKS (enemy melee): _try_contact_hit(source, attack) with a
#   frozen ENEMY AttackContext (an enemy melee strike) asks the source for
#   nothing else; instead the context must carry an effective profile
#   (affects_player(); a no-op profile is refused before ANY side effect: no
#   debug guard, model decision, cure, infection or feedback), belong to this source, and
#   the source must confirm the exact context is still live and OPEN the
#   offer (begin_melee_judgement -> is_melee_strike_live: context, hit window,
#   held slot, no accepted hit, live service, not queued for deletion; the
#   offer is then IN FLIGHT and any reentrant judge call for it is refused).
#   Everything after that is the SAME judge. ATOMIC ACCEPTANCE: right after
#   the model accepts, the source's combo ledger is marked
#   (_close_melee_offer -> end_melee_judgement), BEFORE the cure / HUD /
#   audio / rumble feedback and hit_accepted, so a listener that clears the
#   immunity and calls judge_melee_hit again gets no second hit from the same
#   combo. Every refusal after the offer opened (protections, debug guard,
#   immunity, ended run) closes it without marking anything.
#   (Player health: the melee strike's frozen profile decides, not an "infects
#   true or refused" rule; see PLAYER HIT JUDGE.)
#
# PLAYER HIT JUDGE (player health, every hostile source; docs/ARCHITECTURE.md
# "Player health and the hostile hit profile")
#   Every hostile hit carries an EXPLICIT frozen AttackContext profile
#   (hp_damage in player HP + infects), frozen when its attack began:
#     melee strike   handed in by the melee service (judge_melee_hit)
#     every other    the source's OWN answer, current_player_attack():
#                    a Jackal CHARGE, a Vulture dive / Scorpion eruption
#                    STRIKE, a boss CHARGE sweep (Abomination, Saint), a
#                    hostile ball's claimed one-shot offer (spit / flesh), an
#                    ACTIVE hazard field (puddle, slam, pulse, pool, quake,
#                    Pursuer pieces)
#   A source without that query, without a live attack, or with a profile
#   that does nothing (0 HP and infects false) is HARMLESS: refused before any
#   side effect (harmless_contacts_refused; migrated_contacts_refused for a
#   melee actor). Plain contact with ANY enemy body (idle, walking,
#   recovering, stunned, dead; never-bound sandbox actors included) never
#   harms or infects: there is no legacy contact fallback any more.
#   ORDER: flow, live source, live attack window, geometry (the poll / the
#   resolver / the pool), Sand Step / Ultimate protection, debug guard, then
#   ONE model decision RunState.apply_player_hit(hp_damage, infects): global
#   2 s immunity (covers HP and infection; arrival protection and the Oasis /
#   identity Ward feed the same immunity), HP damage, lethal priority, then
#   the legacy infection / Cure rules for an infecting hit only. After an
#   ACCEPTED decision the attack's ledger is marked (melee combo,
#   commit_player_hit of a charge / strike / boss sweep) BEFORE feedback,
#   audio, HUD and hit_accepted, so a reentrant listener can never take a
#   second hit from the same attack. hp_damage > 0 with infects = false is a
#   REAL damaging hit (never refused for !infects). Hazards have no ledger:
#   standing in an ACTIVE field may hit again only after the immunity ended
#   (never once per frame, never a stored late proposal).
# ---------------------------------------------------------------------------

# An ACCEPTED hit after its own feedback was played. result is a
# RunState.HIT_* code; source is the enemy or hazard node.
signal hit_accepted(result: StringName, source: Node3D)

const BULLET_SCENE := preload("res://scenes/combat/bullet.tscn")
const MELEE_SLASH := preload("res://scripts/combat/melee_slash.gd")
const DamageSource := preload("res://scripts/combat/damage_source.gd")
const DeathContext := preload("res://scripts/combat/death_context.gd")
const BleedSpread := preload("res://scripts/combat/bleed_spread.gd")
const PowderMarks := preload("res://scripts/combat/powder_marks.gd")
const ShrapnelField := preload("res://scripts/combat/shrapnel_field.gd")
const BloodTrail := preload("res://scripts/combat/blood_trail.gd")
const SkillAudio := preload("res://scripts/audio/character_skill_audio.gd")
const GunslingerArt := preload("res://scripts/presentation/gunslinger_pixel_art.gd")
const GunslingerFx := preload("res://scripts/presentation/gunslinger_pixel_fx.gd")
const ScatterArt := preload("res://scripts/presentation/scattergunner_pixel_art.gd")
const ScatterFx := preload("res://scripts/presentation/scattergunner_pixel_fx.gd")
const ReaperArt := preload("res://scripts/presentation/reaper_pixel_art.gd")
const ReaperFx := preload("res://scripts/presentation/reaper_pixel_fx.gd")
const SpecialistFx := preload("res://scripts/presentation/enemy_specialist_pixel_fx.gd")
const AbominationFx := preload("res://scripts/presentation/abomination_pixel_fx.gd")
const SaintFx := preload("res://scripts/presentation/saint_pixel_fx.gd")
# Charge tracking: the fan group and the tracked-charger group.
const ChargeFanView := preload("res://scripts/presentation/charge_fan_view.gd")
const ChargeTracking := preload("res://scripts/enemies/ai/charge_tracking.gd")
const HostileProjectilesScript := preload("res://scripts/combat/hostile_projectiles.gd")
const EnemyMeleeServiceScript := preload("res://scripts/combat/enemy_melee_service.gd")
const AttackContext := preload("res://scripts/combat/attack_context.gd")
# ENEMY INTERACTIONS: the run-owned enemy-field service.
const EnemyInteractionsScript := preload("res://scripts/combat/enemy_interactions.gd")
# WEAPON DEATH PRESENTATION (see the header).
const WeaponDeathFx := preload("res://scripts/presentation/weapon_death_fx.gd")
const DeathVisualHint := preload("res://scripts/combat/death_visual_hint.gd")
# WALKER FLESH PROJECTILES budgets (see the header; bounded again by the pool).
const FLESH_WARNINGS := 2
const FLESH_PROJECTILES := 6
const FLESH_PUFFS := 4
const FLESH_START_RAYS_PER_STEP := 4
# Absolute bound on live projectiles. Normal play stays far below it (a maxed
# pistol fan peaks near 100); it only guards against runaway data.
const MAX_LIVE_BULLETS := 256
# Pitch of the hit cue for a hit that shortens a running infection; a new
# infection uses the normal pitch, so the two are easy to tell apart.
const WORSENED_HIT_PITCH := 0.8
# Pitch of the plain impact cue of a damage-only hit (player health): the existing
# enemy_hit sound, lowered, so it never sounds like the infection cue.
const DAMAGE_HIT_PITCH := 0.62

var flow: RunFlow
var run_state: RunState
var player: Node3D
var enemies: Node3D
var bullets: Node3D
var effects: Node3D
var hazards: Node3D
var hud: Control
# Optional developer guard (DebugHooks); null in every normal run.
var debug_guard: RefCounted

# Diagnostics (validation and the debug inspector; never read by gameplay).
var protected_contacts: int = 0
var ultimate_protected_contacts: int = 0
var immune_contacts: int = 0
var hazard_hits: int = 0
var hazard_requests_ignored: int = 0
var bullets_spawned: int = 0
var melee_swings: int = 0
var death_procs_handled: int = 0
var soul_kills_reported: int = 0
# Enemy interactions (on_kill_accepted PROC PERMISSION): claimed deaths whose caller
# withheld every proc (cleanup only), and how many of them released a
# residual bleed without spreading it.
var death_procs_withheld: int = 0
var bleed_residue_released: int = 0

# Bleeding Edge death spread (run-owned, bounded; see bleed_spread.gd).
var bleed_spread := BleedSpread.new()
# Character Skill Expansion effects (run-owned, bounded; see the header).
var powder_marks := PowderMarks.new()
var shrapnel := ShrapnelField.new()
var blood_trail := BloodTrail.new()
var harvest_swings_counted: int = 0
# Character Skill Audio router (run-owned, see the header). Its sink is the
# GameAudio voice pool; diagnostics count accepted applications per swing.
var skill_audio := SkillAudio.new()
var bleed_applications_accepted: int = 0
var bleed_applications_silent: int = 0
# DIRECT WEAPON HITS (Ultimates and the permanent economy): every real
# bullet/pellet strike (bullet.gd -> note_direct_hit) and every NORMAL-shape
# melee hit. The run's UltimateController reads qualifying_direct_hits (hits
# on targets that are not explicitly excluded, DamageSource REWARD
# PROVENANCE) once per PLAYING physics step for the qualified combat seconds
# and receives each bullet hit through the optional direct_hit_sink (Dragon
# Breath ignition). Ultimate, burn, bleed, blast, shard, trail and impact
# damage never count here.
var direct_hits: int = 0
var qualifying_direct_hits: int = 0
var direct_hit_sink: Callable = Callable()
# ULTIMATE PRESENTATION SINKS (Ultimate pixel effects; both set only by the UltimateController
# of a run with an equipped Ultimate, both invalid otherwise):
#   ultimate_shot_sink   func(bullet, origin, direction, payload): every
#                        ACCEPTED bullet right after it entered the tree
#   titan_swing_sink     func(center, direction, reach, arc, whirlwind) -> bool:
#                        a Titan Scythe swing's REAL enlarged shape; true = the
#                        Ultimate drew its own open cut arc, so no MeleeSlash
#                        sector is created for that swing
var ultimate_shot_sink: Callable = Callable()
var titan_swing_sink: Callable = Callable()
var titan_swings_presented: int = 0
var titan_bonus_hits: int = 0
var titan_only_hits: int = 0
# Gunslinger pixel presentation (see the header); null before setup().
var pixel_fx: GunslingerFx = null
# Attack id of the latest trigger with an ACCEPTED bullet (muzzle gate).
var _accepted_attack_id: int = 0
# Scattergunner pixel presentation (see the header); null before setup().
var scatter_fx: ScatterFx = null
# Instance id of the payload of the latest volley with an ACCEPTED pellet
# (per-volley muzzle gate; consumed by the muzzle it allows).
var _accepted_volley_id: int = 0
# Diagnostics (tests; gameplay never reads them).
var scatter_muzzles_refused: int = 0
var impact_collisions_shown: int = 0
# Desert Reaper pixel presentation (see the header); null before setup().
var reaper_fx: ReaperFx = null
# Diagnostics (tests; gameplay never reads them).
var reaper_swings_shown: int = 0
var legacy_slashes: int = 0
var reaper_transfers_noted: int = 0
# Hostile projectiles (see the header); null before setup().
var hostile: Node = null
var hostile_judged: int = 0
# Walker flesh projectiles (see the header); null before setup().
var flesh_hostile: Node = null
var flesh_judged: int = 0
# Enemy melee service (see the header); null before setup().
var enemy_melee: Node = null
var enemy_melee_judged: int = 0
var enemy_melee_refused_flag: int = 0
var migrated_contacts_refused: int = 0
# PLAYER HIT JUDGE diagnostics (player health; tests and the inspector only).
var harmless_contacts_refused: int = 0
var accepted_hits: int = 0
var infecting_hits: int = 0
var damage_only_hits: int = 0
var hp_damage_dealt: float = 0.0
# Character base stats: the HP actually subtracted after armour (diagnostics only).
var hp_damage_applied: float = 0.0
# ENEMY INTERACTIONS (see the header): the clock, request freezing
# and bounded enemy target work of opted-in enemy fields. Its diagnostics
# are its own snapshot() (snapshot() below keeps its key set).
var enemy_interactions := EnemyInteractionsScript.new()
# Death-poison follow-ups refused by the chain budget (no field at all).
var hazard_requests_suppressed: int = 0
# Weapon death presentation: the run's weapon death renderer (see the header) and the number of
# real swings that froze a visual hint (diagnostics).
var weapon_death_fx: WeaponDeathFx = null
var melee_visual_hints: int = 0


func _init() -> void:
	skill_audio.sink = GameAudio.play_sfx
	powder_marks.mark_applied.connect(_on_powder_mark_applied)
	powder_marks.blast_executed.connect(_on_powder_blast_executed)
	powder_marks.blast_shown.connect(_on_powder_blast_shown)
	shrapnel.shard_dropped.connect(_on_shard_dropped)
	shrapnel.shard_struck.connect(_on_shard_struck)
	shrapnel.shard_hit_at.connect(_on_shard_hit_at)
	blood_trail.trail_activated.connect(_on_trail_activated)


func setup(run_flow: RunFlow, state: RunState, actor: Node3D, enemy_root: Node3D,
		bullet_root: Node3D, effect_root: Node3D, hazard_field: Node3D, run_hud: Control) -> void:
	flow = run_flow
	run_state = state
	player = actor
	enemies = enemy_root
	bullets = bullet_root
	effects = effect_root
	hazards = hazard_field
	hud = run_hud
	enemy_interactions.setup(run_flow, hazard_field, actor)
	player.shot_requested.connect(spawn_bullet)
	player.melee_requested.connect(perform_melee)
	if player.has_signal(&"dash_step"):
		player.connect(&"dash_step", on_dash_step)
	pixel_fx = GunslingerFx.new()
	pixel_fx.name = "GunslingerPixelFx"
	add_child(pixel_fx)
	pixel_fx.setup(player)
	scatter_fx = ScatterFx.new()
	scatter_fx.name = "ScattergunnerPixelFx"
	add_child(scatter_fx)
	scatter_fx.setup(player, shrapnel)
	reaper_fx = ReaperFx.new()
	reaper_fx.name = "ReaperPixelFx"
	add_child(reaper_fx)
	reaper_fx.setup(player)
	# Weapon death presentation: the weapon death renderer (bounded pool, prewarmed here).
	weapon_death_fx = WeaponDeathFx.new()
	weapon_death_fx.name = "WeaponDeathFx"
	add_child(weapon_death_fx)
	weapon_death_fx.setup(run_flow)
	bleed_spread.transfer_observer = _on_bleed_transfer
	if player.has_signal(&"trigger_fired"):
		player.connect(&"trigger_fired", _on_trigger_fired)
	if player.has_signal(&"follow_up_fired"):
		player.connect(&"follow_up_fired", _on_follow_up_fired)
	hostile = HostileProjectilesScript.new()
	hostile.name = "HostileProjectiles"
	add_child(hostile)
	hostile.call(&"setup", run_flow, actor, judge_hostile_hit)
	# The flesh pool is configured BEFORE its setup creates any slot.
	flesh_hostile = HostileProjectilesScript.new()
	flesh_hostile.name = "FleshProjectiles"
	flesh_hostile.call(&"configure_pool", &"flesh", FLESH_PROJECTILES, FLESH_WARNINGS, FLESH_PUFFS,
		FLESH_START_RAYS_PER_STEP, &"cancel_flesh_warning", &"is_flesh_warning_running", &"flesh_flight", true)
	add_child(flesh_hostile)
	flesh_hostile.call(&"setup", run_flow, actor, judge_flesh_hit)
	enemy_melee = EnemyMeleeServiceScript.new()
	enemy_melee.name = "EnemyMelee"
	add_child(enemy_melee)
	enemy_melee.call(&"setup", run_flow, actor, judge_melee_hit)


func track_enemy(enemy: Node3D) -> void:
	# Called for every enemy the SpawnDirector announces, BEFORE it enters the
	# tree. The enemy's instance ID travels with its hazard requests, so
	# HazardField can ignore a duplicate from one death. An enemy with a
	# ranged module (the Bloated spit) gets the run's hostile projectile pool;
	# every enemy is offered the melee service (only a MeleeAttack module
	# uses it, see enemy.gd ENEMY MELEE).
	if hostile != null and enemy.has_method(&"bind_hostile_projectiles"):
		enemy.call(&"bind_hostile_projectiles", hostile)
	# Every enemy is offered the flesh pool too; only a FleshThrowAttack module
	# (the Walker) uses it (enemy.gd WALKER FLESH THROW).
	if flesh_hostile != null and enemy.has_method(&"bind_flesh_projectiles"):
		enemy.call(&"bind_flesh_projectiles", flesh_hostile)
	if enemy_melee != null and enemy.has_method(&"bind_enemy_melee"):
		enemy.call(&"bind_enemy_melee", enemy_melee)
	# Enemy interactions: the run's ONE active gameplay clock (assist window).
	if enemy.has_method(&"bind_interaction_clock"):
		enemy.call(&"bind_interaction_clock", enemy_interactions)
	# Weapon death presentation: the weapon death renderer's admission (only an ordinary base
	# Walker's selected lethal hit ever calls it; see enemy.gd).
	if weapon_death_fx != null and enemy.has_method(&"bind_weapon_death"):
		enemy.call(&"bind_weapon_death", weapon_death_fx.admit)
	enemy.player_touched.connect(_on_player_touched)
	enemy.hazard_requested.connect(_on_hazard_requested.bind(enemy.get_instance_id()))
	if enemy.has_signal(&"shaped_hazard_requested"):
		enemy.connect(&"shaped_hazard_requested", _on_shaped_hazard_requested.bind(enemy.get_instance_id()))
	# Charge tracking, Phase 2: only the Dune Abomination script declares it (escalated
	# slam orbit columns); every other enemy has no such signal.
	if enemy.has_signal(&"orbit_hazard_requested"):
		enemy.connect(&"orbit_hazard_requested", _on_orbit_hazard_requested.bind(enemy.get_instance_id()))


# ------------------------------------------------------------- attacks --

func spawn_bullet(origin: Vector3, direction: Vector3, payload: AttackPayload, critical: bool) -> void:
	if not flow.is_playing():
		return
	if bullets.get_child_count() >= MAX_LIVE_BULLETS:
		return
	# configure() copies the payload snapshot (damage, speed, lifetime,
	# pierce/ricochet budgets) before the bullet enters the tree.
	var bullet := BULLET_SCENE.instantiate()
	bullet.direction = direction
	# Fixed origin for Predatory Hunger's per-target distance (bullet.gd).
	bullet.attack_origin = origin
	# The third argument names the shooter in the bullet's frozen AttackContext
	# (metadata only; projectile foundation).
	bullet.configure(payload, critical, player.get_instance_id())
	# Distance modifiers and max reach are still actor-centred. Subtract the
	# distance already covered to the muzzle, also for off-axis pellets.
	if payload != null and payload.shooter_eye.is_finite():
		bullet.attack_origin = payload.shooter_eye
		var forward := origin - payload.shooter_eye
		var radius: float = bullet.speed * bullet.lifetime
		if not forward.is_zero_approx() and radius > forward.length() and bullet.speed > 0.0:
			var along := direction.dot(forward)
			bullet.lifetime = (sqrt(radius * radius - forward.length_squared() + along * along) - along) / bullet.speed
	# Character Skill Expansion hooks: Powder Mark contacts and, for a
	# SELECTED real pellet only, its one Shrapnel Charge shard.
	bullet.skill_hooks = self
	if payload != null and payload.shrapnel != null and payload.shrapnel.take_ticket():
		bullet.arm_shrapnel(payload.shrapnel.per_shard)
	bullets.add_child(bullet)
	bullet.global_position = origin
	bullets_spawned += 1
	if payload != null:
		_accepted_attack_id = payload.attack_id
		_accepted_volley_id = payload.get_instance_id()
		# A styled Heavy Impact budget reports its CONFIRMED collisions here.
		if payload.impact != null and ScatterArt.owns_impact_style(payload.impact.style) \
				and not payload.impact.observer.is_valid():
			payload.impact.observer = _on_impact_collision
	if pixel_fx != null and bool(bullet.pixel_style):
		pixel_fx.track_projectile(bullet)
	if scatter_fx != null and bool(bullet.scatter_style):
		scatter_fx.track_projectile(bullet)
	# ULTIMATES (Ultimate pixel effects): the run's UltimateController sees every ACCEPTED
	# bullet (Crossfire resolves it at once, see bullet.gd INSTANT RESOLUTION).
	# The sink is only set by a run with an equipped Ultimate.
	if ultimate_shot_sink.is_valid():
		ultimate_shot_sink.call(bullet, origin, direction, payload)


func perform_melee(origin: Vector3, direction: Vector3, payload: AttackPayload, critical: bool) -> void:
	if not flow.is_playing():
		return
	# One angular/distance test per living enemy, once per swing. Animation is
	# visual only, so lingering in the slash never adds hits. A Whirlwind swing
	# is the same single test with a full 360-degree arc.
	melee_swings += 1
	var reach := payload.reach
	var arc := 360.0 if payload.is_whirlwind else payload.arc_degrees
	# TITAN SCYTHE (Ultimate; see scripts/ultimates/effects/
	# titan_scythe_effect.gd): the swing's enlarged REAL shape. A target in the
	# NORMAL shape keeps the normal swing exactly (MELEE hit, Harvest Swing,
	# knockback, Bleeding Edge from the unboosted amount) and takes the
	# amplified share as a separate ULTIMATE hit; a target reachable ONLY
	# through the enlarged shape takes the whole amplified swing as ULTIMATE
	# (knockback, no bleed, no Harvest count). Without the modifier this is
	# exactly the normal swing.
	var titan_mult := maxf(1.0, payload.titan_damage_mult)
	var titan_reach := maxf(reach, payload.titan_reach)
	var titan_arc := maxf(arc, payload.titan_arc)
	var titan := titan_mult > 1.0 or titan_reach > reach + 0.0001 or titan_arc > arc + 0.0001
	# DESERT REAPER PIXEL FX (see the header): an owned non-Titan swing draws
	# its exact MeleeArc sector (centre = the position the hit test measures
	# from) through the pooled renderer; everything else keeps the original
	# MeleeSlash. Presentation only, decided before and independent of hits.
	var reaper_styled := ReaperArt.owns(payload) and reaper_fx != null
	if reaper_styled and not titan:
		reaper_swings_shown += 1
		reaper_fx.spawn_swing(player.global_position, direction, reach, arc, payload.is_whirlwind,
			payload.harvest_bonus > 0.0, payload.attack_id)
	elif titan and titan_swing_sink.is_valid() and bool(titan_swing_sink.call(player.global_position, direction,
			titan_reach, titan_arc, payload.is_whirlwind)):
		# Ultimate pixel effects: the running Titan Scythe drew this swing's open cut arc.
		titan_swings_presented += 1
	else:
		legacy_slashes += 1
		var slash := MELEE_SLASH.new()
		effects.add_child(slash)
		slash.configure(origin, direction, titan_reach if titan else reach, titan_arc if titan else arc,
			payload.is_whirlwind, titan)
	# HARVEST SWING: this swing's DISTINCT direct targets (a Whirlwind is this
	# same single test, so its partial contacts belong to one attack and each
	# target counts once). The empowered bonus scales only the direct hit;
	# bleed is computed from the unboosted amount.
	var harvest_factor := 1.0 + clampf(payload.harvest_bonus, 0.0, WeaponStats.HARD_MAX_HARVEST_BONUS)
	# WEAPON DEATH PRESENTATION: ONE frozen visual hint for THIS
	# swing: the trigger's weapon key (stamped from the weapon resource), its
	# attack id and Whirlwind flag, the swing's aim and the centre the MeleeArc
	# test measures from. Presentation metadata only; only the NORMAL-shape
	# MELEE hit below carries it (never a Titan ULTIMATE share).
	var swing_hint := DeathVisualHint.for_melee_swing(payload.weapon_key, payload.attack_id, payload.is_whirlwind,
		direction, player.global_position) as DeathVisualHint
	melee_visual_hints += 1
	var direct_targets := 0
	# Character Skill Audio: accepted, effective bleed applications of THIS
	# swing (one cue per swing, never one per target).
	var bleeds_accepted := 0
	for enemy in enemies.get_children():
		if enemy.is_dead or absf(enemy.global_position.y - player.global_position.y) > 1.0:
			continue
		# An intangible boss (underground) cannot be slashed, and a wide body
		# adds its extra radius to the reach (both hooks are neutral for
		# every ordinary enemy).
		if not enemy.can_take_damage():
			continue
		var in_normal: bool = MeleeArc.contains(player.global_position, direction, enemy.global_position, reach, arc,
			enemy.get_hit_radius_bonus())
		if not in_normal and not (titan and MeleeArc.contains(player.global_position, direction, enemy.global_position,
				titan_reach, titan_arc, enemy.get_hit_radius_bonus())):
			continue
		var offset: Vector3 = enemy.global_position - player.global_position
		offset.y = 0.0
		var away := offset.normalized()
		# Predatory Hunger: each target against the swing's origin at swing
		# start (never a closest-target bucket for the whole swing).
		var amount := payload.hit_damage(enemy, critical, 1.0, origin)
		if not in_normal:
			# Titan-only target: the amplified swing as ULTIMATE damage.
			titan_only_hits += 1
			var reached: bool = enemy.take_attributed_hit(amount * harvest_factor * titan_mult, DamageSource.ULTIMATE)
			if not reached:
				enemy.apply_knockback(away, payload.knockback)
			continue
		direct_targets += 1
		direct_hits += 1
		if not DamageSource.is_excluded_target(enemy):
			qualifying_direct_hits += 1
		# The SAME legacy MELEE transaction; an enemy that offers the weapon death
		# visual-hint adapter also receives the swing's frozen visual hint.
		# CARDLESS TRAITS: the payload's trait factor scales THIS direct MELEE
		# hit only (the Titan ULTIMATE shares and the bleed below use `amount`);
		# Predator's elite-and-boss factor is chosen by THIS enemy.
		var direct_amount := payload.direct_hit_damage(amount * harvest_factor, enemy)
		var killed: bool = false
		if enemy.has_method(&"take_attributed_visual_hit"):
			killed = enemy.take_attributed_visual_hit(direct_amount, DamageSource.MELEE, swing_hint)
		else:
			killed = enemy.take_attributed_hit(direct_amount, DamageSource.MELEE)
		if not killed and titan_mult > 1.0:
			# The amplified share; a kill by it is an ULTIMATE kill.
			titan_bonus_hits += 1
			killed = enemy.take_attributed_hit(amount * harvest_factor * (titan_mult - 1.0), DamageSource.ULTIMATE)
		# Surviving targets retreat briefly; dead targets keep their squash.
		# Continue the whole swing even if one kill queues an upgrade menu.
		if killed:
			continue
		enemy.apply_knockback(away, payload.knockback)
		# Bleeding Edge: only survivors bleed, the stack size is capped by the
		# snapshot and enemy.gd, and bleed ticks never re-apply bleed. The
		# stack carries the snapshot's death-spread allowance. Its strength
		# uses the UNBOOSTED hit (Harvest Swing never changes bleed).
		if payload.bleed_stacks > 0 and payload.bleed_fraction > 0.0:
			var accepted: bool = enemy.apply_bleed(amount * payload.bleed_fraction, payload.bleed_duration,
				payload.bleed_stacks, payload.bleed_spread_targets, payload.bleed_spread_radius)
			if accepted:
				bleeds_accepted += 1
				bleed_applications_accepted += 1
				# A notice AFTER the accepted application (drops; per-frame cap).
				if reaper_styled:
					reaper_fx.spawn_bleed(enemy.global_position, enemy)
			else:
				bleed_applications_silent += 1
	if bleeds_accepted > 0:
		skill_audio.report(SkillAudio.BLEED_REND, Engine.get_physics_frames(), flow)
	# An empowered swing consumed its charge at the trigger and never stores
	# the next one; bleed, trails and explosions never count here.
	if player.has_method("register_harvest_swing"):
		harvest_swings_counted += 1
		player.call("register_harvest_swing", direct_targets, payload.harvest_bonus > 0.0)


# ------------------------------------------------------- death procs --

func on_kill_accepted(enemy: Node3D, procs_permitted: bool = true) -> void:
	# Called by the Arena for every ACCEPTED kill (after its dedupe), before
	# XP. The enemy's own flag makes a duplicated callback a no-op, so a kill
	# can never advance Soul Harvest twice or enqueue two spreads.
	# PROC PERMISSION (enemy interactions): `procs_permitted` is the CALLER's explicit
	# source policy, separate from the frozen killing kind (an inference from the numeric kind would let an enemy-owned MELEE hit fire player procs). true (the default,
	# every other caller and the legacy / direct-player branch)
	# keeps the standard behaviour: the frozen killing kind decides Soul
	# Harvest, the bleed spread and a Powder Mark blast. false (the Arena's
	# enemy-field branch: causal, assist and none routes of an enemy / environment
	# sourced death) is CLEANUP ONLY: the once-only death_procs_claimed flag is
	# still consumed, the residual bleed is taken and released (never spread),
	# a Powder Mark is removed WITHOUT a blast, and nothing is counted as a proc.
	# The frozen DeathContext and its killing kind / provenance are never
	# rewritten: an enemy-owned hit carrying a player weapon kind (MELEE,
	# PROJECTILE, ...) is refused by this permission, not by its numeric kind.
	if enemy == null or not is_instance_valid(enemy) or not ("death_procs_claimed" in enemy):
		return
	if bool(enemy.death_procs_claimed):
		return
	enemy.death_procs_claimed = true
	death_procs_handled += 1
	# DEATH CONTEXT (combat lifecycle): every proc below reads the victim's FROZEN
	# facts (id, death point, killing kind), never the node and never the
	# mutable legacy death_cause of a genuine death (see death_context_of).
	var context := death_context_of(enemy, int(enemy.death_cause))
	if not procs_permitted:
		death_procs_withheld += 1
		var released: Dictionary = enemy.take_bleed_residue()
		if not released.is_empty():
			bleed_residue_released += 1
		if not flow.secured:
			powder_marks.on_death(context, false)
		return
	var cause := context.cause
	if DamageSource.counts_for_soul_harvest(cause) and player.has_method("register_scythe_kill"):
		soul_kills_reported += 1
		player.register_scythe_kill()
	var residue: Dictionary = enemy.take_bleed_residue()
	if not residue.is_empty() and DamageSource.may_spread_bleed(cause):
		bleed_spread.enqueue(context.position, context.victim_id, residue)
	# Powder Mark: a marked genuine kill by an eligible kind queues ONE blast
	# (never after a secured victory; the finale clears every effect).
	if not flow.secured:
		powder_marks.on_death(context)


static func death_context_of(enemy: Node3D, fallback_cause: int) -> DeathContext:
	# AUTHORITATIVE death facts for every genuine consumer (this controller's
	# procs, the Arena's kill classification and drop origin, PowderMarks).
	# A GENUINE death (the enemy's own frozen context from its lethal hit)
	# always wins: a `defeated` listener that moves the corpse or rewrites the
	# legacy `death_cause` afterwards can change neither the point nor the
	# killing kind any consumer sees. Only a notice WITHOUT a context (a
	# fixture emitting `defeated` by hand, no lethal hit) gets a compatibility
	# snapshot of the same victim taken now, with `fallback_cause` as its kind.
	var id := enemy.get_instance_id()
	var frozen: DeathContext = null
	if enemy.has_method("get_death_context"):
		frozen = enemy.call("get_death_context") as DeathContext
	if frozen != null and frozen.victim_id == id:
		return frozen
	var at := enemy.global_position if enemy.is_inside_tree() else enemy.position
	var definition: Variant = enemy.get("definition")
	var definition_name: StringName = (definition as EnemyDefinition).id if definition is EnemyDefinition else &""
	return DeathContext.new(id, at, fallback_cause, definition_name)


func advance_effects(delta: float) -> void:
	# One PLAYING physics step (Arena PHYSICS ORDER): bounded spread work,
	# then the Character Skill Expansion effects (marks and at most four
	# explosions, shard queries, trail queries). Each re-checks the flow
	# between damaging events, so a kill that opens a choice stops the rest.
	# Enemy interactions: the ONE active gameplay clock advances FIRST (every PLAYING
	# physics step, before any damage of this step); the enemy-field target
	# work runs LAST (after the weapon effects), behind its own flow gate.
	enemy_interactions.tick(delta)
	if pixel_fx != null:
		pixel_fx.advance(delta)
	if scatter_fx != null:
		scatter_fx.advance(delta)
	if reaper_fx != null:
		reaper_fx.advance(delta)
	# Weapon death presentation: the weapon death renderer's ONLY clock (PLAYING steps only).
	if weapon_death_fx != null:
		weapon_death_fx.advance(delta)
	var transfers_before := bleed_spread.transfers
	bleed_spread.advance(delta, enemies, effects)
	if bleed_spread.transfers > transfers_before:
		# INHERITED bleed was really received this step: ONE quieter cue.
		skill_audio.report(SkillAudio.BLEED_REND_INHERITED, Engine.get_physics_frames(), flow)
	if flow.is_playing():
		powder_marks.advance(delta, effects, flow)
	if flow.is_playing():
		shrapnel.advance(delta, effects, flow)
	if flow.is_playing():
		blood_trail.advance(delta, effects, flow)
	if flow.is_playing():
		enemy_interactions.resolve(delta)
	# Charge tracking, Phase 2 (ESCALATED SLAM ORBIT): this step's player poll and enemy
	# resolve judged the arc travelled since the previous step; the next step
	# starts from here (HazardField.end_orbit_step, bounded by the node cap).
	if hazards != null:
		hazards.end_orbit_step()


func cancel_pending_effects() -> void:
	# Secured finale: every queued or lingering weapon effect ends without
	# damage (spreads, marks, explosions, shards, trails); every hostile spit
	# and warning ends too (Bloated poison spit).
	close_hostile_attacks()
	bleed_spread.clear()
	powder_marks.clear()
	shrapnel.clear()
	blood_trail.clear()
	skill_audio.clear()
	clear_attack_presentation()


func clear_attack_presentation() -> void:
	# Secured finale, area travel and the run result (Arena._enter_result):
	# every Gunslinger muzzle, hit, spark, blast and the foot ring end now,
	# and every Scattergunner muzzle, hit, impact, sting and dust accent.
	if pixel_fx != null:
		pixel_fx.clear()
	if scatter_fx != null:
		scatter_fx.clear()
	if reaper_fx != null:
		reaper_fx.clear()
	# Weapon death presentation: every weapon death burst, body piece, pool and streak ends now.
	if weapon_death_fx != null:
		weapon_death_fx.clear()
	# Every enemy specialist's pixel warnings and accents end now too,
	# and the Dune Abomination's pixel charge lane / dust / relocation chips
	# too. Grave Quake pieces are NOT cleared here: their look follows their
	# own HazardField phase (eviction hides them, clear_all frees them). The
	# Thirsting Saint's lane / reflections / afterimages / relocation accents
	# (Saint pixel effects) end here too; Weeping Pool views follow their field phase.
	if is_inside_tree():
		get_tree().call_group(SpecialistFx.GROUP, &"clear")
		get_tree().call_group(AbominationFx.GROUP, &"clear")
		get_tree().call_group(SaintFx.GROUP, &"clear")
		# Charge tracking: every tracked charge's turning fan ends too.
		get_tree().call_group(ChargeFanView.GROUP, &"clear")
	_accepted_volley_id = 0


# ------------------------------------------------ character skill audio --
# Model signal handlers (see the header). Each forwards ONE successful event
# to the router with the current physics frame and the live flow; nothing is
# queued or deferred.

func _on_powder_mark_applied() -> void:
	skill_audio.report(SkillAudio.POWDER_MARK, Engine.get_physics_frames(), flow)


func _on_powder_blast_executed() -> void:
	skill_audio.report(SkillAudio.POWDER_BLAST, Engine.get_physics_frames(), flow)


func _on_powder_blast_shown(center: Vector3, radius: float) -> void:
	# A RESOLVED explosion (PowderMarks._explode): its pixel flipbook.
	if pixel_fx != null:
		pixel_fx.spawn_blast(center, radius)


# --------------------------------------------------- gunslinger pixel fx --

func _on_trigger_fired(origin: Vector3, direction: Vector3, payload: AttackPayload) -> void:
	# One muzzle per ACCEPTED owned trigger (see the header).
	if payload != null and ScatterArt.owns(payload):
		_show_scatter_muzzle(origin, direction, payload)
		return
	if pixel_fx == null or payload == null or not flow.is_playing() or not GunslingerArt.owns(payload):
		return
	if payload.attack_id <= 0 or payload.attack_id != _accepted_attack_id:
		return
	pixel_fx.spawn_muzzle(origin, direction, payload)


# ------------------------------------------------ scattergunner pixel fx --

func _on_follow_up_fired(origin: Vector3, direction: Vector3, payload: AttackPayload) -> void:
	# Player.follow_up_fired: ONE real Double Blast volley (never trigger_fired).
	if payload != null and ScatterArt.owns(payload):
		_show_scatter_muzzle(origin, direction, payload)


func _show_scatter_muzzle(origin: Vector3, direction: Vector3, payload: AttackPayload) -> void:
	# ONE muzzle per volley that really put >= 1 pellet into the world: the
	# volley's own payload object must be the one spawn_bullet accepted last.
	# Consumed here, so a repeated notice can never draw a second muzzle.
	if scatter_fx == null or not flow.is_playing():
		return
	if _accepted_volley_id == 0 or payload.get_instance_id() != _accepted_volley_id:
		scatter_muzzles_refused += 1
		return
	_accepted_volley_id = 0
	scatter_fx.spawn_muzzle(origin, direction, ScatterArt.muzzle_variant(payload))


func on_scatter_contact(point: Vector3, direction: Vector3, pierces: bool) -> void:
	# bullet.gd: one REAL direct contact of an owned pellet (after its damage).
	if scatter_fx != null and flow.accepts_same_frame_events() and not flow.secured:
		scatter_fx.spawn_hit(point, direction, pierces)


func _on_impact_collision(point: Vector3, direction: Vector3) -> void:
	# ImpactContext.note_collision of a styled context: a CONFIRMED Heavy
	# Impact (its damage already dealt). One puff; the cue is bundled per
	# physics frame by the router and throttled by its own decorative group.
	if scatter_fx == null or flow == null or not flow.accepts_same_frame_events() or flow.secured:
		return
	impact_collisions_shown += 1
	scatter_fx.spawn_impact(point, direction)
	skill_audio.report(ScatterArt.IMPACT_CUE, Engine.get_physics_frames(), flow)


func _on_shard_hit_at(point: Vector3) -> void:
	# ShrapnelField: a shard really struck (its damage follows in the same call).
	if scatter_fx != null and flow != null and flow.accepts_same_frame_events() and not flow.secured:
		scatter_fx.spawn_sting(point)


func on_pixel_contact(point: Vector3, direction: Vector3, critical: bool, pierces: bool) -> void:
	# bullet.gd: one REAL direct contact of an owned bullet (after its damage).
	if pixel_fx != null and flow.accepts_same_frame_events() and not flow.secured:
		pixel_fx.spawn_hit(point, direction, critical, pierces)


func on_pixel_ricochet(point: Vector3, direction: Vector3) -> void:
	# bullet.gd: one REAL redirect of an owned bullet (new direction).
	if pixel_fx != null and flow.accepts_same_frame_events() and not flow.secured:
		pixel_fx.spawn_spark(point, direction)


func _on_shard_dropped(attack_id: int) -> void:
	skill_audio.report(SkillAudio.SHRAPNEL_SCATTER, Engine.get_physics_frames(), flow, maxi(attack_id, 1))


func _on_shard_struck() -> void:
	skill_audio.report(SkillAudio.SHRAPNEL_STING, Engine.get_physics_frames(), flow)


func _on_trail_activated(_dash_id: int, _inherited_only: bool) -> void:
	skill_audio.report(SkillAudio.BLOOD_PATH, Engine.get_physics_frames(), flow)


func _on_bleed_transfer(from: Vector3, to: Vector3) -> void:
	# BleedSpread.transfer_observer: ONE accepted inherited transfer (after the
	# recipient took it). Pixel beads + splash only; the audio cue stays the
	# existing once-per-step BLEED_REND_INHERITED report in advance_effects.
	if reaper_fx == null or flow == null or not flow.accepts_same_frame_events() or flow.secured:
		return
	reaper_transfers_noted += 1
	reaper_fx.spawn_transfer(from, to)


# ------------------------------------------- character skill expansion --

func on_projectile_contact(enemy: Node3D, payload: AttackPayload) -> void:
	# bullet.gd: one DIRECT contact, reported before its damage (Powder Mark).
	if not flow.accepts_same_frame_events() or flow.secured:
		return
	powder_marks.register_contact(enemy, payload, effects)


func note_direct_hit(enemy: Node3D, payload: AttackPayload, killed: bool) -> void:
	# bullet.gd: one DIRECT projectile strike, reported after its damage.
	direct_hits += 1
	if not DamageSource.is_excluded_target(enemy):
		qualifying_direct_hits += 1
	if direct_hit_sink.is_valid():
		direct_hit_sink.call(enemy, payload, killed)


func drop_shrapnel(point: Vector3, floor_y: float, damage: float, attack_id: int) -> bool:
	# bullet.gd: a selected pellet's one shard (Shrapnel Charge).
	return shrapnel.drop(point, floor_y, damage, attack_id, effects, flow)


func on_dash_step(dash_id: int, from: Vector3, to: Vector3) -> void:
	# Player.dash_step: one DASHING physics step's actual movement.
	if not flow.is_playing():
		return
	# Sand Step pixel dust / path marks (presentation only; the renderer
	# checks the Reaper's weapon and ignores any other character's dash).
	if reaper_fx != null:
		reaper_fx.note_dash_step(dash_id, from, to)
	var stats: WeaponStats = player.call("get_stats")
	if stats == null or stats.blood_path_seconds <= 0.0:
		return
	blood_trail.on_dash_step(dash_id, from, to, player, stats, effects)


# ------------------------------------------------------------ contact hits --

func poll_contact_hits() -> void:
	# ENEMY MELEE first: every bound strike's CURRENT span is
	# judged exactly once (a refused span, protected or immune, is consumed,
	# never kept for a later poll such as the contact-protection end).
	resolve_enemy_melee()
	# Ask every live enemy whether it is still touching the player, but only
	# when such a contact could count (no Sand Step protection, no immunity).
	if player.is_contact_protected() or not run_state.can_be_hit():
		return
	# An Ultimate protection is judged INSIDE _try_contact_hit (each touching
	# source is refused and counted there), so the same existing poll covers
	# contacts and hazards without a second path.
	# PLAYER HEALTH: a touching body is offered to the judge, but
	# the judge accepts ONLY an enemy whose REAL attack is live right now (a
	# frozen current_player_attack(): a Jackal CHARGE, a Vulture / Scorpion
	# STRIKE, a boss CHARGE sweep); an idle, walking, recovering, stunned or
	# dead body is refused as harmless (counted) before any side effect, so
	# plain body contact can never become a hit.
	for enemy in enemies.get_children():
		if enemy.has_method("is_touching_player") and enemy.is_touching_player():
			if _try_contact_hit(enemy):
				return
	# An ACTIVE ground hazard under the player is judged by the very same
	# path (same immunity, same protection, same cures-first order). There is
	# no separate hazard damage timer.
	var hazard: Node3D = hazards.find_touching(player.global_position)
	if hazard != null:
		_try_contact_hit(hazard)


func _on_player_touched(enemy: Node3D) -> void:
	# body_entered of one enemy (a NEW overlap). Deliberately NOT judged here
	# (see the class header); only counted as a postponed contact.
	if flow.is_playing() and is_instance_valid(enemy) and player.is_contact_protected():
		protected_contacts += 1


func _try_contact_hit(source: Node3D, attack: AttackContext = null) -> bool:
	# THE ONE PLAYER JUDGE (see PLAYER HIT JUDGE). Returns true when the hit
	# was ACCEPTED. `source` is the attacking enemy, a hostile ball or a ground
	# hazard. `attack` (enemy melee): an enemy melee strike's frozen context
	# handed in by the melee service; null = the source answers its OWN live
	# attack through current_player_attack() (no answer = harmless contact).
	if not flow.is_playing():
		return false
	if source == null or not is_instance_valid(source):
		return false
	var melee_offer := attack != null
	if melee_offer:
		# Explicit melee strike: its frozen profile and live gate.
		if not attack.frozen or not attack.is_enemy() or attack.source_id != source.get_instance_id():
			return false
		if not attack.affects_player():
			# A profile that does nothing (0 HP, infects false): no hit.
			enemy_melee_refused_flag += 1
			return false
		# OPEN THE OFFER: the source's live gate (is_melee_strike_live inside
		# begin_melee_judgement; a body queued for deletion is refused) and,
		# when it passes, the offer is IN FLIGHT: a reentrant call from any
		# callback below is refused until _close_melee_offer(). Every refusal
		# after this point closes the offer without marking anything.
		if source.is_queued_for_deletion() or not source.has_method(&"begin_melee_judgement") \
				or not bool(source.call(&"begin_melee_judgement", attack)):
			return false
	else:
		attack = _source_attack(source)
		if attack == null:
			return false
	var offer := attack if melee_offer else null
	if player.is_contact_protected():
		# Postponed, not forgiven: the poll re-checks after protection ends.
		protected_contacts += 1
		_close_melee_offer(offer, false)
		return false
	if _ultimate_protected():
		# Ultimate-owned immunity (Last Harvest): refused before any immunity,
		# cure, infection, Ward or result side effect; postponed like Sand Step.
		ultimate_protected_contacts += 1
		_close_melee_offer(offer, false)
		return false
	if debug_guard != null:
		if debug_guard.suppress_contact():
			_close_melee_offer(offer, false)
			return false
		debug_guard.guard_hit(attack.hp_damage)
	# ONE atomic model decision: global immunity, HP, infection, Cures, the
	# lethal priority (RunState.apply_player_hit). Nothing below can revert it.
	var result := run_state.apply_player_hit(attack.hp_damage, attack.infects)
	if result == RunState.HIT_IMMUNE:
		immune_contacts += 1
		_close_melee_offer(offer, false)
		return false
	if result == RunState.HIT_ENDED or result == RunState.HIT_NONE:
		_close_melee_offer(offer, false)
		return false
	# ACCEPTED. The attack's ledger is marked NOW, before the feedback and the
	# hit_accepted signal below (whose listeners may clear the immunity and
	# call this judge again): one accepted hit per melee combo, per charge,
	# per dive / eruption strike and per boss charge; a ball's one-shot offer
	# was already claimed by its current_player_attack().
	if melee_offer:
		_close_melee_offer(attack, true)
	elif source.has_method(&"commit_player_hit"):
		source.call(&"commit_player_hit", attack)
	accepted_hits += 1
	# hp_damage_dealt keeps the RAW frozen attack value (provenance); character armour:
	# hp_damage_applied is what armour let through (RunState's ONE
	# mitigation; the attack / pooled spec itself is never rewritten).
	hp_damage_dealt += maxf(0.0, attack.hp_damage)
	if attack.hp_damage > 0.0:
		hp_damage_applied += run_state.last_hit_dealt_hp
	if attack.infects:
		infecting_hits += 1
	elif attack.hp_damage > 0.0:
		damage_only_hits += 1
	if source.is_in_group(&"hazards"):
		hazard_hits += 1
	_play_hit_feedback(result)
	hit_accepted.emit(result, source)
	return true


func _source_attack(source: Node3D) -> AttackContext:
	# The source's OWN live, frozen attack (see PLAYER HIT JUDGE), or null for
	# a harmless contact. No profile is ever invented: a source without the
	# query, without a live attack or with a no-op profile is harmless.
	if source.is_queued_for_deletion() or not source.has_method(&"current_player_attack"):
		harmless_contacts_refused += 1
		return null
	var answer: Variant = source.call(&"current_player_attack")
	var context: AttackContext = answer as AttackContext if answer is AttackContext else null
	if context == null or not context.frozen or not context.affects_player():
		harmless_contacts_refused += 1
		if source.has_method(&"uses_melee_attacks") and bool(source.call(&"uses_melee_attacks")):
			# The enemy melee diagnostic: a melee actor's plain body contact is harmless.
			migrated_contacts_refused += 1
		return null
	return context


func _play_hit_feedback(result: StringName) -> void:
	# Immediate feedback of an ACCEPTED hit. Rumble mirrors the severity;
	# GameInput scales it by the player's intensity level, skips it while
	# disabled and stops it under every menu. A damage-only hit is told apart
	# from an infection: the plain impact cue (enemy_hit, lowered) and the red
	# damage flash instead of the infection cue and its green flash.
	if result == RunState.HIT_CURED:
		# The bite still lands (sound and flash), but the carried cure removes
		# the infection at once: heal cue and green flash.
		GameAudio.play_sfx(&"infection_hit")
		GameAudio.play_sfx(&"cure_heal")
		hud.flash(&"cure")
		GameInput.rumble(0.25, 0.3, 0.15)
	elif result == RunState.HIT_INFECTED:
		GameAudio.play_sfx(&"infection_hit")
		hud.flash(&"hit")
		GameInput.rumble(0.5, 0.7, 0.3)
	elif result == RunState.HIT_WORSENED:
		GameAudio.play_sfx(&"infection_hit", WORSENED_HIT_PITCH)
		hud.flash(&"hit")
		GameInput.rumble(0.5, 0.8, 0.3)
	elif result == RunState.HIT_FATAL:
		GameAudio.play_sfx(&"infection_hit", WORSENED_HIT_PITCH)
		hud.flash(&"hit")
	elif result == RunState.HIT_DAMAGED:
		GameAudio.play_sfx(&"enemy_hit", DAMAGE_HIT_PITCH)
		hud.flash(&"damage")
		GameInput.rumble(0.45, 0.6, 0.2)
	elif result == RunState.HIT_KILLED:
		GameAudio.play_sfx(&"enemy_hit", DAMAGE_HIT_PITCH)
		hud.flash(&"damage")


func _close_melee_offer(attack: AttackContext, accepted: bool) -> void:
	# Closes an explicit strike's offer opened by begin_melee_judgement
	# (see _try_contact_hit); a no-op for the legacy path (attack == null).
	# accepted = true marks the source's combo ledger (end_melee_judgement:
	# only this exact context, once; a cancelled / dead / re-armed source
	# marks nothing). The source is found again by the context's frozen
	# source id, so a source freed meanwhile is never touched (no freed
	# object is ever bound to a typed variable).
	if attack == null:
		return
	var owner_node := instance_from_id(attack.source_id)
	if owner_node != null and owner_node.has_method(&"end_melee_judgement"):
		owner_node.call(&"end_melee_judgement", attack, accepted)


func _ultimate_protected() -> bool:
	return player != null and player.has_method("is_ultimate_protected") and bool(player.call("is_ultimate_protected"))


func judge_contact(source: Node3D) -> bool:
	# Tests/fixtures: the SAME production judge a polled contact or hazard
	# reaches (no shortcut, no extra rule). A body without a live attack is
	# refused here exactly like in the poll (current_player_attack).
	return _try_contact_hit(source)


# ------------------------------------------------------------ enemy melee --

func resolve_enemy_melee() -> int:
	# The Arena's PLAYING step (via poll_contact_hits, AFTER the cure pickups):
	# the service judges each bound strike's current span once. Returns the
	# accepted hits of this pass.
	if enemy_melee == null:
		return 0
	return int(enemy_melee.call(&"resolve"))


func judge_melee_hit(source: Node3D, attack: AttackContext) -> bool:
	# EnemyMeleeService: ONE real strike candidate (in a hit window, in reach,
	# clear line). The SAME judge as a bite, a hazard or a spit; the frozen
	# context's flags and the source's live gate are checked first.
	enemy_melee_judged += 1
	return _try_contact_hit(source, attack)


# ---------------------------------------------------- hostile projectiles --

func judge_hostile_hit(source: Node3D) -> bool:
	# HostileProjectiles: ONE spit physically touched the player (the spit is
	# already consumed). The SAME judge as a bite or a hazard: Sand Step and
	# Ultimate protections, immunity, the ball's frozen profile (HP damage,
	# infection, cures first), lethal / fatal result. No second pipeline.
	hostile_judged += 1
	return _try_contact_hit(source)


func judge_flesh_hit(source: Node3D) -> bool:
	# The flesh pool: ONE flesh ball physically touched the player (already
	# consumed by the pool). The SAME judge with the BALL as the source: its
	# current_player_attack() claims the flight's one offer and answers its
	# frozen profile (walker.tres: 15 HP + infects), so a no-op profile is
	# refused before the debug guard, the model, cures and feedback. No
	# second hit path, no player proc, no reward.
	flesh_judged += 1
	return _try_contact_hit(source)


func advance_hostile(delta: float) -> void:
	# The Arena's PLAYING physics step, after the passives (see the header).
	# Both pools step after the SAME passive shield motion; the flesh pool
	# re-checks the flow itself (a poison hit that ended the run stops it).
	if hostile != null:
		hostile.call(&"advance", delta)
	if flesh_hostile != null:
		flesh_hostile.call(&"advance", delta)


func set_projectile_interceptor(interceptor: RefCounted) -> void:
	# The Arena hands in the run's Scrap Guardians effect (or null); both
	# enemy projectile pools share the one interceptor.
	if hostile != null:
		hostile.call(&"set_interceptor", interceptor)
	if flesh_hostile != null:
		flesh_hostile.call(&"set_interceptor", interceptor)


func cancel_hostile_for_travel() -> void:
	if hostile != null:
		hostile.call(&"clear_for_travel")
	# Flesh balls, warnings and reservations never cross the fade (flesh throw).
	if flesh_hostile != null:
		flesh_hostile.call(&"clear_for_travel")
	# Enemy melee strikes and warnings never cross the fade either.
	if enemy_melee != null:
		enemy_melee.call(&"clear_for_travel")
	# Enemy interactions: a new enemy-field epoch; no root, ledger or piece of the old
	# area can damage or reopen anything afterwards.
	enemy_interactions.clear()
	# Charge tracking: no tracked charge windup / sprint crosses the fade.
	_cancel_tracked_charges()
	# Weapon death presentation: no weapon death decoration survives the travel ENTRY (the area
	# swap clears again through clear_attack_presentation); the renderer
	# itself refuses every admission while AREA_TRAVEL runs.
	if weapon_death_fx != null:
		weapon_death_fx.clear()


func close_hostile_attacks() -> void:
	# SECURED finale / RESULT: idempotent; no spit flies or hits afterwards,
	# no enemy melee strike starts or lands afterwards.
	if hostile != null:
		hostile.call(&"close")
	if flesh_hostile != null:
		flesh_hostile.call(&"close")
	if enemy_melee != null:
		enemy_melee.call(&"close")
	# Enemy interactions: no enemy field freezes or damages anything afterwards.
	enemy_interactions.close()
	# Charge tracking: every running tracked charge ends now (no stale contact, ledger
	# or warning; the closed service already refuses every enemy impact).
	_cancel_tracked_charges()
	# Weapon death presentation: no weapon death presentation is shown or admitted afterwards.
	if weapon_death_fx != null:
		weapon_death_fx.close()


func _cancel_tracked_charges() -> void:
	# Charge tracking: every attacker in ChargeTracking.CHARGER_GROUP
	# (bound Jackal / boss charges with a running telegraph, windup or sprint)
	# ends its attack synchronously. Bounded by the group (live attackers only).
	if is_inside_tree():
		get_tree().call_group(ChargeTracking.CHARGER_GROUP, &"cancel_tracked_charge")


func _on_hazard_requested(definition: HazardDefinition, at_position: Vector3, source_id: int) -> void:
	# A hazard is only accepted while the run is live: PLAYING, or a modal
	# state entered in the same frame (the kill itself still counts there).
	if not flow.accepts_same_frame_events():
		hazard_requests_ignored += 1
		return
	# ENEMY INTERACTIONS: the enemy-damage facts are frozen NOW,
	# inside the producer's own emit; a refused poison follow-up creates no
	# field at all. Without a context the call is the plain player-only request.
	var frozen := enemy_interactions.freeze_request(definition, source_id)
	if bool(frozen.get("suppress", false)):
		hazard_requests_suppressed += 1
		return
	var effect_context := frozen.get("context") as RefCounted
	if effect_context == null:
		hazards.request_hazard(definition, at_position, source_id)
	else:
		hazards.request_hazard(definition, at_position, source_id, null, effect_context)


func _on_shaped_hazard_requested(definition: HazardDefinition, hazard_shape: HazardShape, source_id: int) -> void:
	# The same live-run gate and the same HazardField path as a disc; the node
	# is placed at the shape's anchor (ground height from the field).
	if not flow.accepts_same_frame_events() or hazard_shape == null:
		hazard_requests_ignored += 1
		return
	# Enemy interactions: frozen exactly like a disc request (see above).
	var frozen := enemy_interactions.freeze_request(definition, source_id)
	if bool(frozen.get("suppress", false)):
		hazard_requests_suppressed += 1
		return
	var effect_context := frozen.get("context") as RefCounted
	if effect_context == null:
		hazards.request_hazard(definition, hazard_shape.anchor3(), source_id, hazard_shape)
	else:
		hazards.request_hazard(definition, hazard_shape.anchor3(), source_id, hazard_shape, effect_context)


func _on_orbit_hazard_requested(definition: HazardDefinition, at_position: Vector3, orbit: RefCounted,
		source_id: int) -> void:
	# Charge tracking, Phase 2 (ESCALATED SLAM ORBIT): one outer column of an escalated
	# Dune Abomination slam. The same live-run gate and the same enemy-interactions freeze
	# as a disc request (the shared per-slam DISCRETE ledger "b:<owner>:
	# <serial>"); the frozen HazardOrbit rides along to the created node.
	if not flow.accepts_same_frame_events():
		hazard_requests_ignored += 1
		return
	var frozen := enemy_interactions.freeze_request(definition, source_id)
	if bool(frozen.get("suppress", false)):
		hazard_requests_suppressed += 1
		return
	var effect_context := frozen.get("context") as RefCounted
	hazards.request_hazard(definition, at_position, source_id, null, effect_context, orbit)


# ---------------------------------------------------------- area swaps --

func clear_transient_actors(keep: Node3D) -> Vector2i:
	# Removed WITHOUT death: no kill, XP, drop or puddle (remove_child +
	# queue_free, exactly like distance cleanup). `keep` (the marked rescue
	# carrier) stays and is relocated by its owner. Queued hazards go too.
	# Returns (enemies removed, bullets removed).
	var removed_enemies := 0
	var removed_bullets := 0
	# Pending spreads belong to the old area: cancelled, never delivered.
	bleed_spread.clear()
	# So do flying enemy spits and their warnings (Bloated poison spit).
	cancel_hostile_for_travel()
	# So do Powder Marks (the kept rescue carrier included), queued blasts,
	# shards and Blood Path trails: removed without damage, before their
	# visuals under the effect root are freed below.
	powder_marks.clear()
	shrapnel.clear()
	blood_trail.clear()
	# The audio router forgets the old area's frame stamps and trigger ids.
	skill_audio.clear()
	# No muzzle, hit, spark, blast or ring of the old area survives.
	clear_attack_presentation()
	for enemy in enemies.get_children():
		if enemy == keep:
			continue
		enemies.remove_child(enemy)
		enemy.queue_free()
		removed_enemies += 1
	for bullet in bullets.get_children():
		bullets.remove_child(bullet)
		bullet.queue_free()
		removed_bullets += 1
	for effect in effects.get_children():
		effects.remove_child(effect)
		effect.queue_free()
	hazards.clear_all()
	return Vector2i(removed_enemies, removed_bullets)


func snapshot() -> Dictionary:
	return {"protected_contacts": protected_contacts, "ultimate_protected_contacts": ultimate_protected_contacts,
		"immune_contacts": immune_contacts,
		"hazard_hits": hazard_hits, "hazard_requests_ignored": hazard_requests_ignored,
		"bullets_spawned": bullets_spawned, "melee_swings": melee_swings,
		"death_procs_handled": death_procs_handled, "soul_kills_reported": soul_kills_reported,
		"bleed_spread_pending": bleed_spread.pending_count(), "bleed_spread_transfers": bleed_spread.transfers,
		"bleed_spread_overflowed": bleed_spread.overflowed,
		"powder_marks": powder_marks.mark_count(), "powder_pending": powder_marks.pending_count(),
		"powder_overflowed": powder_marks.overflowed, "shrapnel_live": shrapnel.live_count(),
		"blood_trail_segments": blood_trail.segment_count(), "harvest_swings_counted": harvest_swings_counted,
		"bleed_applications_accepted": bleed_applications_accepted,
		"bleed_applications_silent": bleed_applications_silent, "skill_audio": skill_audio.snapshot(),
		"direct_hits": direct_hits, "titan_bonus_hits": titan_bonus_hits, "titan_only_hits": titan_only_hits,
		"hostile_judged": hostile_judged,
		"hostile": (hostile.call(&"snapshot") as Dictionary) if hostile != null else {},
		"flesh_judged": flesh_judged,
		"flesh_hostile": (flesh_hostile.call(&"snapshot") as Dictionary) if flesh_hostile != null else {},
		"enemy_melee_judged": enemy_melee_judged, "enemy_melee_refused_flag": enemy_melee_refused_flag,
		"migrated_contacts_refused": migrated_contacts_refused,
		"harmless_contacts_refused": harmless_contacts_refused, "accepted_hits": accepted_hits,
		"infecting_hits": infecting_hits, "damage_only_hits": damage_only_hits, "hp_damage_dealt": hp_damage_dealt,
		"enemy_melee": (enemy_melee.call(&"snapshot") as Dictionary) if enemy_melee != null else {}}
