extends SceneTree

const Visual := preload("res://scenes/actors/visuals/gravebound_pursuer_motion.tscn")
const Tune := preload("res://data/bosses/gravebound_pursuer_tuning.tres")
const Motion := preload("res://scripts/presentation/actors/pursuer_motion.gd")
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
	var size := Vector2i(128, 128)
	check(image.get_size() == size * Vector2i(32, 32), "sheet dimensions")
	check(sprite.offset == Vector2(0, 39) and is_equal_approx(sprite.pixel_size, 0.05), "foot registration")
	check(not image.has_mipmaps() and sprite.texture_filter == BaseMaterial3D.TEXTURE_FILTER_NEAREST, "sampling")
	for row in 16:
		model.face(Vector3.BACK.rotated(Vector3.UP, PI * (row % 8) / 4.0), row >= 8)
		for column in 64:
			model.show_cell(column)
			var cell := Vector2i(column % 32, row + (16 if column >= 32 else 0))
			check(sprite.frame_coords == cell, "wrong cell %s" % cell)
			var region := image.get_region(Rect2i(cell * size, size))
			var used := region.get_used_rect()
			check(used.has_area() and used.position.x > 0 and used.position.y > 0 and used.end.x < size.x
				and used.end.y < size.y, "clipped or empty cell %s" % cell)
			if row >= 8:
				var normal := image.get_region(Rect2i((cell - Vector2i(0, 8)) * size, size))
				check(normal.get_data() != region.get_data(), "missing escalation %s" % cell)
		model.rise(0.0)
		check(sprite.frame_coords.x == 12, "first emergence cell")
		model.rise(1.0)
		check(sprite.frame_coords.x == 17, "emerged")
		model.approach(0.0, false)
		check(sprite.frame_coords.x == 0, "idle")
		model.approach(1.0, true)
		check(sprite.frame_coords.x == 11, "walk cycle")
		model.windup(BossAttackPattern.Kind.CLEAVE, 1.19, 1.2)
		check(sprite.frame_coords == Vector2i(22, row), "cleave drawn back")
		model.strike(BossAttackPattern.Kind.CLEAVE, Tune.cleave_active_seconds * 0.99, Tune)
		check(sprite.frame_coords == Vector2i(29, row), "cleave follows through")
		model.windup(BossAttackPattern.Kind.FURROW, 0.0, 1.3)
		check(sprite.frame_coords == Vector2i(30, row), "furrow first bank")
		model.windup(BossAttackPattern.Kind.FURROW, 1.28, 1.3)
		check(sprite.frame_coords == Vector2i(4, row + 16), "furrow descending")
		model.strike(BossAttackPattern.Kind.FURROW, 0.0, Tune)
		check(sprite.frame_coords == Vector2i(5, row + 16), "ground contact on first eruption")
		for beat in Tune.ring_radii.size():
			model.strike(BossAttackPattern.Kind.RING, beat * Tune.ring_stagger_seconds, Tune)
			check(sprite.frame_coords == Vector2i(13 + 3 * beat, row + 16), "one strike per ring")
		model.recovery(1.0)
		check(sprite.frame_coords == Vector2i(25, row + 16), "recovery")
		model.collapse(1.0)
		check(sprite.frame_coords == Vector2i(31, row + 16), "collapsed")
	model.free()
	print("PURSUER SHEETS checks=", checks, " failures=", failures)
	quit(int(failures > 0))
