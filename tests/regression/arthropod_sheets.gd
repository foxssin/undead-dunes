extends SceneTree

# The shipped enemies, with their movement hooks advanced at fixed intervals.
# Actor geometry tests cover the original mesh fallback independently.
const STEP := 1.0 / 60.0
var checks := 0
var failures := 0


func _initialize() -> void:
	call_deferred("_run")


func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		printerr("FAIL: ", label)


func _run() -> void:
	for id: String in ["scarab", "burrowing_scorpion"]:
		var definition := load("res://data/enemies/%s.tres" % id) as EnemyDefinition
		var actor := definition.scene.instantiate() as CharacterBody3D
		actor.set("definition", definition)
		actor.call("configure_spawn", 1.0, false, -1, 21)
		root.add_child(actor)
		actor.set_physics_process(false)
		var model := actor.get("_heavy_motion") as Node3D
		check(model != null and actor.get("visual_binding").model == model, id + " bound")
		if model != null:
			var beetle := id == "scarab"
			_sheet(model, beetle)
			if beetle:
				_crawl(actor, model)
			else:
				_burrow(actor, model)
			actor.call("take_hit", 100000.0)
			check(actor.get("is_dead") and model.get("pose") == 26, id + " collapse")
		actor.queue_free()
	await process_frame
	await process_frame
	print("ARTHROPOD SHEETS checks=", checks, " failures=", failures)
	quit(int(failures != 0))


func _sheet(model: Node3D, beetle: bool) -> void:
	var size := Vector2i(64, 56) if beetle else Vector2i(88, 80)
	var cols := 30 if beetle else 42
	var floor_y := 46 if beetle else 66
	var body := model.get_node("Body") as Sprite3D
	check(body.hframes == cols and body.vframes == 8 and body.texture.get_size() == Vector2(size * Vector2i(cols, 8)),
		"atlas dimensions")
	check(is_equal_approx(body.pixel_size, 0.05) and body.texture_filter == BaseMaterial3D.TEXTURE_FILTER_NEAREST
		and body.offset.y + size.y * 0.5 == floor_y, "world scale and foot origin")
	var image := body.texture.get_image()
	for d in 8:
		var aim := Vector3(sin(d * PI / 4.0), 0.0, cos(d * PI / 4.0))
		for k in cols:
			model.call("set_motion", Vector3.ZERO, aim, k)
			var rect := image.get_region(Rect2i(size * Vector2i(k, d), size)).get_used_rect()
			check(rect.has_area() and rect.end.y == floor_y and rect.position.y > 0
				and rect.position.x > 0 and rect.end.x < size.x and not body.flip_h and body.frame == d * cols + k,
				"%s direction %d key %d" % [model.name, d, k])
		model.call("set_combat_motion", -aim, aim, &"windup", 1.0)
		check(body.frame == d * cols + 17, "committed facing")
		model.call("set_combat_motion", -aim, aim, &"attack", 0.5)
		check(body.frame == d * cols + 19, "full extension")
		model.call("set_combat_motion", Vector3.ZERO, aim, &"recover", 1.0)
		check(body.frame == d * cols + 25, "recovery")
		model.call("set_death_progress", 1.0)
		check(body.frame == d * cols + 29, "death")


func _crawl(actor: CharacterBody3D, model: Node3D) -> void:
	check(not model.is_processing() and actor.call("crawl_mesh", 0) == null, "one clock and no fallback mesh")
	for speed: float in [6.5, 8.28, 12.0]:
		actor.call("reset_crawl")
		var before := int(actor.get("crawl_flips"))
		var poses := {}
		for i in 60:
			actor.velocity = Vector3.RIGHT * speed
			actor.call("_after_move", STEP)
			actor.call("_update_heavy_motion", STEP, Vector3.ZERO)
			var key := int(model.get("pose"))
			poses[key] = true
			check(model.get("facing") == 2 and key >= 4 and key <= 11 and key == 3 + int(actor.get("crawl_frame")),
				"velocity-driven step")
		var flips := int(actor.get("crawl_flips")) - before
		check(poses.size() == 8 and absf(flips - minf(speed * 2.2, 20.0)) <= 1.0, "bounded rate at %s" % speed)
	actor.velocity = Vector3.ZERO
	for i in 9:
		actor.call("_after_move", STEP)
		actor.call("_update_heavy_motion", STEP, Vector3.ZERO)
	check(actor.get("crawl_frame") == 0 and int(model.get("pose")) < 4 and model.get("facing") == 2,
		"idle keeps last heading")


func _burrow(actor: CharacterBody3D, model: Node3D) -> void:
	var target := Vector3(5, 0, 0)
	actor.set("screen_check_override", 1)
	actor.call("_start_burrow", target)
	var windows := {"BURROW": [30, 35], "EMERGE": [36, 41], "WINDUP": [12, 17], "STRIKE": [18, 20], "RECOVER": [21, 25]}
	var seen := {}
	var timing_ok := true
	var hidden_ok := true
	var attack_ok := true
	for i in 420:
		actor.velocity = actor.call("_behavior_velocity", STEP, Vector3.ZERO)
		actor.call("_after_move", STEP)
		actor.call("_update_heavy_motion", STEP, Vector3.ZERO)
		var state := String(actor.call("get_specialist_state_name"))
		var pose := int(model.get("pose"))
		seen[state] = true
		if state == "SURFACE":
			break
		if state in windows:
			timing_ok = timing_ok and pose >= windows[state][0] and pose <= windows[state][1] and model.is_visible_in_tree()
		else:
			hidden_ok = hidden_ok and not model.is_visible_in_tree() and not actor.call("is_targetable") \
				and not actor.call("_ground_shadow_visible") and actor.call("is_trace_visible")
		timing_ok = timing_ok and is_zero_approx(model.global_position.y) and model.get("facing") == 2
		var hit: Variant = actor.call("current_player_attack")
		if state == "STRIKE":
			attack_ok = attack_ok and hit != null and hit.hp_damage == 30.0 and not hit.infects
		else:
			attack_ok = attack_ok and hit == null
	check(seen.keys() == ["BURROW", "TUNNEL", "WARNING", "EMERGE", "WINDUP", "STRIKE", "RECOVER", "SURFACE"],
		"complete state order")
	check(timing_ok, "phase frames keep their authored depth and heading")
	check(hidden_ok, "only the sand trace and marker remain during underground travel and warning")
	check(attack_ok and actor.get("strikes") == 1 and actor.global_position.is_equal_approx(target), "one strike at the fixed point")
	actor.call("_start_burrow", Vector3.LEFT * 5.0)
	actor.call("_force_surface")
	for i in 40:
		actor.call("_behavior_velocity", STEP, Vector3.ZERO)
		actor.call("_after_move", STEP)
		actor.call("_update_heavy_motion", STEP, Vector3.ZERO)
	check(actor.get("strikes") == 1 and actor.call("current_player_attack") == null and int(model.get("pose")) in range(21, 26),
		"forced emergence skips the sting")
