extends SceneTree

## Run headless after import. Only the presentation clock is stepped here.
const Body := preload("res://scripts/presentation/actors/gunslinger_motion.gd")
const Scene := preload("res://scenes/actors/visuals/gunslinger_motion.tscn")
const OUTFITS := [&"", &"gun_trail", &"gun_hunter", &"gun_sunset"]
const ScatterScene := preload("res://scenes/actors/visuals/scattergunner_motion.tscn")
const Shotgun := preload("res://scripts/presentation/actors/shotgun_art.gd")
const SUITS := [&"", &"scatter_convoy", &"scatter_cistern", &"scatter_bastion"]
const WEAPONS := [&"", &"scatter_iron", &"scatter_burrow", &"scatter_thunder"]
const DT := 1.0 / 60.0
var checks := 0
var failures := 0


func _initialize() -> void:
	call_deferred("run")


func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		printerr("FAIL: ", label)


func run() -> void:
	check(Shotgun.ATLAS.get_size() == Vector2(512, 2560), "shotgun atlas with four carry rows")
	for scene: PackedScene in [Scene, ScatterScene]:
		for index in OUTFITS.size():
			for sector in 8:
				var body := scene.instantiate() as Body
				root.add_child(body)
				check(body.shotgun == (scene == ScatterScene), "firearm type")
				body.set_outfit(SUITS[index] if body.shotgun else OUTFITS[index])
				var forward := Vector3.BACK.rotated(Vector3.UP, sector * PI / 4.0)
				exercise(body, index * 8 + sector, forward)
				if body.shotgun:
					check_shotgun(index, sector)
				body.free()
	print("GUNSLINGER MOTION checks=", checks, " failures=", failures)
	quit(1 if failures > 0 else 0)


func check_shotgun(index: int, sector: int) -> void:
	var model := Shotgun.index_of(WEAPONS[index])
	check(model == index, "shotgun identity")
	var preview := Sprite2D.new()
	for pose in 24:
		var step := Shotgun.phase(pose)
		var carry := pose < 17 or pose > 21
		var row := 36 + index if carry else index * 9 + (pose - 18 if pose in [19, 20] else 0)
		var rect := Shotgun.cell(model, sector, step)
		var grip := Shotgun.grip(sector, pose)
		var tip := Shotgun.tip(model, sector, pose)
		Shotgun.preview(WEAPONS[index], sector, pose, preview)
		check(rect == Rect2(64 * sector, 64 * row, 64, 64) and rect == preview.region_rect
			and preview.visible and preview.position == grip - Shotgun.BODY_CENTER
			and Rect2(Vector2.ZERO, Body.CELL).has_point(grip)
			and not tip.is_zero_approx() and Rect2(-32, -32, 64, 64).has_point(tip),
			"shotgun model %d direction %d pose %d" % [index, sector, pose])
	preview.free()


func exercise(body: Body, row: int, forward: Vector3) -> void:
	var seen := {}
	var label := "%s row %d " % [body.name, row]
	var atlas := body.upper.texture
	check(atlas != null and body.lower.texture == atlas and atlas.get_size() == Body.CELL * Vector2(24, 32),
		label + "shared atlas")
	check(body.cell_point(Body.FEET).is_equal_approx(body.global_position), label + "floor pivot")
	var consistent := true
	for phase in 3:
		var velocity := forward * (float(phase) * 0.5)
		for frame in 90:
			body.advance_motion(DT, velocity, forward, false, &"idle" if phase == 0 else &"move")
			seen[body.pose] = true
			var top := body.upper.region_rect
			var bottom := body.lower.region_rect
			consistent = consistent and top.position.y == row * 56 and top.end.y == bottom.position.y \
				and bottom.end.y == (row + 1) * 56 and top.position.x == bottom.position.x
	check(consistent, label + "no gap or sector drift in idle, walk and run")
	for step in 10:
		body.advance_motion(DT, -forward, forward, true, &"move")
		seen[body.pose] = true
	check(body.pose == Body.AIM and body.facing == row % 8, label + "draw while backpedaling")
	body.snap_shot(forward)
	check(body.pose == Body.KICK and body.facing == row % 8, label + "same-step kick")
	seen[body.pose] = true
	var feet := {}
	for step in 60:
		body.advance_motion(DT, -forward, forward, false, &"attack" if step < 15 else &"move")
		seen[body.pose] = true
		if body.pose >= 16 and body.pose <= 22:
			feet[body.lower.region_rect.position.x] = true
	check(feet.size() >= 5, label + "independent leg cycle through recoil and return")
	check(seen.size() == 24 and body.pose in range(10, 16), label + "all frames exercised including start and stop")
	body.snap_shot(-forward)
	check(body.facing == (row + 4) % 8 and body.pose == Body.KICK, label + "instant aim reversal")
	body.advance_motion(DT, Vector3.ZERO, forward, false, &"death")
	check(body.pose == Body.KICK and body.facing == (row + 4) % 8, label + "death freezes pose")
	body.snap_shot(forward)
	body.holster()
	check(body.pose < 16 and body.facing == row % 8, label + "disarm clears recoil")
	body.advance_motion(DT, Vector3.ZERO, forward, false, &"idle")
	check(body.pose == Body.SHIFT, label + "deceleration")
	for step in 10:
		body.advance_motion(DT, Vector3.ZERO, forward, false, &"idle")
	check(body.pose < 4, label + "returned to idle")
	body.set_outfit(&"unknown")
	check(body.upper.region_rect.position.y == (row % 8) * 56, label + "fallback outfit")
