extends SceneTree

const Surface := preload("res://scenes/areas/surface_area.tscn")
const Ground := preload("res://scripts/areas/desert_ground.gd")
var failures := 0
var checks := 0


func _initialize() -> void:
	run.call_deferred()


func expect(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		push_error(label)


func layout(ground: Node3D) -> Array:
	var result := []
	for sector: Array in ground._tile_cacti:
		for cactus: Node3D in sector:
			result.append([cactus.global_position, cactus.get_node("Sprite3D").frame])
	return result


func check_footprints() -> void:
	var scene := preload("res://scenes/environment/field_rock.tscn")
	var rock: Sprite3D = scene.instantiate()
	var other: Sprite3D = scene.instantiate()
	var cactus := preload("res://scenes/environment/cactus.tscn").instantiate()
	var sprite := cactus.get_node("Sprite3D") as Sprite3D
	expect(is_equal_approx(rock.pixel_size * rock.scale.x, sprite.pixel_size * sprite.scale.x)
			and is_equal_approx(rock.pixel_size * rock.scale.y, sprite.pixel_size * sprite.scale.y)
			and rock.texture_filter == sprite.texture_filter, "stone and cactus texel density")
	cactus.free()
	var probe := CharacterBody3D.new()
	var shape := CollisionShape3D.new()
	var capsule := CapsuleShape3D.new()
	capsule.radius = 0.4
	capsule.height = 1.8
	shape.shape = capsule
	shape.position.y = 0.9
	probe.add_child(shape)
	probe.position = Vector3(-2, 0, 0)
	probe.collision_mask = 1
	other.position = Vector3(12, 0, 0)
	root.add_child(probe)
	root.add_child(rock)
	root.add_child(other)
	var obstacle := rock.get_node("Obstacle") as StaticBody3D
	var contact := obstacle.get_node("CollisionShape3D") as CollisionShape3D
	var cylinder := contact.shape as CylinderShape3D
	var shadow := rock.get_node("GroundShadow") as MeshInstance3D
	expect(cylinder != other.get_node("Obstacle/CollisionShape3D").shape, "shape shared across tiles")
	var material := shadow.material_override as StandardMaterial3D
	expect(material.texture_filter == BaseMaterial3D.TEXTURE_FILTER_NEAREST, "shadow filter")
	expect(material.albedo_color.is_equal_approx(PixelShadows.SHADOW_COLOR), "shadow tint")
	var sweep := Vector3.RIGHT * 4.0
	for i in 8:
		rock.frame = i
		expect(is_equal_approx(cylinder.radius * 2.0, [28, 38, 31, 14, 24, 16, 43, 35][i] * 0.025)
				and is_equal_approx(cylinder.height, [15, 30, 42, 12, 20, 16, 24, 26][i] * 0.025),
				"field footprint changed %d" % i)
		await physics_frame
		var hit := KinematicCollision3D.new()
		expect(probe.test_move(probe.global_transform, sweep, hit) and hit.get_collider() == obstacle,
			"actor crosses rock %d" % i)
		expect(is_equal_approx(cylinder.height * 0.5, contact.position.y), "foot not on ground")
		var plane := shadow.mesh as PlaneMesh
		expect(plane.size.x > cylinder.radius * 2.0 and plane.size.x < cylinder.radius * 2.0 + 0.31,
			"shadow does not fit %d" % i)
		expect(shadow.is_visible_in_tree() and shadow.position.y > 0, "missing shadow")
		var outside := probe.global_transform
		outside.origin.z = cylinder.radius + capsule.radius + 0.08
		expect(not probe.test_move(outside, sweep), "excessive collision width %d" % i)
		rock.hide()
		await physics_frame
		expect(not probe.test_move(probe.global_transform, sweep) and not shadow.is_visible_in_tree(),
			"hidden obstacle still blocks or casts shadow")
		rock.show()
	expect(rock.get_child_count() == 2, "recycling allocated duplicate nodes")
	rock.free()
	other.free()
	probe.free()


func run() -> void:
	await check_footprints()
	var hero := Node3D.new()
	root.add_child(hero)
	var live := Surface.instantiate()
	var reference := Surface.instantiate()
	var ground := live.get_node("DesertGround") as Node3D
	var other := reference.get_node("DesertGround") as Node3D
	ground.player = hero
	other.player = hero
	other.rock_scene = null
	root.add_child(live)
	root.add_child(reference)
	var seen := {}
	for step in range(-48,49):
		hero.position.x = step * 32.0
		ground._update_tiles()
		other._update_tiles()
		expect(layout(ground) == layout(other), "cactus layout changed")
		for rock: Sprite3D in ground._rocks:
			if not rock.visible:
				continue
			seen[rock.frame] = true
			expect(not ground.site_clear(rock.global_position, 1.6), "event accepted over rock")
			rock.hide()
			expect(ground.site_clear(rock.global_position, 0.85), "rock overlaps cactus")
			rock.show()
	expect(seen.size() == 8, "eight rock variants")
	reference.free()
	# Reserve a live stone as an event site. Releasing the visible sprite
	# must immediately clear its physics layer, even before the next wrap.
	for stone: Sprite3D in ground._rocks:
		if stone.visible:
			var reservation := Node3D.new()
			root.add_child(reservation)
			reservation.position = stone.global_position
			Ground.reserve(reservation, hero, 0.1)
			expect(not stone.visible and stone.get_node("Obstacle").collision_layer == 0,
				"event left an invisible obstacle")
			reservation.free()
			break
	var point: Vector3 = layout(ground)[0][0]
	expect(not ground.site_clear(point, 2.95), "event accepted over cactus")
	var site := Node3D.new()
	root.add_child(site)
	site.position = point
	Ground.reserve(site, hero, 2.95)
	hero.position.x += 240.0
	ground._update_tiles()
	hero.position.x -= 240.0
	ground._update_tiles()
	expect(ground.site_clear(point, 2.95), "recycled props overlap active site")
	expect(ground._rocks.size() == 9, "fixed number of props")
	site.free()
	live.free()
	hero.free()
	print("DESERT SCENERY checks=", checks, " failures=", failures)
	quit(1 if failures else 0)
