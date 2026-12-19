extends SceneTree

const Puddle := preload("res://scripts/hazards/infectious_puddle.gd")
var checks := 0
var failures := 0
var requests: Array[HazardDefinition] = []


func _initialize() -> void:
	call_deferred("_run")


func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		printerr("FAIL: ", message)


func _run() -> void:
	for id: String in ["tank", "bloated"]:
		var definition := load("res://data/enemies/%s.tres" % id) as EnemyDefinition
		var scene := definition.scene if definition.scene != null else load("res://scenes/enemies/enemy.tscn") as PackedScene
		var enemy := scene.instantiate() as Node3D
		enemy.set("definition", definition)
		enemy.call("configure_spawn", 1.0, false, -1, 23)
		root.add_child(enemy)
		enemy.set_physics_process(false)
		var model: Node3D = enemy.get("_heavy_motion")
		check(model != null and model == enemy.get("visual_binding").model, id + " binding")
		if model != null:
			_test_model(model, id)
		enemy.connect("hazard_requested", _request)
		enemy.call("take_hit", 1.0)
		check(requests.is_empty(), "ordinary hits never burst")
		enemy.call("take_hit", 100000.0)
		enemy.call("take_hit", 100000.0)
		check(requests.size() == (1 if id == "bloated" else 0), id + " death count")
		if model != null:
			check(model.get("pose") == 26, id + " starts collapse")
		enemy.queue_free()
	if requests.size() == 1:
		_test_burst(requests[0])
	await process_frame
	await process_frame
	print("HEAVY ENEMIES checks=", checks, " failures=", failures)
	quit(int(failures != 0))


func _request(source: HazardDefinition, _at: Vector3) -> void:
	requests.append(source)


func _test_model(model: Node3D, id: String) -> void:
	var body := model.get_node("Body") as Sprite3D
	check(body.hframes == 30 and body.vframes == 8 and body.texture.get_size() == Vector2(2640, 640)
		and body.texture_filter == BaseMaterial3D.TEXTURE_FILTER_NEAREST and is_equal_approx(body.pixel_size, 0.05),
		id + " sheet layout")
	var pixels := body.texture.get_image()
	var glow := Sprite3D.new()
	model.add_child(glow)
	for d in 8:
		var aim := Vector3(sin(d * PI / 4.0), 0.0, cos(d * PI / 4.0))
		for swell: float in [0.45, 1.2]:
			model.call("place_charge", glow, aim, swell)
			check((glow.offset * swell).is_equal_approx(Vector2(roundf(9.0 * aim.x), 31)),
				"throat attachment stays put while the charge grows")
		for k in 30:
			model.call("set_motion", Vector3.ZERO, aim, k)
			var cell := pixels.get_region(Rect2i(k * 88, d * 80, 88, 80)).get_used_rect()
			check(body.frame == d * 30 + k and not body.flip_h and cell.has_area()
				and _grounded(id, d, k, cell, pixels)
				and cell.position.x > 0 and cell.end.x < 88, "%s %d/%d" % [id, d, k])
		model.call("set_motion", aim, Vector3.ZERO)
		check(body.frame == d * 30 + 4, "walk facing")
		model.call("set_combat_motion", -aim, aim, &"windup", 1.0)
		check(body.frame == d * 30 + 17, "committed facing")
		model.call("set_combat_motion", Vector3.ZERO, aim, &"attack", 0.0)
		check(body.frame == d * 30 + 18, "impact")
		model.call("set_combat_motion", Vector3.ZERO, aim, &"recover", 1.0)
		check(body.frame == d * 30 + 25, "recovery")
		model.call("set_death_progress", 1.0)
		check(body.frame == d * 30 + 29, "collapse")
	model.call("set_motion", Vector3.ZERO, Vector3.FORWARD)


func _grounded(id: String, d: int, k: int, cell: Rect2i, pixels: Image) -> bool:
	# Loose debris and the downward spit can reach below the boot line.
	if k >= 26:
		return cell.end.y < 80
	if id == "bloated" and k == 18 and d in [0, 1, 7]:
		var sole := Color("261a28")
		for x in 88:
			if pixels.get_pixel(k * 88 + x, d * 80 + 69).is_equal_approx(sole):
				return cell.end.y <= 73
		return false
	return cell.end.y == 70


func _field(source: HazardDefinition) -> Puddle:
	var field := Puddle.new()
	field.configure(source, 1)
	root.add_child(field)
	return field


func _test_burst(source: HazardDefinition) -> void:
	# Follow the real deferred field route as well as stepping the effect in isolation.
	var manager: Node3D = load("res://scripts/hazards/hazard_field.gd").new()
	root.add_child(manager)
	var point := Vector3(3.0, 0.0, 2.0)
	check(manager.call("request_hazard", source, point, 73), "first request accepted")
	check(not manager.call("request_hazard", source, point, 73), "same death cannot double-burst")
	manager.call("flush_now")
	var live: Array = manager.call("live_hazards")
	check(live.size() == 1 and live[0].global_position == point and live[0].has_node("BloatedBurst"),
		"field attaches one burst at the frozen death point")
	manager.call("advance", 0.3)
	check(manager.call("find_touching", point) == null, "blood and bile are harmless")
	manager.call("advance", 0.31)
	check(manager.call("find_touching", point) == live[0], "puddle becomes dangerous at activation")
	manager.call("clear_all")
	manager.queue_free()
	var field := _field(source)
	var burst := field.get_node_or_null("BloatedBurst") as Sprite3D
	check(burst != null and burst.hframes == 18 and burst.frame == 0, "spawn burst")
	if burst == null:
		field.free()
		return
	var pixels := burst.texture.get_image()
	for i in 18:
		check(burst.frame == i and pixels.get_region(Rect2i(i * 120, 0, 120, 120)).get_used_rect().has_area(),
			"burst frame %d" % i)
		field.advance(0.0)
		check(burst.frame == i and field.current_player_attack() == null, "frozen and harmless")
		field.advance(0.6 / 18.0 + 0.000001)
	var hit := field.current_player_attack()
	check(not burst.visible and burst.is_queued_for_deletion() and hit != null
		and hit.hp_damage == 15.0 and hit.infects and field.definition.radius == 2.2, "original active field")
	field.free()
	field = _field(source)
	burst = field.get_node("BloatedBurst")
	field.evict()
	check(not burst.visible and field.current_player_attack() == null, "eviction")
	field.free()
	field = _field(source)
	field.advance(60.0)
	check(field.get("_warning_burst") == null and field.current_player_attack() == null, "large step")
	field.free()
	field = _field(HazardDefinition.new())
	check(field.get("_warning_burst") == null, "other hazards have no burst")
	field.free()
