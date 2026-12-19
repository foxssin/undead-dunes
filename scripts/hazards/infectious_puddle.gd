extends Node3D

# ---------------------------------------------------------------------------
# One temporary infectious ground hazard, e.g. the puddle a
# Bloated Zombie leaves when it dies.
#
# WHO DOES WHAT
# HazardField (scripts/hazards/hazard_field.gd) creates, advances, evicts
# and frees these nodes. The Arena's contact poll asks the field for a
# hazard under the player and then judges the hit with the SAME code as a
# zombie bite (CombatController._try_contact_hit -> RunState.apply_player_hit
# with THIS field's frozen profile), so global hit immunity, Sand Step
# protection and the cures-before-contact order apply automatically. This
# node itself never damages anything; it only:
#   - shows its warning, active and fading looks;
#   - answers contains_point() (a horizontal circle test), can_infect() (the
#     live-field gate) and current_player_attack() (player health: its frozen
#     hp_damage / infects profile, null while harmless);
#   - ages when the field calls advance(delta) and reports phase changes.
#
# PHASES (a tiny state machine, all time is ACTIVE play time)
#   WARNING  definition.warning_seconds (0.6 s): an outline ring at the exact
#            radius blinks and an inner disc grows towards it. Harmless.
#   ACTIVE   definition.active_seconds: full disc with rising bubbles. Infects.
#   FADING   definition.fade_seconds: everything fades out. Harmless.
#   DONE     the field frees the node.
# evict() (the field's cap policy) jumps straight to a short FADING.
#
# WHY NO TIMERS, TWEENS OR AREA3D
# advance() is only called by HazardField.advance(), which the Arena calls
# only while PLAYING, so pause menus, upgrade modals and result screens
# freeze the warning, the lifetime, the bubbles and the fade together, and
# no callback can fire after a run ended. A geometric circle test needs no
# physics query flush and works the same in every physics step.
# ---------------------------------------------------------------------------

enum Phase { WARNING, ACTIVE, FADING, DONE }

# Events returned by advance().
const EVENT_NONE := &""
const EVENT_ACTIVATED := &"activated"
const EVENT_DONE := &"done"
# Eviction fades faster than a natural expiry.
const EVICT_FADE_SECONDS := 0.25
const BUBBLE_COUNT := 4

# SHAPED HAZARDS (Gravebound Pursuer pieces): an optional HazardShape
# (scripts/hazards/hazard_shape.gd) replaces the circle. contains_point() and
# the drawn fill/rim then come from that ONE model (marked area == hurt area),
# and the shape's extra_warning is added to this node's own warning (staggered
# eruptions). Without a shape every line below behaves exactly as before.
const MAX_SPIKES := 10
# Share of a QUAKE piece's own warning after which its slabs tremble.
const QUAKE_TREMOR_FROM := 0.6
const SharedGeometry := preload("res://scripts/presentation/shared_geometry.gd")
# Shared planar circle test of contains_point() (combat lifecycle primitive).
const EffectQueries := preload("res://scripts/combat/effect_queries.gd")
# PIXEL-ART HAZARDS (presentation only): circle hazards whose id has a style in
# HazardPixelArt.STYLE_BY_ID (boss_slam, boss_pulse, infectious_puddle) get one
# HazardPixelView child instead of the smooth disc/ring/bubbles below. It is
# driven from _update_visual() with the same phase clock, so contact, phases,
# eviction and caps are untouched. Every other id keeps the code below as is.
const PixelArt := preload("res://scripts/hazards/hazard_pixel_art.gd")
const PixelView := preload("res://scripts/hazards/hazard_pixel_view.gd")
# GRAVE QUAKE PIXEL VIEW (Abomination pixel effects, presentation only, narrowly opt-in): a
# SHAPED hazard whose id is abomination_quake AND whose shape is an ARC with
# Style.QUAKE (AbominationQuakeView.applies_to) gets one AbominationQuakeView
# child instead of the smooth fill/rim/slab meshes below, driven from
# _update_visual() with this node's own phase clock. The HazardShape model,
# contains_point(), phases, eviction, caps and cues are untouched; every other
# shaped hazard (PLAIN, foreign ids; the Pursuer's exact pairs get their own
# PursuerHazardView, see below) keeps _build_shaped_visual().
const QuakeView := preload("res://scripts/presentation/abomination_quake_view.gd")
# WEEPING POOL PIXEL VIEW (Saint pixel effects, presentation only, narrowly opt-in): a
# CIRCLE hazard (no shape) whose id is saint_pool (SaintPoolView.applies_to)
# gets one SaintPoolView child instead of the smooth disc/ring/bubbles, driven
# from _update_visual() with this node's own phase clock. contains_point(),
# phases, eviction, caps and cues are untouched; every other id is unchanged.
const SaintPoolView := preload("res://scripts/presentation/saint_pool_view.gd")
# GRAVEBOUND PURSUER PIXEL VIEW (Pursuer pixel effects, presentation only, narrowly
# opt-in): ONLY the exact pairs pursuer_cleave + SECTOR + BLADE,
# pursuer_furrow + LANE + BONES and pursuer_ring + ARC + BONES
# (PursuerHazardView.applies_to) get one PursuerHazardView child instead of
# the smooth fill/rim/spike meshes below, driven from _update_visual() with
# this node's own phase clock. The HazardShape model, contains_point(),
# phases, eviction, caps and cues are untouched; every other id / kind /
# style keeps _build_shaped_visual() or its own view.
const PursuerView := preload("res://scripts/presentation/pursuer_hazard_view.gd")
# PLAYER HIT PROFILE (player health; see current_player_attack).
const AttackContextScript := preload("res://scripts/combat/attack_context.gd")
# ESCALATED SLAM ORBIT (escalation Phase 2, docs/ARCHITECTURE.md "Escalated slam
# orbit"; opt-in per node, null for every other hazard). The HazardField
# attaches a frozen HazardOrbit (scripts/hazards/hazard_orbit.gd) right after
# creating one of the six OUTER boss_pulse columns of an ESCALATED Abomination
# slam. Then, and only then:
#   MOTION   the node's ground position is the orbit point at its own ACTIVE
#            clock (HazardOrbit MOTION): fixed in WARNING, 30 deg/s for the
#            1.5 s ACTIVE phase (45 deg), frozen in FADING and when evicted.
#   CONTACT  contains_point() tests the disc swept along the arc travelled since
#            the field's last end_orbit_step() (once per PLAYING physics step):
#            the player poll and the enemy resolve of that step judge every
#            position the column really occupied (no tunnelling, no static old
#            footprint). contact_sight_clear(): ONE world ray from the swept
#            arc's closest point to the player (nothing is hit behind scenery).
#   VISUAL   the column's own pixel view moves with the node; one
#            OrbitSweepView child shows the swept footprint + direction during
#            WARNING and the remaining footprint during ACTIVE.
# Phases, profile (30 HP, no infection), caps, eviction and cues are untouched.
const HazardOrbitScript := preload("res://scripts/hazards/hazard_orbit.gd")
const OrbitSweepView := preload("res://scripts/presentation/orbit_sweep_view.gd")
const OrbitEffectQueries := preload("res://scripts/combat/effect_queries.gd")

var definition: HazardDefinition
var shape: HazardShape = null
var phase: Phase = Phase.WARNING
# Seconds spent in the current phase and in total.
var phase_time: float = 0.0
var age: float = 0.0
var evicted := false
var _warning_burst: Sprite3D
# Creation order inside the field (smaller = older), used for eviction.
var spawn_order: int = 0
var _fade_seconds: float = 0.6

var _disc: MeshInstance3D
var _ring: MeshInstance3D
var _disc_material: StandardMaterial3D
var _ring_material: StandardMaterial3D
var _bubbles: Array[MeshInstance3D] = []
var _spikes: Array[MeshInstance3D] = []
var _pixel_view: PixelView = null
var _quake_view: QuakeView = null
var _saint_pool_view: SaintPoolView = null
var _pursuer_view: PursuerView = null
# The frozen PLAYER HIT PROFILE of this field (set in configure()).
var _attack: AttackContextScript = null
# ENEMY EFFECT (docs/ARCHITECTURE.md "Enemy interactions"): the frozen
# EnemyEffectContext of an OPTED-IN piece (Bloated death poison, selected boss
# ground attacks), attached by HazardField right after creation; null for
# every other hazard. This node NEVER damages enemies itself and never reads
# the context: the run's EnemyInteractions step asks the field for ACTIVE
# pieces (can_infect) and judges targets against THIS node's own geometry
# (the same circle / HazardShape the player contact uses). Phases, warning,
# visuals, eviction, caps and the player contact are untouched.
var enemy_effect: RefCounted = null
# ESCALATED SLAM ORBIT state (see above; untouched without an orbit).
var orbit: RefCounted = null
var orbit_start_angle: float = 0.0
var orbit_angle: float = 0.0
var orbit_swept_from: float = 0.0
var orbit_active_elapsed: float = 0.0
var orbit_frozen := false
var _orbit_view: OrbitSweepView = null
var _orbit_queries: OrbitEffectQueries = null
# Diagnostics.
var orbit_contact_rays: int = 0
var orbit_contact_blocked: int = 0


func configure(source: HazardDefinition, order: int, hazard_shape: HazardShape = null) -> void:
	# Call before add_child(). Always works on a sanitized copy.
	definition = (source if source != null else HazardDefinition.new()).sanitized()
	spawn_order = order
	# PLAYER HIT PROFILE (player health): frozen ONCE, now, from the sanitized copy
	# (an ENVIRONMENT attack owned by this node; a harmless definition keeps a
	# no-op profile that the judge refuses).
	_attack = AttackContextScript.new(AttackContextScript.TEAM_ENVIRONMENT, get_instance_id(), 0, 0,
		definition.infects, false, &"", definition.attack_key, null, definition.hp_damage)
	_fade_seconds = definition.fade_seconds
	shape = hazard_shape.sanitized() if hazard_shape != null else null
	if shape != null:
		# The private copy carries this piece's staggered warning (bounded by
		# HazardShape.HARD_MAX_EXTRA_WARNING); the shared resource is untouched.
		definition.warning_seconds += shape.extra_warning
		# HazardShape ACTIVE OVERRIDE (opt-in, bounded there; the Grave Quake's
		# short bands). Pieces without it keep the definition's active time.
		if shape.has_active_override():
			definition.active_seconds = shape.active_override


func _ready() -> void:
	if definition == null:
		configure(null, 0)
	add_to_group(&"hazards")
	_build_visual()
	if definition.warning_burst != null and phase == Phase.WARNING:
		var burst := definition.warning_burst.instantiate()
		if burst is Sprite3D:
			_warning_burst = burst
			add_child(burst)
		else:
			burst.free()
			push_warning("Expected a Sprite3D warning burst.")
	_update_visual()


func is_active() -> bool:
	return phase == Phase.ACTIVE


func is_live() -> bool:
	# Counts towards the per-kind cap (WARNING or ACTIVE, not fading).
	return phase == Phase.WARNING or phase == Phase.ACTIVE


func can_infect() -> bool:
	# Is this field LIVE (ACTIVE, not evicted, in the tree)? The legacy name of
	# the "real active field" gate; whether a live field harms is its profile.
	return phase == Phase.ACTIVE and not evicted and is_inside_tree()


func current_player_attack() -> AttackContextScript:
	# PLAYER HIT JUDGE question (player health): the frozen profile while the field is
	# ACTIVE and the profile does something, else null (harmless). No ledger:
	# the global immunity alone spaces repeated hits of a field.
	if not can_infect() or _attack == null or not _attack.affects_player():
		return null
	return _attack


func get_player_attack() -> AttackContextScript:
	# The frozen profile in every phase (tests, inspector); never a judge path.
	return _attack


func contains_point(point: Vector3) -> bool:
	# Horizontal distance from the centre, see HazardDefinition.contact_margin.
	# A shaped hazard asks its HazardShape (world X/Z anchored at the shape's
	# own anchor, which is where the field placed this node).
	if shape != null:
		return shape.contains_point(point, definition.contact_margin)
	if orbit != null:
		# ESCALATED SLAM ORBIT: the disc swept along this step's arc.
		return orbit_contains(point, definition.contact_margin)
	# The shared inclusive planar circle test (EffectQueries AREA TARGET
	# SELECTION); this stays a PLAYER contact rule, never enemy damage.
	return EffectQueries.within_flat_reach(global_position, point, definition.radius + definition.contact_margin)


# ------------------------------------------------------ escalated slam orbit --

func attach_orbit(value: RefCounted) -> bool:
	# HazardField, right after creating this node (in the tree, placed). Once.
	if value == null or orbit != null or shape != null or phase != Phase.WARNING or not is_inside_tree():
		return false
	orbit = value
	orbit_start_angle = float(orbit.call(&"bearing_of", global_position))
	orbit_angle = orbit_start_angle
	orbit_swept_from = orbit_start_angle
	orbit_active_elapsed = 0.0
	# Exactly on the frozen ring (the field placed it there; float noise only).
	global_position = orbit.call(&"point_at", orbit_angle, global_position.y)
	orbit.call(&"register", self)
	_orbit_view = OrbitSweepView.new()
	add_child(_orbit_view)
	_orbit_view.setup()
	_update_orbit_view()
	return true


func orbit_final_angle() -> float:
	if orbit == null:
		return 0.0
	return float(orbit.call(&"angle_at", orbit_start_angle, float(orbit.get(&"active_seconds"))))


func orbit_contains(point: Vector3, margin: float) -> bool:
	# The column disc (radius + margin) swept along the arc since the last
	# physics consumption (HazardOrbit SWEPT ARC CONTACT).
	if orbit == null:
		return false
	var reach := definition.radius + maxf(margin, 0.0)
	return HazardOrbitScript.arc_distance(point, orbit.get(&"center"), float(orbit.get(&"radius")), orbit_swept_from,
		orbit_angle) <= reach


func orbit_closest_point(point: Vector3) -> Vector3:
	# The swept arc's point closest to `point` (at this node's ground height):
	# the reference point of every sight ray of this step.
	if orbit == null:
		return global_position
	var closest: Vector3 = HazardOrbitScript.arc_closest(point, orbit.get(&"center"), float(orbit.get(&"radius")),
		orbit_swept_from, orbit_angle)
	return Vector3(closest.x, global_position.y, closest.z)


func orbit_sweep_extent() -> float:
	# The chord of this step's swept arc (candidate queries grow by it).
	if orbit == null:
		return 0.0
	var r := float(orbit.get(&"radius"))
	return 2.0 * r * sin(minf(absf(orbit_angle - orbit_swept_from), PI) * 0.5)


func end_orbit_step() -> void:
	# HazardField.end_orbit_step (end of every PLAYING physics step): the next
	# step's swept arc starts where this one ended.
	orbit_swept_from = orbit_angle


func contact_sight_clear(point: Vector3) -> bool:
	# PLAYER contact of an orbiting column: ONE world ray from the swept arc's
	# closest point to the player (scenery blocks). A shaped piece that opted in
	# (HazardShape SIGHT CHECK, the Gravekeeper's shovel fan) casts ONE ray from
	# its anchor instead. Every other hazard keeps the old rule (no ray, true).
	if orbit == null:
		if shape != null and shape.sight_check:
			return _shape_sight_clear(point)
		return true
	var world := get_world_3d()
	var space: PhysicsDirectSpaceState3D = world.direct_space_state if world != null else null
	if space == null:
		return false
	if _orbit_queries == null:
		_orbit_queries = OrbitEffectQueries.new()
	var lift := Vector3.UP * OrbitEffectQueries.AREA_SIGHT_HEIGHT
	orbit_contact_rays += 1
	var clear := _orbit_queries.line_clear(space, orbit_closest_point(point) + lift, point + lift)
	if not clear:
		orbit_contact_blocked += 1
	return clear


func _shape_sight_clear(point: Vector3) -> bool:
	# SIGHT CHECK: scenery between the piece's anchor (the swinging boss) and
	# the player blocks the hit. Counted in the orbit ray diagnostics as well.
	var world := get_world_3d()
	var space: PhysicsDirectSpaceState3D = world.direct_space_state if world != null else null
	if space == null:
		return false
	if _orbit_queries == null:
		_orbit_queries = OrbitEffectQueries.new()
	var lift := Vector3.UP * OrbitEffectQueries.AREA_SIGHT_HEIGHT
	var from := Vector3(shape.anchor.x, global_position.y, shape.anchor.y)
	orbit_contact_rays += 1
	var clear := _orbit_queries.line_clear(space, from + lift, Vector3(point.x, global_position.y, point.z) + lift)
	if not clear:
		orbit_contact_blocked += 1
	return clear


func _advance_orbit() -> void:
	# MOTION (HazardOrbit): a pure function of this node's own ACTIVE clock.
	if orbit == null:
		return
	if not orbit_frozen:
		var active := float(orbit.get(&"active_seconds"))
		if phase == Phase.ACTIVE:
			orbit_active_elapsed = minf(phase_time, active)
		elif phase == Phase.FADING or phase == Phase.DONE:
			# A natural end: exactly the full sweep (evict() froze it earlier).
			orbit_active_elapsed = active
			orbit_frozen = true
	orbit_angle = float(orbit.call(&"angle_at", orbit_start_angle, orbit_active_elapsed))
	global_position = orbit.call(&"point_at", orbit_angle, global_position.y)


func _update_orbit_view() -> void:
	if _orbit_view == null or orbit == null:
		return
	var final_angle := orbit_final_angle()
	var direction := float(orbit.get(&"direction"))
	var column_radius := definition.radius + definition.contact_margin
	if phase == Phase.WARNING and not evicted:
		_orbit_view.show_arc(orbit.get(&"center"), float(orbit.get(&"radius")), column_radius, orbit_start_angle,
			final_angle, direction, global_position.y)
	elif phase == Phase.ACTIVE and not evicted:
		_orbit_view.show_arc(orbit.get(&"center"), float(orbit.get(&"radius")), column_radius, orbit_angle,
			final_angle, direction, global_position.y)
	else:
		_orbit_view.hide_arc()


func get_orbit_view() -> OrbitSweepView:
	return _orbit_view


func orbit_snapshot() -> Dictionary:
	# Diagnostics (tests, inspector; a new dictionary per call).
	if orbit == null:
		return {}
	return {"start": orbit_start_angle, "angle": orbit_angle, "swept_from": orbit_swept_from,
		"final": orbit_final_angle(), "elapsed": orbit_active_elapsed, "frozen": orbit_frozen,
		"contact_rays": orbit_contact_rays, "contact_blocked": orbit_contact_blocked,
		"view": _orbit_view.state() if _orbit_view != null else {}}


func advance(delta: float) -> StringName:
	# Called by HazardField while PLAYING. Returns EVENT_ACTIVATED on the
	# WARNING -> ACTIVE step and EVENT_DONE once fully faded (the field then
	# frees this node). A long frame may cross several phases; the loop is
	# bounded because every phase has a positive length.
	if phase == Phase.DONE or not is_finite(delta) or delta <= 0.0:
		return EVENT_NONE
	age += delta
	phase_time += delta
	var event := EVENT_NONE
	var guard := 0
	while guard < 4:
		guard += 1
		if phase == Phase.WARNING and phase_time >= definition.warning_seconds:
			phase_time -= definition.warning_seconds
			phase = Phase.ACTIVE
			event = EVENT_ACTIVATED
		elif phase == Phase.ACTIVE and phase_time >= definition.active_seconds:
			phase_time -= definition.active_seconds
			phase = Phase.FADING
		elif phase == Phase.FADING and phase_time >= _fade_seconds:
			phase = Phase.DONE
			event = EVENT_DONE
			break
		else:
			break
	if orbit != null:
		# ESCALATED SLAM ORBIT: the position follows this node's own clock.
		_advance_orbit()
		_update_orbit_view()
	_update_visual()
	return event


func evict() -> void:
	# Cap policy: stop infecting now and fade out quickly. Safe to repeat.
	# An orbiting column freezes where it stands (no motion after eviction).
	if orbit != null:
		orbit_frozen = true
	if phase == Phase.DONE or phase == Phase.FADING:
		evicted = true
		_update_orbit_view()
		return
	evicted = true
	phase = Phase.FADING
	phase_time = 0.0
	_fade_seconds = minf(EVICT_FADE_SECONDS, definition.fade_seconds)
	_update_orbit_view()
	_update_visual()


# ------------------------------------------------------------------ visuals --

func get_pixel_view() -> PixelView:
	# The pixel-art presentation, or null for the original smooth visuals.
	return _pixel_view


func get_quake_view() -> QuakeView:
	# The Grave Quake pixel presentation, or null for every other hazard.
	return _quake_view


func get_saint_pool_view() -> SaintPoolView:
	# The Weeping Pool pixel presentation, or null for every other hazard.
	return _saint_pool_view


func get_pursuer_view() -> PursuerView:
	# The Gravebound Pursuer piece presentation, or null for every other hazard.
	return _pursuer_view


func mark_ambient_pop() -> void:
	# HazardField calls this only after GameAudio ACCEPTED the field-wide
	# ambient cue chosen from this hazard (presentation only, see
	# HazardPixelView AMBIENT POP); a no-op for every other look.
	if _pixel_view == null or phase != Phase.ACTIVE:
		return
	_pixel_view.mark_ambient_pop(age)
	_update_visual()


func _build_visual() -> void:
	if shape == null and PixelArt.style_for(definition.id) != PixelArt.Style.NONE:
		_pixel_view = PixelView.new()
		_pixel_view.name = "PixelHazard"
		_pixel_view.setup(definition, spawn_order)
		add_child(_pixel_view)
		return
	if QuakeView.applies_to(definition, shape):
		_quake_view = QuakeView.new()
		_quake_view.setup(shape)
		add_child(_quake_view)
		return
	if SaintPoolView.applies_to(definition, shape):
		_saint_pool_view = SaintPoolView.new()
		_saint_pool_view.setup(definition, spawn_order)
		add_child(_saint_pool_view)
		return
	if PursuerView.applies_to(definition, shape):
		_pursuer_view = PursuerView.new()
		_pursuer_view.setup(definition, shape)
		add_child(_pursuer_view)
		return
	# Private, unshaded, translucent materials (freed with this node).
	var color := definition.color
	_disc_material = _make_material(Color(color.r, color.g, color.b, 0.5))
	_ring_material = _make_material(Color(minf(color.r + 0.4, 1.0), minf(color.g + 0.15, 1.0), color.b, 0.9))
	if shape != null:
		_build_shaped_visual(color)
		return
	_disc = MeshInstance3D.new()
	_disc.name = "Disc"
	var cylinder := CylinderMesh.new()
	cylinder.top_radius = definition.radius
	cylinder.bottom_radius = definition.radius
	cylinder.height = 0.02
	cylinder.radial_segments = 32
	_disc.mesh = cylinder
	_disc.material_override = _disc_material
	_disc.position.y = 0.03
	_disc.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_disc)
	# The outline ring sits exactly on the infecting radius.
	_ring = MeshInstance3D.new()
	_ring.name = "Ring"
	var torus := TorusMesh.new()
	torus.inner_radius = maxf(0.05, definition.radius - 0.1)
	torus.outer_radius = definition.radius
	torus.rings = 32
	_ring.mesh = torus
	_ring.material_override = _ring_material
	_ring.position.y = 0.05
	_ring.scale = Vector3(1.0, 0.25, 1.0)
	_ring.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_ring)
	# A few bubbles that rise and pop while ACTIVE (shared bubble material).
	var bubble_material := _make_material(Color(minf(color.r + 0.25, 1.0), 1.0, minf(color.b + 0.2, 1.0), 0.8))
	for index in range(BUBBLE_COUNT):
		var bubble := MeshInstance3D.new()
		var sphere := SphereMesh.new()
		sphere.radius = 0.09
		sphere.height = 0.18
		bubble.mesh = sphere
		bubble.material_override = bubble_material
		var angle := TAU * float(index) / float(BUBBLE_COUNT) + 0.6
		var distance := definition.radius * (0.3 + 0.15 * float(index % 2))
		bubble.position = Vector3(cos(angle) * distance, 0.05, sin(angle) * distance)
		bubble.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(bubble)
		_bubbles.append(bubble)


static func _make_material(color: Color) -> StandardMaterial3D:
	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	material.albedo_color = color
	return material


func _build_shaped_visual(color: Color) -> void:
	# SHAPED HAZARDS: one private fill mesh and one rim mesh generated from the
	# SAME HazardShape that contains_point() asks (built once, never resized),
	# plus at most MAX_SPIKES eruption props (shared immutable geometry, shown
	# only while ACTIVE). Bounded: HazardShape.MAX_SEGMENTS cells per mesh.
	_disc = MeshInstance3D.new()
	_disc.name = "ShapeFill"
	_disc.mesh = _triangle_mesh(shape.fill_triangles(0.03))
	_disc.material_override = _disc_material
	_disc.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_disc)
	_ring = MeshInstance3D.new()
	_ring.name = "ShapeRim"
	_ring.mesh = _triangle_mesh(shape.rim_triangles(0.05))
	_ring.material_override = _ring_material
	_ring.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_ring)
	if shape.style == HazardShape.Style.PLAIN:
		return
	var spike_material: StandardMaterial3D
	var spike_mesh: Mesh
	if shape.style == HazardShape.Style.BONES:
		spike_material = _make_material(Color(0.93, 0.89, 0.78, 0.95))
		spike_mesh = SharedGeometry.prism(Vector3(0.28, 1.0, 0.28))
	elif shape.style == HazardShape.Style.QUAKE:
		# Grave Quake: cracked sand slabs tinted with the band's ashen green.
		spike_material = _make_material(Color(lerpf(0.5, color.r, 0.35), lerpf(0.42, color.g, 0.35),
			lerpf(0.28, color.b, 0.35), 0.95))
		spike_mesh = SharedGeometry.box(Vector3(0.62, 0.34, 0.46))
	else:
		spike_material = _make_material(Color(minf(color.r + 0.5, 1.0), minf(color.g + 0.5, 1.0), minf(color.b + 0.5, 1.0), 0.9))
		spike_mesh = SharedGeometry.box(Vector3(0.12, 0.05, 0.9))
	var spots := shape.spike_points(MAX_SPIKES)
	for index in range(spots.size()):
		var spot := spots[index]
		var spike := MeshInstance3D.new()
		spike.mesh = spike_mesh
		spike.material_override = spike_material
		spike.position = Vector3(spot.x, 0.0, spot.y)
		# Deterministic tilt (captures repeat exactly); presentation only.
		if shape.style == HazardShape.Style.QUAKE:
			# Slabs lie along the band (tangent), tilted deterministically.
			spike.rotation = Vector3(0.22 * float(index % 3 - 1), -atan2(spot.y, spot.x), 0.18 * float(index % 2 * 2 - 1))
		else:
			spike.rotation.y = 0.35 * float(index % 3 - 1) if shape.style == HazardShape.Style.BONES else -shape.facing
		spike.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		spike.visible = false
		add_child(spike)
		_spikes.append(spike)


static func _triangle_mesh(points: PackedVector3Array) -> ArrayMesh:
	var mesh := ArrayMesh.new()
	if points.is_empty():
		return mesh
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = points
	var normals := PackedVector3Array()
	normals.resize(points.size())
	normals.fill(Vector3.UP)
	arrays[Mesh.ARRAY_NORMAL] = normals
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh


func _update_shaped_visual() -> void:
	# Like the disc: WARNING blinks faster as the strike nears (the fill
	# brightens towards it), ACTIVE is solid with the eruption props risen,
	# FADING fades out. Derived from phase/phase_time only (freezes with the run).
	match phase:
		Phase.WARNING:
			var progress := clampf(phase_time / maxf(definition.warning_seconds, 0.001), 0.0, 1.0)
			var rate := lerpf(4.0, 10.0, progress)
			_disc_material.albedo_color.a = lerpf(0.14, 0.38, progress)
			_ring_material.albedo_color.a = 0.95 if fmod(phase_time * rate, 1.0) < 0.55 else 0.4
			if shape.style == HazardShape.Style.QUAKE and progress >= QUAKE_TREMOR_FROM:
				# The sand cracks first: low trembling slabs mark the NEXT band
				# to burst (harmless; the band's own WARNING clock drives it).
				_set_spikes(true, 0.18 + 0.12 * absf(sin(phase_time * 38.0)))
			else:
				_set_spikes(false, 0.0)
		Phase.ACTIVE:
			_disc_material.albedo_color.a = 0.6
			_ring_material.albedo_color.a = 0.95
			_set_spikes(true, clampf(phase_time / 0.12, 0.2, 1.0))
		Phase.FADING, Phase.DONE:
			var left := 1.0 - clampf(phase_time / maxf(_fade_seconds, 0.001), 0.0, 1.0)
			_disc_material.albedo_color.a = 0.6 * left
			_ring_material.albedo_color.a = 0.95 * left
			_set_spikes(left > 0.5, left)


func _set_spikes(value: bool, rise: float) -> void:
	for spike in _spikes:
		spike.visible = value
		if value:
			spike.scale = Vector3(1.0, maxf(0.05, rise), 1.0)
			if shape != null and shape.style == HazardShape.Style.QUAKE:
				spike.position.y = 0.17 * maxf(0.05, rise)
			else:
				spike.position.y = 0.5 * maxf(0.05, rise) if shape != null and shape.style == HazardShape.Style.BONES else 0.12


func _update_visual() -> void:
	# Owned by the field so a burst outlives the body, but never the warning.
	if _warning_burst != null:
		if phase != Phase.WARNING:
			_warning_burst.hide()
			_warning_burst.queue_free()
			_warning_burst = null
		else:
			var frames := _warning_burst.hframes * _warning_burst.vframes
			_warning_burst.frame = mini(int(phase_time * frames / maxf(definition.warning_seconds, 0.001)), frames - 1)
	# Derived from phase and phase_time only, so it freezes with the run.
	if _pixel_view != null:
		_pixel_view.apply(int(phase), phase_time, age, definition.warning_seconds, _fade_seconds, evicted)
		return
	if _quake_view != null:
		_quake_view.apply(int(phase), phase_time, definition.warning_seconds, _fade_seconds, evicted)
		return
	if _saint_pool_view != null:
		_saint_pool_view.apply(int(phase), phase_time, definition.warning_seconds, _fade_seconds, evicted)
		return
	if _pursuer_view != null:
		_pursuer_view.apply(int(phase), phase_time, definition.warning_seconds, _fade_seconds, evicted)
		return
	if _disc == null:
		return
	if shape != null:
		_update_shaped_visual()
		return
	match phase:
		Phase.WARNING:
			var progress := clampf(phase_time / definition.warning_seconds, 0.0, 1.0)
			# The disc grows towards the real radius; the ring blinks at 8 Hz
			# on the final radius, so "where" and "when" are both readable.
			var grow := lerpf(0.2, 1.0, progress)
			_disc.scale = Vector3(grow, 1.0, grow)
			_disc_material.albedo_color.a = 0.25
			_ring.visible = true
			_ring_material.albedo_color.a = 0.95 if fmod(phase_time * 8.0, 1.0) < 0.55 else 0.35
			_set_bubbles_visible(false)
		Phase.ACTIVE:
			_disc.scale = Vector3.ONE
			_disc_material.albedo_color.a = 0.55
			_ring.visible = true
			_ring_material.albedo_color.a = 0.6
			_set_bubbles_visible(true)
			for index in range(_bubbles.size()):
				# Each bubble rises 0.25 m over its own 0.9 s cycle and resets.
				var cycle := fmod(age * 1.1 + float(index) * 0.27, 1.0)
				var bubble := _bubbles[index]
				bubble.position.y = 0.05 + cycle * 0.25
				bubble.scale = Vector3.ONE * (0.5 + cycle)
		Phase.FADING, Phase.DONE:
			var left := 1.0 - clampf(phase_time / maxf(_fade_seconds, 0.001), 0.0, 1.0)
			_disc_material.albedo_color.a = 0.55 * left
			_ring_material.albedo_color.a = 0.6 * left
			_set_bubbles_visible(false)


func _set_bubbles_visible(value: bool) -> void:
	for bubble in _bubbles:
		bubble.visible = value
