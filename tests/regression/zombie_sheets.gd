extends SceneTree
## Check the live sheet contract, every cell and the actual enemy clocks.
const Variants := preload("res://scripts/presentation/actors/zombie_variant.gd")
const Playback := preload("res://scripts/presentation/actors/zombie_playback.gd")
const Phase := preload("res://scripts/enemies/ai/attack_phase.gd")
const AtlasScene := preload("res://scenes/actors/visuals/zombie_variant.tscn")
const Death := preload("res://assets/sprites/zombies/death.tres")
var checks := 0
var failures := 0
var _front: Texture2D


func _initialize() -> void:
	run.call_deferred()


func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		if failures < 12:
			printerr("FAIL: ", label)
		failures += 1


func check_atlas(texture: Texture2D, cell: Vector2i, grid: Vector2i) -> void:
	check(texture.get_size() == Vector2(cell * grid), texture.resource_path)
	var image := texture.get_image()
	if image == null or image.get_size() != cell * grid:
		check(false, "Missing source cells in " + texture.resource_path)
		return
	var faces := {}
	for row in grid.y:
		for column in grid.x:
			var frame := image.get_region(Rect2i(cell * Vector2i(column, row), cell))
			check(frame.get_used_rect().has_area(), "%s row %d column %d" % [texture.resource_path, row, column])
			if column == 0 and row < 36 and texture == _front:
				faces[hash(frame.get_data())] = true
	if texture == _front:
		check(faces.size() == 36, "each head and clothing combination has its own front view")


func run() -> void:
	var view := AtlasScene.instantiate() as Playback
	view.configure_variant(0)
	check(view.editor_warnings().is_empty(), "editor checks")
	check(view.direction_sheets.size() == 4 and view.body.hframes == 28 and view.body.vframes == 72, "grid")
	check(view.find_children("*", "Sprite3D", true, false).size() == 1 and view.body.offset == Vector2(0, 21)
			and view.body.texture_filter == BaseMaterial3D.TEXTURE_FILTER_NEAREST, "single crisp sprite, ground at y=47")
	_front = view.direction_sheets[0]
	for texture in view.direction_sheets:
		check_atlas(texture, Vector2i(48, 52), Vector2i(28, 72))
	check(Death.problems().is_empty() and Death.valid_regions() == 20 and is_equal_approx(Death.pixel_size, 0.05),
		"shared death art and pixel density")
	check_atlas(Death.atlas, Vector2i(48, 44), Vector2i(20, 36))
	for row in Variants.VARIANT_COUNT:
		view.configure_variant(row)
		check(is_equal_approx(view.body.pixel_size, Death.pixel_size) and view.body.texture == _front,
			"spawn scale and front view")
		for heading in 8:
			check_sequence(view, row, heading)
	view.free()
	root.add_child((load("res://scenes/actors/visuals/zombie_roster.tscn") as PackedScene).instantiate())
	for kind: String in ["walker", "runner"]:
		check_clocks(kind)
	print("ZOMBIE SHEETS checks=", checks, " failures=", failures)
	quit(0 if failures == 0 else 1)


func check_sequence(view: Playback, row: int, heading: int) -> void:
	var direction := Vector3.BACK.rotated(Vector3.UP, PI * heading / 4.0)
	var y := row + (36 if heading >= 4 else 0)
	var body := view.body
	view.set_motion(direction, false)
	check(body.texture == view.direction_sheets[heading % 4] and not body.flip_h and not body.flip_v,
		"independently authored headings")
	var rate := view.walk_fps if row < 18 else view.run_fps
	for step in 8:
		check(body.frame_coords == Vector2i(4 + step, y), "stride")
		view._process(1.0 / rate)
	view.set_motion(Vector3.ZERO, false)
	for step in 4:
		check(body.frame_coords == Vector2i(step, y), "idle keeps the last heading")
		view._process(1.0 / view.idle_fps)
	for step in 8:
		view.set_combat_motion(Vector3.ZERO, true, direction, step)
		view._process(1.0)
		check(body.frame_coords == Vector2i(12 + step, y), "stationary strike holds until clock advances")
		view.set_combat_motion(-direction, true, direction, step)
		check(body.frame_coords == Vector2i(20 + step, y), "movement under attack preserves facing and pose")


func check_clocks(kind: String) -> void:
	var actor = (load("res://scenes/enemies/enemy.tscn") as PackedScene).instantiate()
	actor.definition = load("res://data/enemies/%s.tres" % kind)
	actor.configure_spawn(1.0, false, -1, 4)
	root.add_child(actor)
	var phase: Phase = actor.melee_phase
	var pose: Callable = actor._variant_pose
	check(pose.is_valid() and actor._timed_variant_pose, "live timed motion binding")
	check(phase.try_start() and actor._zombie_attack_pose() == 0, "windup")
	phase.advance(phase.windup_seconds * 0.85)
	check(actor._zombie_attack_pose() == 2, "prepared attack")
	check(phase.advance(phase.windup_seconds * 0.2) and phase.begin_active(), "active window")
	var impacts := {}
	for tick in 60:
		if not phase.is_striking():
			break
		var index: int = actor._zombie_attack_pose()
		var window: int = actor.melee_combo.window_at(phase.active_span_start, phase.active_elapsed)
		if window >= 0:
			impacts[window] = true
			check(index == 3 + window * 2, "pose matches damage window")
		else:
			check(index in [4, 6], "no impact between claws")
		phase.advance(1.0 / 60.0)
	check(impacts.size() == (1 if kind == "walker" else 2), "strike count")
	check(phase.is_recovering() and actor._zombie_attack_pose() >= 4, "recovery")
	phase.advance(phase.recovery_seconds)
	check(actor._zombie_attack_pose() == -1, "cooldown frees movement")
	if kind == "walker":
		var flesh: Phase = actor.flesh_phase
		check(flesh.try_start() and actor._zombie_attack_pose() == 0, "flesh throw windup")
		flesh.advance(flesh.windup_seconds * 0.95)
		check(actor._zombie_attack_pose() == 3, "extended arm before release")
		flesh.finish()
		check(actor._zombie_attack_pose() == -1, "throw releases pose")
	actor.free()
