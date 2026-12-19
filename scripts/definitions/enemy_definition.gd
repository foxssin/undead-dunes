class_name EnemyDefinition
extends Resource

# ---------------------------------------------------------------------------
# EnemyDefinition: stats, body size, color and sounds for one enemy variant.
#
# OWNERSHIP
# Files live in res://data/enemies/. MapDefinition spawn stages reference
# them; Arena picks one per spawn and assigns it to enemy.definition BEFORE
# add_child(), so Enemy._ready() can size its capsule from these values.
# Health, knockback and death state remain per-instance in enemy.gd.
#
# PHYSICS ASSUMPTIONS
# The capsule root stays at floor level and its center is raised by
# height / 2. Bullets travel on the horizontal plane at Y = 0.9 (player
# capsule center), so height must stay above roughly 1.0, otherwise bullets
# pass over the enemy. Radius also sets the infecting contact area (+0.05).
#
# ADDING A VARIANT
# Duplicate walker.tres, change the values, then add it with a weight to a
# stage in a MapDefinition (data/maps/*.tres). No script edit is required.
#
# DIRECTOR, BEHAVIOR AND ATTACK MODULES
# - spawn_cost / max_alive feed the points-budget SpawnDirector.
# - scene selects an alternative enemy scene whose script EXTENDS enemy.gd
#   (null = the shared scenes/enemies/enemy.tscn chaser). The Jackal uses this for
#   its circling/charging state machine, the Bloated Zombie for its body.
# - charge_attack (ChargeAttack), special_attack (SpecialistAttack) and
#   death_hazard (HazardDefinition) are small data modules. An enemy without
#   them simply has no such attack.
# - body_shove_resistance / body_shove_max_speed / body_mass (group "Body")
#   decide how solid the body is against walking pushes (see the group).
# Like every definition this resource is shared and READ-ONLY: per-instance
# difficulty (health multiplier, elite status, XP) is passed to the enemy
# by the director (Enemy.configure_spawn) and never written back here.
# ---------------------------------------------------------------------------

@export var id: StringName = &"walker"
@export var display_name: String = "world.walker"
# Bosses need BossDirector's setup and encounter ownership. Mark them by
# role, never by a filename convention: renaming an asset must not turn it
# into an ordinary debug or trial-wave spawn. Defaults keep existing chasers
# unchanged; BossDefinition.enemy provides a fallback for older untagged data.
@export var is_boss: bool = false
# World units per second while chasing the player.
@export var movement_speed: float = 2.0
# Health points before death, in the x100 enemy-health unit (scripts/combat/
# health_scale.gd: x100 of the base points): a base Walker has 100, so any
# base weapon hit (100) kills it; a 300-health Scarab can take 150 + 150 from
# upgraded hits. Damage is a float. Shipped: Walker / Runner 100, Jackal 200,
# Scarab 300, Vulture 400, Bloated / Scorpion 500, Tank 600, Saint 15000,
# Dune Abomination 18000, Gravebound Pursuer 90000.
@export var max_health: int = 100
# Fraction of knockback ignored (0 = full push, 0.6 = keeps 40%). The
# shipped Walker/Runner/Tank keep 0 so the existing saber push is unchanged.
# Boss definitions can use a high value (the Dune Abomination uses 0.85),
# reducing Heavy Impact and scythe knockback without making them ineffective.
@export_range(0.0, 0.95) var knockback_resistance: float = 0.0
@export var radius: float = 0.45
@export var height: float = 1.8
# Base albedo; the white emission flash on hit is shared by all variants.
@export var color: Color = Color(0.85, 0.08, 0.07)

@export_group("Rewards")
# REWARDS. A real kill (the enemy's `defeated` signal) drops its xp_reward
# (scaled by the director, see Enemy.get_xp_reward) as a collectible
# Mutation Shard at the death position; the XP is added only when the player
# collects it (scripts/shards/). Stronger enemies give more: Walker 1,
# Runner 2, Tank 4. Removal for being far away is not a kill and gives
# nothing, not even a shard.
@export_range(0, 1000) var xp_reward: int = 1
# Chance (0..1) that a kill drops a physical cure pickup where the enemy
# fell. The rescue carrier ignores this and always drops one. Shipped
# cure-economy values: Walker 0.15%, Runner 0.3%, Jackal 0.4%,
# Bloated 0.75%, Tank 1%, boss 100%. An ordinary (non-boss) roll is further
# gated by CureEconomyRules (one success per 30 active seconds, at most 2
# ordinary cures on the ground, none while the pouch is full); see
# scripts/economy/cure_economy_model.gd. The default 0 keeps a new variant
# from dropping cures until a designer decides it should. The 0.0001 step
# lets the inspector show these small per-mille values exactly.
@export_range(0.0, 1.0, 0.0001) var cure_drop_chance: float = 0.0

@export_group("Director")
# Points the spawn director pays for one of these (Walker 1, Runner 2,
# Jackal 3, Tank 4, Bloated 5). Higher cost = rarer and later in a run.
@export_range(0.1, 100.0) var spawn_cost: float = 1.0
# At most this many of this variant alive at once (0 = only the global cap).
# Keeps specialists readable: a screen full of charging Jackals is not fair.
@export_range(0, 120) var max_alive: int = 0

@export_group("Behavior")
# Alternative scene (root script must extend scripts/enemies/enemy.gd). Null
# keeps the shared straight-line chaser scene, scenes/enemies/enemy.tscn.
@export var scene: PackedScene
# Telegraphed sprint module (Jackal). Read by scripts/enemies/jackal_enemy.gd.
@export var charge_attack: ChargeAttack
# Specialist attack module: a SpecialistAttack subclass read ONLY by the
# matching specialist script (DiveAttack -> carrion_vulture.gd, BurrowAttack
# -> burrowing_scorpion.gd). Null keeps that script's sanitized defaults; an
# ordinary chaser ignores it. See scripts/enemies/specialist_enemy.gd.
@export var special_attack: SpecialistAttack
# Hazard requested ONCE on a real death (never on distance cleanup or cap
# replacement), e.g. the Bloated Zombie's infectious puddle.
@export var death_hazard: HazardDefinition
# Telegraphed ranged module (Bloated poison spit): a SpitAttack
# (scripts/definitions/spit_attack.gd) read ONLY by scripts/enemies/
# bloated_enemy.gd. Typed as Resource because the module script is preloaded
# by path, never a global class. Null = no spit; every other enemy ignores it.
@export var spit_attack: Resource
# Preferred distance band of a RANGED enemy's locomotion (enemy AI core): a
# RangeBand (scripts/definitions/range_band.gd) copied and sanitized per
# actor into its RangeIntent (scripts/enemies/ai/range_intent.gd). Read ONLY
# by scripts/enemies/bloated_enemy.gd, and only in its ranged mode (a spit
# module AND a bound HostileProjectiles service), and by scripts/enemies/
# necromancer_enemy.gd (the caster's distance keeping). Null = the RangeBand
# defaults. It never changes an attack's own range gate. Typed as Resource
# for the same reason as spit_attack. Every other enemy ignores it.
@export var range_band: Resource
# Enemy MELEE module (enemy melee): a MeleeAttack (scripts/definitions/
# melee_attack.gd) read ONLY by the shared melee path of scripts/enemies/
# enemy.gd (ENEMY MELEE, docs/ARCHITECTURE.md "Enemy melee"). Shipped on walker / runner /
# tank / scarab. It is used only when the run bound its EnemyMeleeService
# (CombatController.track_enemy); then the body's plain contact no longer
# infects and only a real strike reaches the player judge. Null = no melee
# strike (plain body contact never hurts any enemy, boss or hazard body). Typed as
# Resource for the same reason as spit_attack.
@export var melee_attack: Resource
# Walker FLESH THROW module: an OPTIONAL FleshThrowAttack
# (scripts/definitions/flesh_throw_attack.gd) read ONLY by the shared actor
# path of scripts/enemies/enemy.gd (WALKER FLESH THROW,
# docs/ARCHITECTURE.md "Walker flesh throw"). Shipped on walker.tres only; null for every
# other enemy and boss, which therefore never sample blockades or throw. It is
# used only when the run bound its flesh projectile pool
# (CombatController.track_enemy); a never-bound actor ignores it. Typed as
# Resource for the same reason as spit_attack.
@export var flesh_throw: Resource
# CISTERN SCARAB FLANKER role tuning (charge tracking): a FlankRole
# (scripts/definitions/flank_role.gd) read ONLY by scripts/enemies/
# scarab_enemy.gd, and only when the Cistern trial binds the role through its
# explicit spawn context. Shipped on scarab.tres only; null for every other
# enemy and boss. A Scarab spawned anywhere else ignores it. Typed as Resource
# for the same reason as spit_attack.
@export var flank_role: Resource

@export_group("Audio")
# Sound IDs from scripts/audio/sound_bank.gd. GameAudio throttles the whole
# "enemy_voice" group, so large waves cannot stack dozens of groans.
@export var spawn_sound: StringName = &""
# Chance (0..1) that a spawn even requests its voice. Lower values for common
# enemies keep the crowd readable; Tanks use 1.0 so they are always announced.
@export_range(0.0, 1.0) var spawn_sound_chance: float = 0.5
# Played for non-lethal hits (only multi-health variants can survive a hit).
@export var hit_sound: StringName = &"enemy_hit"
@export var death_sound: StringName = &""
# Optional attack cues used by behavior scripts (empty = silent). The Jackal
# plays telegraph_sound once when its lane appears and attack_sound once
# when the sprint starts: one cue per event, never per frame.
@export var telegraph_sound: StringName = &""
@export var attack_sound: StringName = &""

@export_group("Body")
## Shorter slide chains for an already blocked, distant pursuer. The
## normal budget still applies to knockback, combat and terrain steering.
@export_range(2, 4) var blocked_slide_limit: int = 4
# BODY COLLISIONS (scripts/physics/body_contacts.gd). Living, grounded enemy
# capsules are solid: they block the player and each other. Whether a WALKING
# body (the player, or a weapon-knocked neighbour) can move this one is data,
# never an id check in movement code. Deliberately separate from
# knockback_resistance above, which only scales WEAPON knockback.
# Fraction of a walking push this body ignores: 0 = moves with the pusher,
# 1 = immovable by walking (Tank, Bloated, bosses stay obstacles). The
# defaults are the Walker's.
@export_range(0.0, 1.0) var body_shove_resistance: float = 0.5
# Fastest any shove may move this body, in m/s (hard bounded in code too).
@export_range(0.0, 6.0) var body_shove_max_speed: float = 3.5
# Relative weight used when a weapon-knocked enemy bumps into this one:
# heavier neighbours yield less (BodyContacts.mass_factor).
@export_range(0.1, 50.0) var body_mass: float = 1.0

@export_group("Appearance")
# ACTOR PRESENTATION (docs/ARCHITECTURE.md "Actor presentation"): the
# replaceable LOOK of this variant (scripts/presentation/actors/
# actor_appearance.gd). It is NOT the gameplay scene: `scene` above stays the
# complete gameplay variant (script, collision, contact area). The appearance
# only chooses what is drawn on top of that unchanged root: a visual scene /
# SpriteFrames, placement, animation names, anchors, shadow and the death art.
# The shipped files (data/appearances/<id>.tres) keep the built-in bodies.
# radius / height / color above remain the PHYSICAL size and the built-in
# body colour; a custom visual never changes the capsule.
@export var appearance: ActorAppearance


func is_boss_definition(configured_boss: EnemyDefinition = null) -> bool:
	# Shared decision for the debug menu, command validation and trial data.
	# Identity catches an active legacy boss missing its explicit marker;
	# the marker also works for new bosses, duplicates and renamed files.
	return is_boss or (configured_boss != null and self == configured_boss)
