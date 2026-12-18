extends "res://scripts/combat/projectile_attack_3d.gd"

# PROJECTILE FOUNDATION: this script extends the thin
# ProjectileAttack3D parent (scripts/combat/projectile_attack_3d.gd), which
# owns speed / lifetime / direction (same names, same exports, same
# defaults), the frozen AttackContext and THE one flight step
# (step_flight: lifetime, straight segment, resolve, commit). This bullet only
# answers the hooks: _resolve_segment (the sweep below, through the shared
# ProjectileKernel) and _on_range_end (Shrapnel range-end shard). Every rule
# described below is unchanged: same mask, exclusions, hit ids, MAX_TOTAL_HITS,
# MAX_SWEEPS_PER_STEP (an exhausted sweep still commits the motion), Pierce
# BEFORE Ricochet, crit / execute / falloff through AttackPayload.hit_damage,
# Powder Mark before damage, impact / shrapnel sharing, pixel reports and the
# Crossfire instant resolution (the SAME visitor logic on a `reach` segment).
#
# Bullets travel at a fixed speed and are removed after a short lifetime.
# This also cleans up shots that never hit an enemy.
# speed is measured in world units per second; lifetime is in seconds.
# @export makes both values editable on the Bullet scene in the Inspector.
#
# SNAPSHOTS, PIERCE AND RICOCHET
# CombatController calls configure() with the AttackPayload that Player built
# when the trigger was pulled. Speed, lifetime, damage and the secondary-hit
# budgets are copied from that snapshot, so an upgrade chosen while this
# bullet is flying never changes it.
#
# One bullet may hit several enemies, but only within explicit budgets:
#   1. the first enemy it touches;
#   2. up to `pierce` more enemies straight ahead (Piercing Rounds, Breach
#      Shot); every pierce multiplies chain_scale by pierce_damage_keep;
#   3. once the pierce budget is spent, up to `ricochet` redirects towards
#      the nearest NEW enemy within ricochet_range; every bounce multiplies
#      chain_scale by ricochet_damage_keep.
# _hit_ids remembers every enemy this bullet has damaged, and their physics
# RIDs are excluded from later ray queries, so a bullet can never hit the
# same enemy twice or ping-pong between two targets. MAX_TOTAL_HITS is an
# extra absolute bound in case of bad data.
# PIERCE BEFORE RICOCHET is the policy: the pierce budget is always spent
# first; only a bullet with no pierce left may redirect.
#
# ATTRIBUTION AND HEAVY IMPACT
# Hits use Enemy.take_attributed_hit(..., DamageSource.PROJECTILE) when the
# target offers it. A surviving target that accepted knockback is armed with
# the payload's shared per-trigger ImpactContext (Heavy Impact); the bullet
# itself never deals impact damage.
# PROVENANCE (docs/ARCHITECTURE.md "Combat targeting and provenance"): a configured bullet's
# frozen AttackContext also carries the trigger's stable weapon key
# (AttackPayload.weapon_key, stamped by Player), its attack key (primary_shot
# / follow_up_shot) and the player's default TargetPolicy. A receiver that
# offers take_provenanced_hit (Enemy) gets that frozen HitProvenance instead
# of the bare kind: the SAME PROJECTILE transaction, but a lethal hit freezes
# the real shooter id / weapon / attack into the victim's DeathContext, even
# when the shooter was freed during the flight (only its id is held). An
# Enemy already queued for deletion (a removal) refuses that offer with no
# damage and no metadata change, so removal is never turned into death. Other
# receivers (fixtures, duck-typed targets) keep the old calls. Knockback asks
# the same policy for PUSH (permitted on enemies: unchanged).
# WEAPON DEATH VISUAL HINT (docs/ARCHITECTURE.md "Weapon-dependent death
# presentation"): the same offer also hands Enemy ONE frozen DeathVisualHint
# built from THIS flight's own frozen provenance (weapon / attack keys, attack
# and flight ids) and this bullet's CURRENT physical travel direction at the
# strike (after a real ricochet: the new leg). Presentation metadata only: it
# changes no damage, hit id, budget, proc, reward or the order pierce ->
# ricochet. Cached per direction (a new value only when the direction really
# changed), never re-read from the Player.
#
# VISUAL LAYERS (each property owns ONE channel, so none hides another)
#   core mesh   cyan (scene material) or orange + 1.35 scale when CRITICAL
#   trail       cyan, FIRE (red/orange/yellow, longer) when HOT (Hot Barrel),
#               else GOLD sparks once the bullet has actually ricocheted
#   halo        a gold ring added on the FIRST real redirect (any combination)
#   shell       DRAGON BREATH (payload.incendiary): a translucent flame shell
#               around the pellet and the FIRE trail (the trail channel is
#               then owned by the shell; a later ricochet keeps the fire). While
#               Dragon Breath runs, its pixel renderer takes the pellet over
#               (hand_over_presentation hides sphere, shell and trail)
# The materials, ramps and the halo mesh are created once (static, lazily)
# and never modified afterwards: no bullet ever recolours a shared resource,
# and no per-bullet material is allocated. Recolouring is presentation only:
# it never touches hit IDs, budgets or damage.
#
# CHARACTER SKILL EXPANSION HOOKS (skill_hooks = the run's CombatController,
# assigned before add_child; null in plain scene tests)
#   POWDER MARK      every DIRECT contact (first hit, Pierce, Ricochet) is
#                    reported BEFORE its damage lands (on_projectile_contact),
#                    with this bullet's trigger payload; the registry counts
#                    each target once per trigger (attack_id).
#   SHRAPNEL CHARGE  a SELECTED pellet (arm_shrapnel) drops ONE shard at its
#                    first enemy contact or at its range end, from THIS
#                    physics step only. A wall stop, scene exit, travel
#                    clean-up or teardown drops nothing.
#
# GUNSLINGER PIXEL STYLE (Gunslinger pixel effects; scripts/presentation/gunslinger_pixel_*)
# pixel_style is decided ONCE in configure() from the frozen payload
# (GunslingerArt.owns: the Gunslinger pistol's own trigger, never an
# incendiary Dragon Breath shot). Such a bullet hides its sphere and particle
# trail (their shared, immutable channel resources stay assigned exactly as
# above, for diagnostics) and is drawn by CombatController.pixel_fx; a real
# redirect adds no torus halo. Every REAL direct contact (after its damage,
# pierce-through flagged) and every REAL redirect is reported once to
# skill_hooks (on_pixel_contact / on_pixel_ricochet) for the pixel accents.
# Every other bullet is exactly as before. Nothing here touches hit IDs,
# budgets, falloff, damage or the order pierce -> ricochet.
#
# SCATTERGUNNER PIXEL STYLE (Scattergunner pixel effects; scripts/presentation/scattergunner_pixel_*)
# scatter_style is decided ONCE in configure() the same way (ScatterArt.owns:
# the shotgun's own trigger, never an incendiary Dragon Breath shot). Such a
# pellet hides its sphere and particle trail (channel resources stay assigned)
# and is drawn by CombatController.scatter_fx; every REAL direct contact (after
# its damage, pierce-through flagged) is reported once to skill_hooks
# (on_scatter_contact). pixel_style keeps meaning "Gunslinger-owned" only.
#
# INSTANT RESOLUTION (Crossfire Ultimate, scripts/ultimates/effects/
# crossfire_effect.gd): resolve_instant(reach) lets THIS bullet fly its whole
# path in the physics step it was fired in. It is the same sweep as
# _physics_process (same mask, hit ids, exclusions, _strike, Pierce before
# Ricochet, MAX_TOTAL_HITS, pixel reports), only the segment is `reach` metres
# long instead of speed x delta, and the bullet is freed at the end. Called
# only by the running Crossfire effect; every other bullet never enters it
# and _physics_process itself is unchanged.
# INSTANT LEGS: resolve_instant also records the ACTUAL straight legs it flew
# (instant_legs: start / end point pairs, at most MAX_INSTANT_LEGS legs). A
# pierce stays on its leg; every REAL ricochet ends the leg at that impact and
# starts the next one there. Presentation / diagnostics only (the Crossfire
# tracers follow these legs instead of one false line from the muzzle to the
# final end); nothing in the sweep reads it.
# speed (32.0) and lifetime (2.0) are the parent's exports (see the top).

# Capture damage at firing time: upgrading a weapon changes future shots,
# not bullets that are already travelling through the arena. Only used as a
# fallback when no payload was supplied (simple editor tests).
# Enemy-health unit (HealthScale x100): one base damage point = 100; configure() overwrites it.
@export var damage: float = 100.0

# 1 first hit + WeaponStats.HARD_MAX_PIERCE (4) + HARD_MAX_RICOCHET (4).
const MAX_TOTAL_HITS := 9
# Ray sweeps per physics step (one per pierced enemy plus skipped corpses).
const MAX_SWEEPS_PER_STEP := 12
# resolve_instant flies at most MAX_TOTAL_HITS + 1 straight legs (see INSTANT LEGS).
const MAX_INSTANT_LEGS := MAX_TOTAL_HITS + 1
const CRIT_COLOR := Color(1.0, 0.62, 0.1)
const RICOCHET_GOLD := Color(1.0, 0.84, 0.25)
const HOT_TRAIL_LIFETIME := 0.24
# Height of the firing plane above the shooter's feet (Player fires from
# global_position + UP * 0.9); a shard looks for the floor this far below.
const SHOT_HEIGHT := 0.9
# Ray mask of a bullet: WORLD (1) | ENEMY_HIT (4); the player layer (2) is
# never part of it.
const SHOT_MASK := 1 | 4
const DamageSource := preload("res://scripts/combat/damage_source.gd")
const Provenance := preload("res://scripts/combat/hit_provenance.gd")
const Team := preload("res://scripts/combat/combat_team.gd")
const GunslingerArt := preload("res://scripts/presentation/gunslinger_pixel_art.gd")
const ScatterArt := preload("res://scripts/presentation/scattergunner_pixel_art.gd")
const DeathVisualHint := preload("res://scripts/combat/death_visual_hint.gd")

# Shared, IMMUTABLE presentation resources (see VISUAL LAYERS).
static var _crit_material: StandardMaterial3D
static var _hot_trail: ParticleProcessMaterial
static var _gold_trail: ParticleProcessMaterial
static var _halo_mesh: TorusMesh
static var _shell_mesh: SphereMesh
static var _dragon_trail: ParticleProcessMaterial
const SHELL_COLOR := Color(1.0, 0.45, 0.08, 0.6)
const DRAGON_TRAIL_LIFETIME := 0.3

# CombatController assigns a normalized horizontal direction (the parent's
# `direction`) before spawning. Normalized means length 1: multiplying it by
# speed produces the same travel speed in every direction.

# Snapshot of the attack (see scripts/upgrades/attack_payload.gd).
var payload: AttackPayload
# Rolled once per projectile by Player (Deadeye). A critical bullet stays
# critical for every pierce/ricochet hit it makes.
var critical := false
# The FIXED attack origin of this projectile (its spawn point, set by
# CombatController before it enters the tree). Predatory Hunger measures
# every struck target (first hit, pierce, ricochet) from here, never from
# the moving player or the bullet's current position. INF = no origin.
var attack_origin := Vector3.INF
var pierce_left: int = 0
var ricochet_left: int = 0
# Product of all falloff factors so far (1.0 for the first enemy).
var chain_scale: float = 1.0
var hit_count: int = 0
# Instance IDs of damaged enemies, in order (also read by validation).
var hit_log: Array[int] = []
var _hit_ids := {}
var _excluded: Array[RID] = []
# Presentation state (validation reads it; gameplay never does).
var hot := false
var incendiary := false
var shell: MeshInstance3D
var redirected := false
var ricochets_done: int = 0
var halo: MeshInstance3D
# Character Skill Expansion (see the header).
var skill_hooks: Object = null
var shrapnel_damage: float = 0.0
var _shrapnel_pending := false
# Diagnostics: true once this pellet handed its shard to the field.
var shrapnel_dropped := false
# Gunslinger pixel style (see the header); frozen at configure().
var pixel_style := false
# Scattergunner pixel style (see the header); frozen at configure().
var scatter_style := false
# true once resolve_instant() ran (see INSTANT RESOLUTION; diagnostics).
var instant := false
# true once an Ultimate renderer took over this pellet's look (Dragon Breath,
# hand_over_presentation; presentation only).
var ultimate_drawn := false
# true once this instant pellet carried its unused hit to the aimed body
# (carry_to, Crossfire aim carrier; at most once).
var carried := false
# The straight legs resolve_instant really flew, as point PAIRS: [start 0,
# end 0, start 1, end 1 ...] (see INSTANT LEGS). Empty for every other bullet.
var instant_legs := PackedVector3Array()
# resolve_instant scratch (the visitor's view of the current leg; members
# because a visitor cannot write the caller's locals).
var _instant_end := Vector3.ZERO
var _leg_redirected := false
var _leg_stopped := false
var _instant_contacts: int = 0
# Weapon death VISUAL HINT cache (see the header): the last built hint and the
# travel direction it was built for.
var _death_hint: DeathVisualHint = null
var _death_hint_direction := Vector3.INF


func configure(snapshot: AttackPayload, is_critical: bool, source_id: int = 0) -> void:
	# Called by CombatController BEFORE add_child(), so the first physics step
	# already uses the snapshot values. The frozen AttackContext names the
	# PLAYER team, the trigger's attack id and the PROJECTILE kind; it is
	# metadata only (never interceptable, never a damage formula).
	payload = snapshot
	critical = is_critical
	# PROVENANCE (combat targeting): the context also freezes the trigger's stable
	# weapon key (stamped by Player from the weapon resource) and this
	# volley's attack key; without a snapshot both stay explicitly UNKNOWN.
	var weapon_key: StringName = snapshot.weapon_key if snapshot != null else &""
	var attack_key: StringName = &""
	if snapshot != null:
		attack_key = Provenance.ATTACK_FOLLOW_UP_SHOT if snapshot.is_follow_up else Provenance.ATTACK_PRIMARY_SHOT
	context = AttackContext.new(AttackContext.TEAM_PLAYER, source_id, snapshot.attack_id if snapshot != null else 0,
		DamageSource.PROJECTILE, false, false, weapon_key, attack_key)
	if snapshot == null:
		return
	speed = snapshot.projectile_speed
	lifetime = snapshot.projectile_lifetime
	damage = snapshot.damage
	pierce_left = maxi(0, snapshot.pierce)
	ricochet_left = maxi(0, snapshot.ricochet)
	hot = snapshot.empowered
	if critical:
		# The shared (immutable) orange material marks critical bullets; the
		# cyan material of bullet.tscn is left untouched for every other bullet.
		var mesh := get_node_or_null("MeshInstance3D") as MeshInstance3D
		if mesh != null:
			mesh.material_override = shared_crit_material()
			mesh.scale = Vector3.ONE * 1.35
	if hot:
		_set_trail(shared_hot_trail(), HOT_TRAIL_LIFETIME)
	incendiary = snapshot.incendiary
	if incendiary:
		shell = MeshInstance3D.new()
		shell.name = "FlameShell"
		shell.mesh = shared_shell_mesh()
		shell.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(shell)
		if not hot:
			_set_trail(shared_dragon_trail(), DRAGON_TRAIL_LIFETIME)
	pixel_style = GunslingerArt.owns(snapshot)
	scatter_style = not pixel_style and ScatterArt.owns(snapshot)
	if pixel_style or scatter_style:
		# Drawn by a pixel renderer instead (see the two PIXEL STYLE notes).
		var core := get_node_or_null("MeshInstance3D") as MeshInstance3D
		if core != null:
			core.visible = false
		var particles := get_node_or_null("GPUParticles3D") as GPUParticles3D
		if particles != null:
			particles.emitting = false
			particles.visible = false


func hand_over_presentation() -> void:
	# DRAGON BREATH (pixel projectile presentation): the run's UltimatePixelFx draws THIS
	# incendiary pellet as a slim pixel projectile instead, so the round sphere,
	# its flame shell and the particle trail are hidden (never drawn twice). The
	# shared channel resources stay assigned; nothing here touches hit ids,
	# budgets, motion or damage. Every other bullet never calls this.
	ultimate_drawn = true
	var core := get_node_or_null("MeshInstance3D") as MeshInstance3D
	if core != null:
		core.visible = false
	if shell != null:
		shell.visible = false
	var particles := get_node_or_null("GPUParticles3D") as GPUParticles3D
	if particles != null:
		particles.emitting = false
		particles.visible = false


func arm_shrapnel(damage_share: float) -> void:
	# CombatController, for a pellet whose ShrapnelContext ticket was granted.
	if is_finite(damage_share) and damage_share > 0.0:
		shrapnel_damage = damage_share
		_shrapnel_pending = true


func has_pending_shrapnel() -> bool:
	return _shrapnel_pending


func _drop_shrapnel(point: Vector3) -> void:
	# At most once per pellet (see SHRAPNEL CHARGE). The trigger's own floor
	# is the shooter's height at firing time.
	if not _shrapnel_pending:
		return
	_shrapnel_pending = false
	if skill_hooks == null or not is_instance_valid(skill_hooks) or payload == null:
		return
	var floor_y := (attack_origin.y if attack_origin.is_finite() else point.y) - SHOT_HEIGHT
	shrapnel_dropped = bool(skill_hooks.call("drop_shrapnel", point, floor_y, shrapnel_damage, payload.attack_id))


static func shared_crit_material() -> StandardMaterial3D:
	if _crit_material == null:
		_crit_material = StandardMaterial3D.new()
		_crit_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		_crit_material.albedo_color = CRIT_COLOR
	return _crit_material


static func shared_hot_trail() -> ParticleProcessMaterial:
	# Fire: white-hot yellow at the bullet, fading through orange to red.
	if _hot_trail == null:
		_hot_trail = _make_trail(PackedColorArray([Color(1.0, 0.95, 0.55, 1.0), Color(1.0, 0.45, 0.08, 0.9),
			Color(0.75, 0.08, 0.02, 0.0)]), 0.42, 0.6)
	return _hot_trail


static func shared_gold_trail() -> ParticleProcessMaterial:
	if _gold_trail == null:
		_gold_trail = _make_trail(PackedColorArray([Color(1.0, 0.95, 0.6, 1.0), RICOCHET_GOLD,
			Color(1.0, 0.7, 0.1, 0.0)]), 0.2, 0.35)
	return _gold_trail


static func shared_halo_mesh() -> TorusMesh:
	# A flat gold ring around the bullet (top-down readable "spark" marker).
	if _halo_mesh == null:
		_halo_mesh = TorusMesh.new()
		_halo_mesh.inner_radius = 0.17
		_halo_mesh.outer_radius = 0.25
		_halo_mesh.rings = 12
		_halo_mesh.ring_segments = 6
		var material := StandardMaterial3D.new()
		material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		material.albedo_color = RICOCHET_GOLD
		_halo_mesh.material = material
	return _halo_mesh


static func shared_shell_mesh() -> SphereMesh:
	# Dragon Breath: a flat-shaded flame shell clearly larger than the pellet.
	if _shell_mesh == null:
		_shell_mesh = SphereMesh.new()
		_shell_mesh.radius = 0.24
		_shell_mesh.height = 0.48
		_shell_mesh.radial_segments = 8
		_shell_mesh.rings = 4
		var material := StandardMaterial3D.new()
		material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		material.albedo_color = SHELL_COLOR
		_shell_mesh.material = material
	return _shell_mesh


static func shared_dragon_trail() -> ParticleProcessMaterial:
	# Dragon Breath: a thicker, redder fire trail than Hot Barrel's.
	if _dragon_trail == null:
		_dragon_trail = _make_trail(PackedColorArray([Color(1.0, 0.8, 0.3, 1.0), Color(1.0, 0.35, 0.05, 0.9),
			Color(0.55, 0.05, 0.02, 0.0)]), 0.5, 0.8)
	return _dragon_trail


static func _make_trail(colors: PackedColorArray, scale_min: float, scale_max: float) -> ParticleProcessMaterial:
	var gradient := Gradient.new()
	gradient.colors = colors
	gradient.offsets = PackedFloat32Array([0.0, 0.45, 1.0])
	var ramp := GradientTexture1D.new()
	ramp.gradient = gradient
	var material := ParticleProcessMaterial.new()
	material.scale_min = scale_min
	material.scale_max = scale_max
	material.color_ramp = ramp
	return material


func _set_trail(material: ParticleProcessMaterial, trail_lifetime: float = -1.0) -> void:
	var trail := get_node_or_null("GPUParticles3D") as GPUParticles3D
	if trail == null:
		return
	trail.process_material = material
	if trail_lifetime > 0.0:
		trail.lifetime = trail_lifetime


func get_trail_material() -> Material:
	var trail := get_node_or_null("GPUParticles3D") as GPUParticles3D
	return trail.process_material if trail != null else null


func _mark_redirected() -> void:
	# First REAL redirect: gold halo; gold trail unless the fire trail of a
	# hot salvo already owns that channel. Later redirects change nothing.
	ricochets_done += 1
	if redirected:
		return
	redirected = true
	if halo == null and not pixel_style and not scatter_style:
		halo = MeshInstance3D.new()
		halo.name = "RicochetHalo"
		halo.mesh = shared_halo_mesh()
		halo.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(halo)
	if not hot and not incendiary:
		_set_trail(shared_gold_trail())


func _on_range_end() -> void:
	# ProjectileAttack3D hook: the lifetime ran out (checked before any motion,
	# so the bullet cannot hit afterwards). Range end: a selected pellet leaves
	# its shard where it stopped.
	_drop_shrapnel(global_position)
	queue_free()


func _resolve_segment(from: Vector3, to: Vector3) -> bool:
	# ProjectileAttack3D hook: sweep the entire movement segment instead of
	# checking only the end (a fast bullet could otherwise jump through an
	# enemy between frames). The mask is WORLD (1) | ENEMY_HIT (4); the player
	# layer (2) is never part of it. The bullet is a Node3D with a visible
	# mesh, not a physics body; this ray sweep is what detects collisions.
	# A pierced enemy does not stop the sweep: the rest of this step's segment
	# is checked again from the impact point (CONTINUE), with every enemy hit
	# so far excluded. Corpses still present in this physics snapshot are
	# also excluded and the sweep repeats (SKIP), rather than wasting the
	# bullet. With no (further) collision, or once the sweep bound is spent,
	# the movement is committed (true).
	var outcome := sweep_segment(from, to, SHOT_MASK, _excluded, MAX_SWEEPS_PER_STEP, _visit_flight)
	return outcome.x != Kernel.STOPPED


func _visit_flight(hit: Dictionary) -> int:
	# One ray contact of an ordinary flight step (see _resolve_segment).
	var collider := hit["collider"] as Node
	if collider == null or _hit_ids.has(collider.get_instance_id()) \
			or (collider.has_method("can_take_damage") and not collider.can_take_damage()):
		return Kernel.SKIP
	# Enemies provide take_hit(); ordinary environment bodies do not. This
	# keeps the bullet independent of a specific enemy script type. A wall
	# stops the bullet without receiving damage (no wall bounces).
	if not collider.has_method("take_hit"):
		# A wall contact never leaves a shard (Shrapnel Charge).
		_shrapnel_pending = false
		queue_free()
		return Kernel.STOP
	var impact: Vector3 = hit["position"]
	_strike(collider)
	# Pixel accent of this REAL contact (reduced when the bullet pierces on).
	_report_pixel(&"on_pixel_contact", impact, pierce_left > 0 and hit_count < MAX_TOTAL_HITS)
	# First enemy contact: a selected pellet drops its one shard here; later
	# pierces/ricochets of the same pellet never drop another.
	_drop_shrapnel(impact)
	_excluded.append(hit["rid"])
	if hit_count >= MAX_TOTAL_HITS:
		queue_free()
		return Kernel.STOP
	if pierce_left > 0:
		# PIERCE BEFORE RICOCHET: the pierce budget is always spent first.
		pierce_left -= 1
		chain_scale *= payload.pierce_damage_keep
		return Kernel.CONTINUE
	if ricochet_left > 0 and _ricochet_from(impact):
		return Kernel.STOP
	# Budgets spent: this impact consumes the projectile.
	queue_free()
	return Kernel.STOP


func resolve_instant(reach: float) -> Vector3:
	# See INSTANT RESOLUTION. Returns the point where this bullet's path ended
	# (its last impact, the wall that stopped it, or the far end of the ray).
	# After a ricochet that point is the end of the LAST leg, not of a line from
	# the muzzle: the real piecewise path is instant_legs (see INSTANT LEGS).
	# SHRAPNEL: a selected pellet still drops its one shard at its first enemy
	# contact; without any contact (and without a wall) the shard lands where
	# the ORDINARY pellet's range would have ended.
	# Each leg is the SAME kernel sweep as an ordinary step (_visit_instant is
	# _visit_flight with the leg bookkeeping instead of freeing the node).
	if instant or not is_inside_tree() or is_queued_for_deletion() or not is_finite(reach) or reach <= 0.0:
		return global_position
	instant = true
	instant_legs.clear()
	# The whole path is resolved here: this node never takes an ordinary
	# flight step afterwards (it is freed at the end of the frame).
	set_physics_process(false)
	var ordinary_end := global_position + direction * maxf(speed * lifetime, 0.0)
	var from := global_position
	var legs := 0
	_instant_end = global_position
	_instant_contacts = 0
	# One leg per straight flight; a real ricochet starts the next leg.
	while legs <= MAX_TOTAL_HITS:
		legs += 1
		var leg_start := from
		var target := from + direction * reach
		_leg_redirected = false
		_leg_stopped = false
		sweep_segment(from, target, SHOT_MASK, _excluded, MAX_SWEEPS_PER_STEP, _visit_instant)
		if _leg_redirected:
			# This leg really ended at the impact that redirected the bullet;
			# the next leg starts where the ricochet placed it.
			from = global_position
			_record_instant_leg(leg_start, _instant_end)
			continue
		if not _leg_stopped:
			# Nothing (more) on the line: the path leaves the live world.
			_instant_end = target
			if _instant_contacts == 0 and legs == 1:
				_drop_shrapnel(ordinary_end)
		_record_instant_leg(leg_start, _instant_end)
		break
	_shrapnel_pending = false
	queue_free()
	return _instant_end


func _visit_instant(hit: Dictionary) -> int:
	# One ray contact of an instant leg (see resolve_instant).
	var collider := hit["collider"] as Node
	if collider == null or _hit_ids.has(collider.get_instance_id()) \
			or (collider.has_method("can_take_damage") and not collider.can_take_damage()):
		return Kernel.SKIP
	var impact: Vector3 = hit["position"]
	_instant_end = impact
	if not collider.has_method("take_hit"):
		# A wall stops the bullet (and never leaves a shard).
		_shrapnel_pending = false
		_leg_stopped = true
		return Kernel.STOP
	_strike(collider)
	_instant_contacts += 1
	_report_pixel(&"on_pixel_contact", impact, pierce_left > 0 and hit_count < MAX_TOTAL_HITS)
	_drop_shrapnel(impact)
	_excluded.append(hit["rid"])
	if hit_count >= MAX_TOTAL_HITS:
		_leg_stopped = true
		return Kernel.STOP
	if pierce_left > 0:
		pierce_left -= 1
		chain_scale *= payload.pierce_damage_keep
		return Kernel.CONTINUE
	if ricochet_left > 0 and _ricochet_from(impact):
		_leg_redirected = true
		return Kernel.STOP
	_leg_stopped = true
	return Kernel.STOP


func carry_to(target: Node3D, carried_direction: Vector3, point: Vector3) -> bool:
	# CROSSFIRE AIM CARRIER (guaranteed aim; crossfire_effect.gd): a pellet that
	# resolved instantly and struck NOTHING hands its one unused hit to the
	# aimed body (the trigger's spread straddled it). It is THIS pellet's own
	# _strike (payload damage, its crit roll, knockback, Heavy Impact, Powder
	# Mark, note_direct_hit, PROJECTILE kind): never extra damage, at most once.
	if not instant or carried or hit_count > 0 or target == null or not is_instance_valid(target) \
			or not target.has_method("take_hit") or _hit_ids.has(target.get_instance_id()):
		return false
	if target.has_method("can_take_damage") and not bool(target.call("can_take_damage")):
		return false
	carried = true
	var flat := Vector3(carried_direction.x, 0.0, carried_direction.z)
	if flat.length_squared() > 0.000001:
		direction = flat.normalized()
	_strike(target)
	_report_pixel(&"on_pixel_contact", point, false)
	return true


func _record_instant_leg(leg_start: Vector3, leg_end: Vector3) -> void:
	# See INSTANT LEGS. Bounded; a leg beyond the bound is simply not recorded
	# (the sweep itself never depends on this list).
	if instant_legs.size() >= MAX_INSTANT_LEGS * 2:
		return
	instant_legs.append(leg_start)
	instant_legs.append(leg_end)


func instant_leg_count() -> int:
	return instant_legs.size() >> 1


func _strike(collider: Node) -> void:
	# Apply one hit using the snapshot's damage formula. take_hit() returns
	# true when it killed; survivors may be pushed by Heavy Impact.
	# Powder Mark counts the contact BEFORE the damage (see the header), so a
	# marking third hit that also kills still detonates.
	if skill_hooks != null and payload != null and payload.powder_mark_fraction > 0.0 \
			and is_instance_valid(skill_hooks) and collider is Node3D:
		skill_hooks.call("on_projectile_contact", collider, payload)
	var amount := damage
	if payload != null:
		# A real bullet's strike is a DIRECT weapon hit: the trait factor
		# frozen into its payload applies here, once (neutral 1.0 otherwise);
		# Predator's elite-and-boss factor is chosen by THIS collider.
		amount = payload.direct_hit_damage(payload.hit_damage(collider, critical, chain_scale, attack_origin), collider)
	var result: Variant
	if context != null and collider.has_method("take_provenanced_hit"):
		# PROVENANCE (combat targeting): the SAME accepted-hit transaction with this
		# flight's frozen provenance (PROJECTILE kind, the player's default
		# policy permits DAMAGE on enemies), so a lethal hit freezes the
		# real source / weapon / attack into the victim's DeathContext.
		# A body already queued for deletion refuses the offer (false, no
		# damage): a removal in progress is never turned into a death.
		# Weapon death presentation: plus this strike's frozen visual hint (see VISUAL HINT); a
		# provenance no hint can be built from keeps the plain provenanced offer.
		var hint := _visual_hint()
		if hint != null:
			result = collider.take_provenanced_hit(amount, context.get_hit_provenance(), hint)
		else:
			result = collider.take_provenanced_hit(amount, context.get_hit_provenance())
	elif collider.has_method("take_attributed_hit"):
		result = collider.take_attributed_hit(amount, DamageSource.PROJECTILE)
	else:
		result = collider.take_hit(amount)
	# Duck-typed targets may return nothing; only a real `true` means a kill.
	var killed: bool = result is bool and bool(result)
	# ULTIMATES: one DIRECT weapon hit (qualified combat time, Dragon Breath
	# ignition). Only real bullets report it; Ultimate projectiles never do.
	if skill_hooks != null and is_instance_valid(skill_hooks) and skill_hooks.has_method("note_direct_hit") \
			and collider is Node3D:
		skill_hooks.call("note_direct_hit", collider, payload, killed)
	hit_count += 1
	_hit_ids[collider.get_instance_id()] = true
	hit_log.append(collider.get_instance_id())
	if critical and hit_count == 1:
		# One crit cue per projectile (not per pierce), and GameAudio throttles
		# the crit group so a 7-bullet fan cannot stack seven pings.
		GameAudio.play_sfx(&"crit_hit")
	# The PUSH effect is a separate permission of the same policy (the player
	# default permits it on enemies, so knockback is exactly as before).
	if not killed and payload != null and payload.knockback > 0.0 and collider.has_method("apply_knockback") \
			and _may_push(collider):
		collider.apply_knockback(direction, payload.knockback)
		# Heavy Impact: arm the survivor with this trigger's shared budget. The
		# enemy accepts only while it really carries the knockback.
		if payload.impact != null and collider.has_method("arm_impact"):
			collider.arm_impact(payload.impact)


func _visual_hint() -> DeathVisualHint:
	# This strike's frozen presentation hint (see VISUAL HINT): rebuilt only
	# when the real travel direction changed since the last strike.
	if context == null:
		return null
	if _death_hint == null or _death_hint_direction != direction:
		_death_hint = DeathVisualHint.for_projectile(context.get_hit_provenance(), direction) as DeathVisualHint
		_death_hint_direction = direction
	return _death_hint


func _may_push(collider: Node) -> bool:
	# Bullet receivers are enemy-hit-layer bodies (SHOT_MASK), i.e. enemies.
	# An unconfigured bullet (no context) keeps the historical behaviour.
	if context == null:
		return true
	return context.permits(Team.ENEMY, collider.get_instance_id(), Team.EFFECT_PUSH)


func _ricochet_from(impact: Vector3) -> bool:
	# Redirect towards the nearest enemy this bullet has NOT hit yet. Returns
	# false when no such enemy is in range, so the caller frees the bullet.
	var target := _find_ricochet_target(impact)
	if target == null:
		return false
	ricochet_left -= 1
	chain_scale *= payload.ricochet_damage_keep
	global_position = Vector3(impact.x, global_position.y, impact.z)
	var offset := target.global_position - global_position
	offset.y = 0.0
	direction = offset.normalized()
	# Guarantee enough flight time to reach anything inside ricochet_range.
	# Bounded: it can only happen once per remaining ricochet.
	lifetime = maxf(lifetime, payload.ricochet_range / maxf(speed, 1.0) + 0.1)
	GameAudio.play_sfx(&"ricochet")
	_mark_redirected()
	_report_pixel(&"on_pixel_ricochet", global_position, false)
	return true


func _report_pixel(hook: StringName, point: Vector3, pierces: bool) -> void:
	# Owned bullets only (see the two PIXEL STYLE notes); one call per real event.
	if scatter_style:
		# Scattergunner pellets report contacts only (the shotgun never
		# ricochets; a redirect of such a pellet would stay undrawn).
		if hook == &"on_pixel_contact" and skill_hooks != null and is_instance_valid(skill_hooks) \
				and skill_hooks.has_method(&"on_scatter_contact"):
			skill_hooks.call(&"on_scatter_contact", point, direction, pierces)
		return
	if not pixel_style or skill_hooks == null or not is_instance_valid(skill_hooks) or not skill_hooks.has_method(hook):
		return
	if hook == &"on_pixel_contact":
		skill_hooks.call(hook, point, direction, critical, pierces)
	else:
		skill_hooks.call(hook, point, direction)


func _find_ricochet_target(from: Vector3) -> Node3D:
	# Linear scan of the live enemy group (the director caps it at the shipped
	# 240). It runs once per ricochet event, not per frame; a spatial query is
	# a candidate if native profiling with Ricochet builds shows it.
	var best: Node3D = null
	var best_distance := payload.ricochet_range * payload.ricochet_range
	for node in get_tree().get_nodes_in_group("enemies"):
		var enemy := node as Node3D
		if enemy == null or _hit_ids.has(enemy.get_instance_id()):
			continue
		if enemy.has_method("can_take_damage") and not enemy.can_take_damage():
			continue
		var offset := enemy.global_position - from
		offset.y = 0.0
		var distance := offset.length_squared()
		# Skip a target exactly at the impact point: it has no direction.
		if distance < 0.0001 or distance > best_distance:
			continue
		best = enemy
		best_distance = distance
	return best
