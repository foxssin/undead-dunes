extends SceneTree

const Visual := preload("res://scenes/actors/visuals/dune_abomination_motion.tscn")
const Tune := preload("res://data/bosses/dune_abomination_escalation.tres")
const Motion := preload("res://scripts/presentation/actors/abomination_motion.gd")
var checks := 0
var failures := 0


func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		printerr("FAIL: ", label)


func _initialize() -> void:
	var model := Visual.instantiate() as Motion
	var sprite := model.get_node("Body") as Sprite3D
	var image := sprite.texture.get_image()
	var size := Vector2i(104, 108)
	check(image.get_size() == size * Vector2i(39, 16), "sheet dimensions")
	check(sprite.offset == Vector2(0, 40) and is_equal_approx(sprite.pixel_size, 0.05), "foot registration")
	check(not image.has_mipmaps() and sprite.texture_filter == BaseMaterial3D.TEXTURE_FILTER_NEAREST, "sampling")
	for row in 16:
		model.face(Vector3.BACK.rotated(Vector3.UP, PI * (row % 8) / 4.0), row >= 8)
		for column in 39:
			model.show_cell(column)
			var cell := Vector2i(column, row)
			check(sprite.frame_coords == cell, "wrong cell %s" % cell)
			var region := image.get_region(Rect2i(cell * size, size))
			var used := region.get_used_rect()
			check(used.has_area() and used.position.x > 0 and used.position.y > 0 and used.end.x < size.x
				and used.end.y < size.y, "clipped or empty cell %s" % cell)
			if row >= 8:
				var normal := image.get_region(Rect2i(Vector2i(column, row - 8) * size, size))
				check(normal.get_data() != region.get_data(), "missing escalation %s" % cell)
		model.rise(0.0)
		check(sprite.frame_coords.x == 33, "underground")
		model.approach(0.0, false)
		check(sprite.frame_coords.x == 0, "idle")
		model.approach(0.2, true)
		check(sprite.frame_coords.x == 5, "walk")
		for kind in [BossAttackPattern.Kind.CHARGE, BossAttackPattern.Kind.SLAM, BossAttackPattern.Kind.QUAKE]:
			model.windup(kind, 1.0)
			check(sprite.frame_coords.x in [12, 20, 26], "full tell")
			model.strike(kind, 0.0, Tune)
			check(sprite.frame_coords.x in [13, 21, 27], "attack starts immediately")
		for beat in Tune.ring_count():
			model.strike(BossAttackPattern.Kind.QUAKE, beat * Tune.quake_stagger_seconds, Tune)
			check(sprite.frame_coords.x == 27, "ring impact")
		model.recovery(1.0)
		check(sprite.frame_coords.x == 32, "recovery")
		model.collapse(1.0)
		check(sprite.frame_coords == Vector2i(38, row), "collapsed")
	model.free()
	print("ABOMINATION SHEETS checks=", checks, " failures=", failures)
	quit(int(failures > 0))
