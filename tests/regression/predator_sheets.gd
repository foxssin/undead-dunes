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
	for id: String in ["jackal", "carrion_vulture"]:
		var definition := load("res://data/enemies/%s.tres" % id) as EnemyDefinition
		var actor := definition.scene.instantiate() as CharacterBody3D
		actor.set("definition", definition)
		actor.call("configure_spawn", 1.0, false, -1, 21)
		root.add_child(actor)
		actor.set_physics_process(false)
		var model := actor.get("_heavy_motion") as Node3D
		check(model != null and actor.get("visual_binding").model == model, id + " bound")
		if model != null:
			var canine := id == "jackal"
			_sheet(model, canine)
			if canine:
				_sprint(actor, model)
			else:
				_flight(actor, model)
			actor.call("take_hit", 100000.0)
			check(actor.get("is_dead") and model.get("pose") == 26, id + " collapse")
		actor.queue_free()
	await process_frame
	await process_frame
	print("PREDATOR SHEETS checks=", checks, " failures=", failures)
	quit(int(failures != 0))


func _sheet(model: Node3D, canine: bool) -> void:
	var size := Vector2i(80, 64) if canine else Vector2i(96, 88)
	var cols := 38 if canine else 42
	var floor_y := 52 if canine else 66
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
			check(rect.has_area() and rect.end.y < size.y and rect.position.y > 0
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


func _sprint(actor: CharacterBody3D, model: Node3D) -> void:
	var shadow := actor.get("ground_shadow") as MeshInstance3D
	for d in 8:
		var aim := Vector3(sin(d * PI / 4.0), 0.0, cos(d * PI / 4.0))
		actor.velocity = aim * 5.5
		actor.call("_update_heavy_motion", STEP, Vector3.ZERO)
		check(model.get("facing") == d and model.get("pose") in range(4, 12), "trot row %d" % d)
		check(shadow.transform.basis.z.is_equal_approx(aim), "shadow follows ground track")
	actor.call("_start_telegraph", Vector3.RIGHT)
	var gallop := {}
	var leap := {}
	var origin := actor.global_position
	for i in 145:
		actor.velocity = actor.call("_behavior_velocity", STEP, Vector3.ZERO)
		actor.global_position += actor.velocity * STEP
		actor.call("_after_move", STEP)
		actor.call("_update_heavy_motion", STEP, Vector3.ZERO)
		var pose := int(model.get("pose"))
		var hit: Variant = actor.call("current_player_attack")
		if hit != null:
			check(hit.hp_damage == 35.0 and not hit.infects and model.get("facing") == 2, "sprint profile and facing")
			if pose < 30:
				leap[pose] = true
			else:
				gallop[pose] = true
		elif int(actor.get("charges_started")) == 0:
			check(pose in range(12, 18), "crouch before launch")
		elif pose in range(21, 26):
			check(model.get("facing") == 2, "skid holds heading")
		else:
			break
	check(leap.keys() == [18, 19, 20] and gallop.keys() == range(30, 38), "launch and full gallop")
	check(actor.global_position.is_equal_approx(origin + Vector3.RIGHT * 8.0), "eight metre sprint")
	actor.call("_start_telegraph", Vector3.LEFT)
	actor.call("apply_knockback", Vector3.BACK, 20.0)
	actor.call("_update_heavy_motion", STEP, Vector3.ZERO)
	check(model.get("facing") == 6 and model.get("pose") == 21 and actor.call("current_player_attack") == null,
		"stagger skips the launch and preserves the attempted heading")


func _flight(actor: CharacterBody3D, model: Node3D) -> void:
	var shadow := actor.get("ground_shadow") as MeshInstance3D
	var mat := shadow.material_override as StandardMaterial3D
	var spread := shadow.scale.x
	var opacity := mat.albedo_color.a
	var target := Vector3(-4, 0, 4)
	actor.call("_start_warning", target)
	var windows := {"WARNING": [12, 17], "DIVE": [30, 35], "STRIKE": [18, 20], "RECOVER": [21, 25], "ASCEND": [36, 41]}
	var seen := {}
	var descent := {}
	var ascent := {}
	for i in 310:
		actor.velocity = actor.call("_behavior_velocity", STEP, Vector3.ZERO)
		actor.call("_after_move", STEP)
		actor.call("_update_heavy_motion", STEP, Vector3.ZERO)
		var state := String(actor.call("get_specialist_state_name"))
		var pose := int(model.get("pose"))
		seen[state] = true
		if state == "CIRCLE":
			break
		var grounded := state in ["STRIKE", "RECOVER"]
		check(state in windows and pose >= windows[state][0] and pose <= windows[state][1]
			and model.get("facing") == 7, "fixed attack heading and pose in " + state)
		var hit: Variant = actor.call("current_player_attack")
		check(actor.call("is_targetable") == grounded and (hit != null) == (state == "STRIKE")
			and (hit == null or (hit.hp_damage == 30.0 and not hit.infects)), "damage window in " + state)
		check(is_zero_approx(actor.position.y) and absf(shadow.position.y) < 0.1, "collision and shadow stay grounded")
		if grounded:
			check(actor.global_position.is_equal_approx(target) and is_zero_approx(model.global_position.y)
				and shadow.scale.x < spread and mat.albedo_color.a > opacity, "strike point and contact shadow")
		elif state == "DIVE":
			descent[pose] = true
			check(is_equal_approx(model.global_position.y, actor.call("get_target_altitude")), "dives along the lane")
		elif state == "ASCEND":
			ascent[pose] = true
	check(seen.keys() == ["WARNING", "DIVE", "STRIKE", "RECOVER", "ASCEND", "CIRCLE"]
		and descent.keys() == range(30, 36) and ascent.keys() == range(36, 42), "full attack sequence")
	# Take the lethal hit during the next grounded window.
	actor.call("_start_warning", Vector3.RIGHT * 4.0)
	for i in 120:
		actor.call("_behavior_velocity", STEP, Vector3.ZERO)
		actor.call("_after_move", STEP)
		actor.call("_update_heavy_motion", STEP, Vector3.ZERO)
		if actor.call("is_targetable"):
			break
