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


func run() -> void:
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
