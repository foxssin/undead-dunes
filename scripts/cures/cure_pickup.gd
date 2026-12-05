extends Area3D

# ---------------------------------------------------------------------------
# A physical cure lying on the ground.
#
# WHO DOES WHAT
# The run's CureController creates pickups (dropped by killed enemies, see
# cure_controller.gd CURE DROPS), keeps them under the arena's Pickups node,
# and is the ONLY code that decides whether one is collected. This node just:
#   - builds its own small trigger shape and visuals in _ready();
#   - reports whether the player overlaps it (is_touching());
#   - ages when the controller calls advance(delta) and says when it expired;
#   - may be MOVED (never collected) by the controller's Resonance pull
#     (`pulled`, see RESONANCE PULL below); a move only changes where the
#     trigger is, so the next physics step's overlap decides as before;
#   - removes itself exactly once through consume().
#
# WHY THE CONTROLLER POLLS INSTEAD OF REACTING TO body_entered
# body_entered fires once per entry. A player who stands on a cure while the
# inventory is full must still get it the moment a slot frees up (a hit used
# a carried cure), without stepping off and on again. Polling the overlap in
# the arena's physics step covers both cases with ONE code path, never runs
# while the game is paused, and cannot deliver a stale or doubled callback
# after the pickup was consumed (consume() sets `consumed` first).
#
# LIFETIME
# Age only grows inside advance(), which is called only while the run is
# PLAYING, so cures do not rot behind the pause menu or an upgrade modal.
# The last BLINK_SECONDS blink as a warning. A rescue cure (dropped by the
# rescue carrier) is larger, brighter and lives longer than any infection.
#
# SOURCE (cure economy)
# Every pickup remembers WHY it exists: &"normal" (random kill drop),
# &"boss" (guaranteed boss reward), &"rescue" (rescue carrier), or
# &"challenge" (one-time cistern trial reward), the
# CureEconomyModel.SOURCE_* values. The controller uses it to count ordinary
# cures against their own ground cap and to attribute spawn/pickup/expiry
# statistics. It never changes after configure(). Older callers that pass
# no source get &"rescue" for a rescue pickup and &"normal" otherwise.
# ---------------------------------------------------------------------------

# PRESENTATION (Cure pixel-art patch)
# The former glowing 3D cross over a translucent disc is replaced by the
# procedural Antiserum ampoule (scripts/cures/cure_art.gd): ONE camera-facing
# MeshInstance3D using CureArt's shared, cached quad (normal or rescue
# variant, the rescue one RESCUE_SCALE = 1.35x larger as before) inside
# `_visual`, plus the common PixelShadows ground blot as a sibling (it does
# not blink). Only the look changed: the trigger, lifetime, expiry blink,
# area presence, source and consume() semantics are exactly as before.
# CURE_COLOR / RESCUE_COLOR are kept as the pickups' identifying tints for
# other code and documentation (the fluid colours of the two variants).
const CureArtScript := preload("res://scripts/cures/cure_art.gd")
const CURE_COLOR := Color(0.35, 1.0, 0.45)
const RESCUE_COLOR := Color(0.75, 1.0, 0.3)
const TRIGGER_RADIUS := 0.75
const TRIGGER_HEIGHT := 0.6
const BLINK_SECONDS := 4.0
# The ampoule hovers this far above the ground (bottom edge), bobbing by
# BOB_HEIGHT; the shadow footprint follows the art width.
const HOVER_HEIGHT := 0.16
const BOB_HEIGHT := 0.08
const SHADOW_DEPTH_RATIO := 0.55

var lifetime: float = 20.0
var age: float = 0.0
var is_rescue := false
# See SOURCE above.
var source: StringName = &"normal"
# Set by consume(); a consumed pickup is never collected or counted again.
var consumed := false
# AREA PRESENCE (area travel). Every pickup is tagged with the area it was
# dropped in. Pickups are global run objects (the cap of 4 and the
# ordinary cap of 2 count ALL of them, and their lifetime keeps ageing in
# every PLAYING frame), but only those of the CURRENT area are present:
# visible and collectable. set_area_presence(false) hides the pickup and
# makes is_touching() false at once (monitoring is switched off deferred as
# well), so a hidden cure of another area can never be collected, shown or
# pointed at. The carried rescue cure is re-tagged instead (see
# CureController.carry_rescue_pickup).
var area_id: StringName = &""
var present := true
# RESONANCE PULL (Resonance item pickups patch): true while the run's
# Resonance buff draws this Cure towards the player. Only
# CureController.advance_resonance_pull() sets it and moves the whole pickup
# (trigger, ampoule and ground shadow together); it never collects. Cleared
# by consume(), by hiding the pickup in another area and by
# CureController.land_resonance_pulls(); the pickup then simply lies where
# it is, with its normal lifetime and pickup rules.
var pulled := false
var _visual: Node3D
var _sprite: MeshInstance3D
var _shadow: MeshInstance3D
var _base_height: float = 0.0


func configure(seconds: float, rescue: bool, source_value: StringName = &"") -> void:
	# Call before add_child().
	lifetime = maxf(0.5, seconds)
	is_rescue = rescue
	if source_value != &"":
		source = source_value
	else:
		source = &"rescue" if rescue else &"normal"


func _ready() -> void:
	# Detect only the player body (layer 2); nothing needs to detect this.
	collision_layer = 0
	collision_mask = 2
	monitorable = false
	var shape := CollisionShape3D.new()
	var sphere := SphereShape3D.new()
	sphere.radius = TRIGGER_RADIUS
	shape.shape = sphere
	shape.position.y = TRIGGER_HEIGHT
	add_child(shape)
	_build_visual()


func _build_visual() -> void:
	# The Antiserum ampoule (see PRESENTATION): a shared, cached, camera-facing
	# pixel quad. `_visual` is the blinking/bobbing holder; the ground shadow
	# is a sibling so it stays put while the ampoule bobs and blinks.
	_visual = Node3D.new()
	_visual.name = "CureVisual"
	add_child(_visual)
	var variant := CureArtScript.Variant.RESCUE if is_rescue else CureArtScript.Variant.NORMAL
	var size: Vector2 = CureArtScript.world_size(variant)
	_sprite = MeshInstance3D.new()
	_sprite.name = "Ampoule"
	_sprite.mesh = CureArtScript.quad_mesh(variant)
	_sprite.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_base_height = HOVER_HEIGHT + size.y * 0.5
	_sprite.position.y = _base_height
	_visual.add_child(_sprite)
	_shadow = PixelShadows.add_to(self, Vector2(size.x, size.x * SHADOW_DEPTH_RATIO))


func get_art_variant() -> int:
	# CureArt.Variant of this pickup (validation helper).
	return CureArtScript.Variant.RESCUE if is_rescue else CureArtScript.Variant.NORMAL


func get_sprite() -> MeshInstance3D:
	return _sprite


func get_ground_shadow() -> MeshInstance3D:
	return _shadow


func is_art_visible() -> bool:
	# False while the expiry blink hides the ampoule (or the pickup is not
	# present in the current area). Validation helper.
	return present and visible and _visual != null and _visual.visible


func advance(delta: float) -> bool:
	# Ages the pickup and animates it. Returns true once it has expired; the
	# controller then frees it. Animation is derived from age, so it freezes
	# with the run exactly like the lifetime does.
	if consumed:
		return false
	age += maxf(0.0, delta)
	if _visual != null:
		# A camera-facing ampoule does not spin; it only bobs gently.
		_visual.position.y = BOB_HEIGHT * sin(age * 3.0)
		var left := lifetime - age
		# Blink 6 times per second during the last BLINK_SECONDS.
		_visual.visible = left > BLINK_SECONDS or fmod(age * 6.0, 1.0) < 0.6
	return age >= lifetime


func is_touching(body: Node3D) -> bool:
	# Physics overlap with the player. A brand-new pickup reports nothing
	# until the next physics step has updated its overlaps.
	if consumed or not present or body == null or not monitoring:
		return false
	return overlaps_body(body)


func set_area_presence(value: bool) -> void:
	# See AREA PRESENCE. Visibility of the whole pickup (its
	# blink animation only toggles a child) plus the overlap switch.
	present = value
	visible = value
	if not value:
		pulled = false
	if not consumed:
		set_deferred("monitoring", value)


func consume() -> void:
	# The single exit for a collected or expired pickup. The flag is set
	# first, so even a second call in the same frame changes nothing.
	if consumed:
		return
	consumed = true
	pulled = false
	# Monitoring changes must be deferred if physics is flushing queries.
	set_deferred("monitoring", false)
	queue_free()
