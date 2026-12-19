extends Node3D

# ---------------------------------------------------------------------------
# One oasis in the world: purely VISUAL plus a geometric ring
# test. OasisField creates, advances and frees it; it never touches RunState,
# never plays sounds and never decides anything.
#
# WHAT IT SHOWS
#   - a pool of water (disc) with a soft shimmer, two date palms and a
#     few stones, readable from the tilted camera;
#   - the "drinking ring": a bright torus whose OUTER edge is exactly
#     ring_radius, the area the player's centre must stay in
#     (contains_point() uses the same radius, so marker == rule);
#   - a progress fill that grows from the centre to the ring while the
#     player channels (set_progress);
#   - a tall translucent beacon column, visible from far away (the HUD arrow
#     handles the off-screen case);
#   - a dry-up animation after use or expiry: water shrinks and turns to
#     sand, the beacon fades; then OasisField frees the node.
# All animation is driven by advance(delta), called only while the run is
# PLAYING, so it freezes under pause/upgrade/result like everything else.
# No Timer, no Area3D, no tween.
# ---------------------------------------------------------------------------

const WATER_COLOR := Color.WHITE
const SURFACE := preload("res://assets/tiles/oasis.png")
const PALMS := preload("res://assets/sprites/desert/date_palms.png")
const ROCK := preload("res://scenes/environment/desert_rock.tscn")
const RING_COLOR := Color(0.55, 1.0, 0.95)
const FILL_COLOR := Color(0.5, 1.0, 0.6)
const DRY_COLOR := Color(0.72, 0.6, 0.38)

var ring_radius: float = 1.6
var lifetime: float = 45.0
var blink_seconds: float = 8.0
var dry_seconds: float = 2.0
var age: float = 0.0
var progress: float = 0.0
# True once drying started (inert from then on), done when fully dried.
var drying := false
var dry_time: float = 0.0
var used := false

var _water: MeshInstance3D
var _water_material: StandardMaterial3D
var _ring_material: StandardMaterial3D
var _fill: MeshInstance3D
var _fill_material: StandardMaterial3D
var _beam_material: StandardMaterial3D
var _decor: Node3D


func configure(radius: float, life: float, blink: float, dry: float) -> void:
	# Call before add_child().
	ring_radius = maxf(0.5, radius)
	lifetime = maxf(1.0, life)
	blink_seconds = clampf(blink, 0.0, lifetime)
	dry_seconds = maxf(0.1, dry)


func _ready() -> void:
	add_to_group(&"oases")
	_build_visual()
	_update_visual()


func contains_point(point: Vector3) -> bool:
	# Horizontal distance from the centre (the player's centre must be in).
	if drying:
		return false
	var offset := Vector2(point.x - global_position.x, point.z - global_position.z)
	return offset.length_squared() <= ring_radius * ring_radius


func set_progress(value: float) -> void:
	progress = clampf(value, 0.0, 1.0)


func start_drying(after_use: bool) -> void:
	if drying:
		return
	drying = true
	used = after_use
	dry_time = 0.0
	progress = 0.0


func advance(delta: float) -> bool:
	# Returns true once fully dried (the field then frees this node).
	if not is_finite(delta) or delta < 0.0:
		return false
	age += delta
	if drying:
		dry_time += delta
	_update_visual()
	return drying and dry_time >= dry_seconds


func _build_visual() -> void:
	_water_material = _make_material(Color(WATER_COLOR.r, WATER_COLOR.g, WATER_COLOR.b, 0.75))
	_water_material.albedo_texture = SURFACE
	_water_material.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST
	# Cylinder caps occupy half the UV square. Keep the calm water at world density.
	var repeats := ring_radius * 1.84 * WorldPixel.PIXELS_PER_METRE / float(SURFACE.get_width()) * 2.0
	_water_material.uv1_scale = Vector3(repeats, repeats, 1)
	_water = MeshInstance3D.new()
	_water.name = "Water"
	var pool := CylinderMesh.new()
	pool.top_radius = ring_radius * 0.92
	pool.bottom_radius = ring_radius * 0.92
	pool.height = 0.03
	pool.radial_segments = 40
	_water.mesh = pool
	_water.material_override = _water_material
	_water.position.y = 0.04
	_water.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_water)
	# The ring's OUTER radius equals ring_radius (the channel rule).
	_ring_material = _make_material(Color(RING_COLOR.r, RING_COLOR.g, RING_COLOR.b, 0.9))
	var ring := MeshInstance3D.new()
	ring.name = "DrinkRing"
	var torus := TorusMesh.new()
	torus.inner_radius = maxf(0.05, ring_radius - 0.14)
	torus.outer_radius = ring_radius
	torus.rings = 40
	ring.mesh = torus
	ring.material_override = _ring_material
	ring.position.y = 0.07
	ring.scale = Vector3(1.0, 0.3, 1.0)
	ring.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(ring)
	_fill_material = _make_material(Color(FILL_COLOR.r, FILL_COLOR.g, FILL_COLOR.b, 0.55))
	_fill = MeshInstance3D.new()
	_fill.name = "ChannelFill"
	var fill := CylinderMesh.new()
	fill.top_radius = ring_radius
	fill.bottom_radius = ring_radius
	fill.height = 0.02
	fill.radial_segments = 40
	_fill.mesh = fill
	_fill.material_override = _fill_material
	_fill.position.y = 0.06
	_fill.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_fill)
	_beam_material = _make_material(Color(RING_COLOR.r, RING_COLOR.g, RING_COLOR.b, 0.2))
	var beam := MeshInstance3D.new()
	beam.name = "Beacon"
	var column := CylinderMesh.new()
	column.top_radius = 0.25
	column.bottom_radius = 0.45
	column.height = 12.0
	beam.mesh = column
	beam.material_override = _beam_material
	beam.position.y = 6.0
	beam.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(beam)
	# Decoration outside the ring: two palms and three stones.
	_decor = Node3D.new()
	add_child(_decor)
	for i in 2:
		var base := Vector3(ring_radius + 0.7, 0.0, -0.4) if i == 0 else Vector3(-ring_radius - 0.5, 0.0, 0.6)
		PixelShadows.add_to(_decor, Vector2(1.1, 0.7), base)
		var palm := Sprite3D.new()
		palm.texture = PALMS
		palm.hframes = 2
		palm.frame = 1 - i
		palm.pixel_size = WorldPixel.SIZE
		palm.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST
		palm.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		palm.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		palm.alpha_cut = SpriteBase3D.ALPHA_CUT_DISCARD
		palm.offset = Vector2(9 if i == 0 else -9, 25)
		palm.position = base
		_decor.add_child(palm)
	var positions := [Vector3(0.3, 0.0, ring_radius + 0.45), Vector3(-ring_radius - 0.35, 0.0, -0.7),
		Vector3(1.0, 0.0, -ring_radius - 0.4)]
	for i in positions.size():
		var spot: Vector3 = positions[i]
		PixelShadows.add_to(_decor, Vector2(0.5, 0.4), spot)
		var stone := ROCK.instantiate() as Sprite3D
		stone.frame = i * 2
		stone.position = spot
		_decor.add_child(stone)


func _update_visual() -> void:
	if _water == null:
		return
	if drying:
		var t := clampf(dry_time / maxf(dry_seconds, 0.001), 0.0, 1.0)
		var shrink := lerpf(1.0, 0.1, t)
		_water.scale = Vector3(shrink, 1.0, shrink)
		var color := WATER_COLOR.lerp(DRY_COLOR, t)
		_water_material.albedo_color = Color(color.r, color.g, color.b, 0.75 * (1.0 - t * 0.6))
		_ring_material.albedo_color.a = 0.9 * (1.0 - t)
		_beam_material.albedo_color.a = 0.2 * (1.0 - t)
		_fill.visible = false
		return
	# Gentle shimmer of the water; the ring blinks during the last seconds.
	var shimmer := 0.65 + 0.1 * sin(age * 2.4)
	_water_material.albedo_color.a = shimmer
	var left := lifetime - age
	var blink_off := left <= blink_seconds and fmod(age * 4.0, 1.0) < 0.4
	_ring_material.albedo_color.a = 0.3 if blink_off else 0.9
	_beam_material.albedo_color.a = 0.14 + 0.08 * sin(age * 1.7)
	_fill.visible = progress > 0.0
	var grow := clampf(progress, 0.02, 1.0)
	_fill.scale = Vector3(grow, 1.0, grow)


static func _make_material(color: Color) -> StandardMaterial3D:
	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	material.albedo_color = color
	return material
