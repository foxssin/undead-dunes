extends SceneTree

# ---------------------------------------------------------------------------
# PASSIVE FORMATION (docs/ARCHITECTURE.md "Passive formation"): the screen-
# space layout of Sentinel Revolvers, Scrap Guardians and Warden Blades
# together, headless, no arena (the rendered arena run is
# tests/visual/passive_formation_visual.gd).
#
#   layout   the shipped camera (orthographic, size 18, pitch -55 deg) is the
#            formation's default basis; the hero sprite frame / silhouette;
#            ring order and screen clearances derived from the rules; the
#            revolvers stay outside the hero and inside the shield ring at
#            any aim; rank independence of the revolver pivots; teleport
#            threshold; screen helpers
#   loop     every rank combination (Warden x Scrap x Sentinel ranks 0-3,
#            i.e. the six distinct geometries incl. the 3 + 3 + 2 maximum)
#            over the FULL common loop (9.6 s, every 0.05 s) with both
#            revolvers sweeping their aim through full turns at maximum
#            recoil: the drawn opaque texels of the hero (union of EVERY
#            frame), each revolver, shield and blade (incl. its trail) keep
#            at least PassiveFormation.MIN_GAP_PIXELS of empty screen at the
#            reference resolution, pairwise
#   muzzle   a bare Sentinel effect + view firing at targets in 8 directions:
#            the shot starts at the logged muzzle, which IS the drawn barrel
#            tip on screen (<= 0.5 px) at the firing step; the firing gun
#            turns to the shot's on-screen angle, the muzzle flash sits on
#            the tip, a small recoil follows, the aim holds and returns to
#            the outward rest pose; alternating shots; rank III double shot
#   collision no shot through a wall standing between a pivot and its
#            barrel tip; after the wall is gone every logged muzzle has a
#            clear line from its pivot; the search budgets are unchanged; a
#            Warden cut spark lies ON the touching blade's swept segment; a
#            teleport never cuts along the jump (Warden) nor sweeps a shield
#            across it (Scrap); drawn shields ARE the block centres
#   cleanup  travel resets (rest pose, no recoil, no shot, views cleared),
#            close hides everything, nothing steps afterwards
#
# Summary: "PASSIVE FORMATION checks=N failures=M sections=K/5"; exit 1 on any
# failure or an incomplete section.
# Run: <godot_console.exe> --headless --path . --audio-driver Dummy \
#          --script res://tests/regression/passive_formation.gd
# ---------------------------------------------------------------------------

const Formation := preload("res://scripts/passives/passive_formation.gd")
const SentinelRules := preload("res://scripts/passives/sentinel_revolvers_rules.gd")
const ScrapRules := preload("res://scripts/passives/scrap_guardians_rules.gd")
const WardenRules := preload("res://scripts/passives/warden_blades_rules.gd")
const Screen := preload("res://tests/support/formation_screen.gd")
# Effects name the RunFlow class and the views build nodes: LOADED AT RUNTIME
# (after startup), never preloaded by this SceneTree script.
const SENTINEL_EFFECT_PATH := "res://scripts/passives/sentinel_revolvers_effect.gd"
const SENTINEL_VIEW_PATH := "res://scripts/passives/sentinel_revolvers_view.gd"
const SCRAP_EFFECT_PATH := "res://scripts/passives/scrap_guardians_effect.gd"
const SCRAP_VIEW_PATH := "res://scripts/passives/scrap_guardians_view.gd"
const WARDEN_EFFECT_PATH := "res://scripts/passives/warden_blades_effect.gd"
const WARDEN_VIEW_PATH := "res://scripts/passives/warden_blades_view.gd"
const RUN_FLOW_PATH := "res://scripts/run/run_flow.gd"
const TARGET_PATH := "res://tests/fixtures/sentinel_target.gd"
const ARENA_SCENE := "res://scenes/run/arena.tscn"
const PLAYER_SCENE := "res://scenes/player/player.tscn"
const GUNSLINGER_FRAMES := "res://assets/sprites/gunslinger/preview_frames.tres"
const STEP := 0.05
const LOOP_STEP := 0.05
# At rest a revolver's lowest drawn cell clears the hero frame's centre line
# by at least this many reference pixels (~17 with the 0.28 m BACK_OFFSET,
# ~8 without it: level with the held weapon).
const REST_LIFT_PIXELS := 14.0
const SECTION_MINIMUMS := {"layout": 12, "loop": 9, "muzzle": 30, "collision": 12, "cleanup": 8}

var checks := 0
var failures := 0
var section := ""
var section_counts := {}
var sections_complete := 0
var stage: Node3D
var hero: Node3D
var space: PhysicsDirectSpaceState3D
var hero_sprite: AnimatedSprite3D
var extra_frames: SpriteFrames


func check(value: bool, label: String) -> void:
	checks += 1
	section_counts[section] = int(section_counts.get(section, 0)) + 1
	if not value:
		failures += 1
		print("FAIL: [", section, "] ", label)


func begin_section(section_name: String) -> void:
	section = section_name
	section_counts[section_name] = 0
	print("SECTION ", section_name)


func end_section() -> void:
	var count := int(section_counts.get(section, 0))
	print("SECTION %s checks=%d" % [section, count])
	if count < int(SECTION_MINIMUMS.get(section, 1)):
		failures += 1
		print("FAIL: SECTION INCOMPLETE %s (%d < %d)" % [section, count, int(SECTION_MINIMUMS.get(section, 1))])
	else:
		sections_complete += 1


func _initialize() -> void:
	_run_suite.call_deferred()


func _run_suite() -> void:
	_build_hero_sprite()
	begin_section("layout")
	_test_layout()
	end_section()
	begin_section("loop")
	await _setup()
	await _test_loop()
	_teardown()
	end_section()
	begin_section("muzzle")
	await _setup()
	await _test_muzzle()
	_teardown()
	end_section()
	begin_section("collision")
	await _setup()
	await _test_collision()
	_teardown()
	end_section()
	begin_section("cleanup")
	await _setup()
	await _test_cleanup()
	_teardown()
	end_section()
	if hero_sprite != null:
		hero_sprite.free()
	await physics_frame
	print("PASSIVE FORMATION checks=%d failures=%d sections=%d/%d" % [checks, failures, sections_complete,
		SECTION_MINIMUMS.size()])
	quit(0 if failures == 0 and sections_complete == SECTION_MINIMUMS.size() else 1)


# ---------------------------------------------------------------- helpers --

func _setup() -> void:
	stage = Node3D.new()
	stage.name = "FormationStage"
	root.add_child(stage)
	hero = Node3D.new()
	hero.name = "FormationHero"
	stage.add_child(hero)
	hero.global_position = Vector3.ZERO
	space = stage.get_world_3d().direct_space_state
	await physics_frame


func _teardown() -> void:
	if stage != null and is_instance_valid(stage):
		stage.free()
	stage = null
	hero = null


func scene_properties(scene_path: String, node_suffix: String) -> Dictionary:
	# The overridden properties of one node of a packed scene, read from its
	# SceneState (nothing is instantiated).
	var result := {}
	var packed := load(scene_path) as PackedScene
	if packed == null:
		return result
	var state := packed.get_state()
	for index in range(state.get_node_count()):
		if not String(state.get_node_path(index)).ends_with(node_suffix):
			continue
		for property in range(state.get_node_property_count(index)):
			result[String(state.get_node_property_name(index, property))] = state.get_node_property_value(index, property)
		break
	return result


func _build_hero_sprite() -> void:
	# The shipped body sprite of the player scene, rebuilt from its saved
	# properties (frames, pixel size, height, billboard): the hero footprint.
	var props := scene_properties(PLAYER_SCENE, "AnimatedSprite3D")
	hero_sprite = AnimatedSprite3D.new()
	hero_sprite.sprite_frames = props.get("sprite_frames", null)
	hero_sprite.pixel_size = float(props.get("pixel_size", 0.01))
	hero_sprite.billboard = int(props.get("billboard", 0))
	hero_sprite.transform = props.get("transform", Transform3D.IDENTITY)
	extra_frames = load(GUNSLINGER_FRAMES) as SpriteFrames


func hero_cells(origin: Vector3, basis: Basis) -> Dictionary:
	# The UNION of every frame of the scene sprite and of the character's
	# own frames resource (whatever pose the hero is in).
	var cells := Screen.animated_cells(hero_sprite, origin + hero_sprite.position, origin, basis, true)
	if extra_frames != null:
		var probe := AnimatedSprite3D.new()
		probe.sprite_frames = extra_frames
		probe.pixel_size = hero_sprite.pixel_size
		probe.billboard = hero_sprite.billboard
		Screen.animated_cells(probe, origin + hero_sprite.position, origin, basis, true, cells)
		probe.free()
	return cells


func add_target(at: Vector3) -> StaticBody3D:
	var body: StaticBody3D = (load(TARGET_PATH) as GDScript).new(true)
	stage.add_child(body)
	body.global_position = at
	return body


func add_wall(center: Vector3, size: Vector3) -> StaticBody3D:
	var body := StaticBody3D.new()
	body.name = "FormationWall"
	body.collision_layer = 1
	body.collision_mask = 0
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = size
	shape.shape = box
	body.add_child(shape)
	stage.add_child(body)
	body.global_position = center
	return body


func new_view(path: String) -> Node3D:
	var view: Node3D = (load(path) as GDScript).new()
	stage.add_child(view)
	return view


func new_effect(path: String, view: Node3D) -> RefCounted:
	var effect: RefCounted = (load(path) as GDScript).new()
	effect.call("setup", (load(RUN_FLOW_PATH) as GDScript).new(), hero, Callable(), view)
	return effect


func step_effect(effect: RefCounted, rank: int, with_space: bool = true) -> void:
	await physics_frame
	if effect.has_method("earliest_intercept"):
		effect.call("advance", STEP, rank)
	else:
		effect.call("advance", STEP, rank, space if with_space else null)


func run_until_shot(effect: RefCounted, rank: int, seconds: float) -> bool:
	var before := int(effect.get("shots_fired"))
	for index in range(int(ceilf(seconds / STEP))):
		await step_effect(effect, rank)
		if int(effect.get("shots_fired")) > before:
			return true
	return false


func run_for(effect: RefCounted, rank: int, seconds: float) -> void:
	for index in range(int(ceilf(seconds / STEP - 0.0001))):
		await step_effect(effect, rank)


func flat(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()


func gun_radius() -> float:
	# The farthest opaque texel corner of the revolver art from its centre.
	var image: Image = (load(SENTINEL_VIEW_PATH) as GDScript).call("revolver_image")
	var best := 0.0
	for y in range(image.get_height()):
		for x in range(image.get_width()):
			if image.get_pixel(x, y).a <= 0.0:
				continue
			for corner: Vector2 in [Vector2(x, y), Vector2(x + 1, y), Vector2(x, y + 1), Vector2(x + 1, y + 1)]:
				best = maxf(best, (corner - Vector2(image.get_width(), image.get_height()) * 0.5).length())
	return best * SentinelRules.PIXEL


# ----------------------------------------------------------------- layout --

func _test_layout() -> void:
	var camera := scene_properties(ARENA_SCENE, "Player/Camera3D")
	var transform: Transform3D = camera.get("transform", Transform3D.IDENTITY)
	var basis := Formation.default_view_basis()
	check(int(camera.get("projection", -1)) == Camera3D.PROJECTION_ORTHOGONAL and is_equal_approx(float(camera.get("size", 0.0)), Formation.CAMERA_SIZE)
		and transform.basis.x.is_equal_approx(basis.x) and transform.basis.y.is_equal_approx(basis.y) and transform.basis.z.is_equal_approx(basis.z),
		"the shipped run camera is the formation's orthographic default basis (size 18, pitch -55 deg)")
	check(hero_sprite.sprite_frames != null and is_equal_approx(hero_sprite.pixel_size, 0.035)
		and is_equal_approx(hero_sprite.position.y, Formation.HERO_CENTRE_HEIGHT) and hero_sprite.billboard != BaseMaterial3D.BILLBOARD_DISABLED,
		"the hero body sprite: 0.035 m texels, centred 0.9 m above the feet, a billboard")
	var frame := hero_sprite.sprite_frames.get_frame_texture(hero_sprite.sprite_frames.get_animation_names()[0], 0) \
		if hero_sprite.sprite_frames != null else null
	check(frame != null and is_equal_approx(float(frame.get_height()) * hero_sprite.pixel_size * 0.5, Formation.HERO_HALF_EXTENT),
		"HERO_HALF_EXTENT is half the 64 px frame (1.12 m)")
	var hero_box := Screen.element("hero", hero_cells(Vector3.ZERO, basis))
	var limit := Formation.pixels(Formation.HERO_HALF_WIDTH)
	check(not bool(hero_box.empty) and float((hero_box.low as Vector2i).x) >= -limit and float((hero_box.high as Vector2i).x) <= limit,
		"every frame's silhouette stays within HERO_HALF_WIDTH (%s .. %s px of +-%.1f)" % [hero_box.low, hero_box.high, limit])
	check(WardenRules.BASE_RADIUS - ScrapRules.ORBIT_RADIUS >= 0.9 - 0.0001 and WardenRules.RANK_ONE_RADIUS > WardenRules.BASE_RADIUS
		and ScrapRules.ORBIT_RADIUS - SentinelRules.SIDE_OFFSET >= 0.9 - 0.0001,
		"ring order: revolvers 1.3 m < shields 2.2 m < blades 3.1 / 3.4 m (>= 0.9 m apart)")
	# Front / back of the shield ring against the WHOLE hero frame on screen.
	var centre_y := Formation.screen_offset(Vector3.UP * Formation.HERO_CENTRE_HEIGHT, basis).y
	var front := Formation.screen_offset(Vector3(0.0, ScrapRules.HIT_HEIGHT, ScrapRules.ORBIT_RADIUS), basis).y
	var back := Formation.screen_offset(Vector3(0.0, ScrapRules.HIT_HEIGHT, -ScrapRules.ORBIT_RADIUS), basis).y
	var gap := Formation.MIN_GAP_PIXELS / Screen.PIXELS_PER_METRE
	check(front + ScrapRules.SHIELD_RADIUS < centre_y - Formation.HERO_HALF_EXTENT - gap
		and back - ScrapRules.SHIELD_RADIUS > centre_y + Formation.HERO_HALF_EXTENT + gap,
		"on screen the shields pass below and above the whole hero frame")
	var reach := gun_radius() + SentinelRules.RECOIL_DISTANCE + SentinelRules.HOVER_AMPLITUDE
	check(SentinelRules.SIDE_OFFSET - reach > Formation.HERO_HALF_WIDTH + gap,
		"a revolver at any aim, hover and recoil stays clear of the hero silhouette (%.3f m left)"
			% (SentinelRules.SIDE_OFFSET - reach - Formation.HERO_HALF_WIDTH))
	var pivot_flat := Vector2(SentinelRules.SIDE_OFFSET, SentinelRules.BACK_OFFSET).length()
	check(pivot_flat + reach < ScrapRules.ORBIT_RADIUS - ScrapRules.SHIELD_RADIUS,
		"and inside the shield ring (pivot %.3f m from the player)" % pivot_flat)
	# The pivots' ACTUAL projected offset: exactly SIDE_OFFSET left / right on
	# screen, and BACK_OFFSET behind the player lifts them above the plain
	# shoulder projection (clear of the held weapon at rest).
	var side := Formation.side_axis(basis)
	var lift := Formation.pixels(Formation.screen_offset(SentinelRules.back_axis(side) * SentinelRules.BACK_OFFSET, basis).y)
	var projected := lift >= 8.0 and lift <= 10.0
	for clock: float in [0.0, 0.4, 0.8, 1.2]:
		for index in range(SentinelRules.REVOLVERS):
			var offset := Formation.screen_offset(SentinelRules.revolver_anchor(Vector3.ZERO, index, clock, side), basis)
			var shoulder := Formation.screen_offset(Vector3.UP * (SentinelRules.MUZZLE_HEIGHT + SentinelRules.hover(clock, index)), basis).y
			projected = projected and absf(offset.x - SentinelRules.revolver_side(index) * SentinelRules.SIDE_OFFSET) < 0.0001 \
				and absf(Formation.pixels(offset.y - shoulder) - lift) < 0.01
	check(projected, "the revolver pivots project exactly 1.3 m left / right and %.1f px above the shoulder line" % lift)
	var same := true
	for rank in range(-1, 5):
		var effect := SentinelRules.rank_effect(rank)
		same = same and float(effect.side) == SentinelRules.SIDE_OFFSET and float(effect.back) == SentinelRules.BACK_OFFSET \
			and float(effect.height) == SentinelRules.MUZZLE_HEIGHT
	check(same, "the revolver pivots never change with the rank")
	check(not Formation.teleported(Vector3.ZERO, Vector3(3.9, 5.0, 0.0)) and Formation.teleported(Vector3.ZERO, Vector3(0.0, 0.0, 4.1))
		and not Formation.teleported(Vector3.INF, Vector3.ZERO), "teleport: a flat jump beyond 4 m; never from no position")
	check(is_equal_approx(Formation.pixels(1.0), 40.0) and Formation.side_axis(basis).is_equal_approx(Vector3.RIGHT)
		and is_equal_approx(Formation.screen_angle(Vector3.RIGHT, basis), 0.0) and Formation.screen_angle(Vector3.FORWARD, basis) > 1.5,
		"40 px per metre; screen right is world +X; away from the camera reads as up")
	var turned := Formation.screen_basis(basis, 0.8)
	check(Formation.screen_offset(turned.x, basis).is_equal_approx(Vector2(cos(0.8), sin(0.8))) and turned.z.is_equal_approx(basis.z),
		"a screen basis faces the camera and turns in the screen plane")


# ------------------------------------------------------------------- loop --

func _test_loop() -> void:
	var basis := Formation.default_view_basis()
	var origin := Vector3(5.0, 0.0, -7.0)
	hero.global_position = origin
	var side := Formation.side_axis(basis)
	var hero_footprint := Screen.element("hero", hero_cells(origin, basis))
	var warden_view := new_view(WARDEN_VIEW_PATH)
	var scrap_view := new_view(SCRAP_VIEW_PATH)
	var sentinel_view := new_view(SENTINEL_VIEW_PATH)
	await process_frame
	sentinel_view.call("set_view_basis", basis)
	# REAL visuals at rest (outward aim, no recoil, every hover phase): each
	# drawn revolver's LOWEST opaque cell sits well above the hero frame's
	# centre line (where the held weapon rests), not level with it.
	var centre_px := Formation.pixels(Formation.screen_offset(Vector3.UP * Formation.HERO_CENTRE_HEIGHT, basis).y)
	var resting_above := true
	var lowest_seen := INF
	for clock: float in [0.0, 0.4, 0.8, 1.2]:
		var rest_pivots: Array[Vector3] = [SentinelRules.revolver_anchor(origin, 0, clock, side),
			SentinelRules.revolver_anchor(origin, 1, clock, side)]
		sentinel_view.call("show_revolvers", rest_pivots,
			PackedFloat32Array([SentinelRules.rest_angle(0), SentinelRules.rest_angle(1)]), PackedFloat32Array([0.0, 0.0]))
		var resting := sprite_elements(sentinel_view.get("revolvers"), "revolver", origin, basis)
		resting_above = resting_above and resting.size() == SentinelRules.REVOLVERS
		for element in resting:
			resting_above = resting_above and not bool(element.empty) \
				and float((element.low as Vector2i).y) >= centre_px + REST_LIFT_PIXELS
			lowest_seen = minf(lowest_seen, float((element.low as Vector2i).y) - centre_px)
	check(resting_above, "at rest both drawn revolvers sit >= %.0f px above the hero centre line (lowest %.1f px)"
		% [REST_LIFT_PIXELS, lowest_seen])
	var tested := {}
	var samples_total := 0
	var seen_angles := PackedFloat32Array()
	for warden_rank in range(WardenRules.MAX_RANK + 1):
		for scrap_rank in range(ScrapRules.MAX_RANK + 1):
			var key := geometry_key(warden_rank, scrap_rank, 0)
			if tested.has(key):
				continue
			var radius := WardenRules.radius(warden_rank)
			var blades := WardenRules.blade_count(warden_rank)
			var shields := ScrapRules.shield_count(scrap_rank)
			var clash := ""
			var samples := 0
			var t := 0.0
			while t <= Formation.FULL_LOOP_SECONDS + 0.0001:
				var shield_spots: Array[Vector3] = []
				for index in range(shields):
					shield_spots.append(origin + ScrapRules.shield_offset(0.37 + ScrapRules.angular_speed() * t, index, shields))
				var blade_spots: Array[Vector3] = []
				var blade_angles := PackedFloat32Array()
				for index in range(blades):
					var phase := 1.91 + WardenRules.angular_speed() * t
					blade_spots.append(origin + Vector3.UP * WardenRules.BLADE_HEIGHT + WardenRules.blade_offset(phase, index, blades, radius))
					blade_angles.append(WardenRules.blade_angle(phase, index, blades))
				var pivots: Array[Vector3] = [SentinelRules.revolver_anchor(origin, 0, t, side),
					SentinelRules.revolver_anchor(origin, 1, t, side)]
				var aims := PackedFloat32Array([wrapf(0.3 + 2.9 * t, -PI, PI), wrapf(1.1 - 3.7 * t, -PI, PI)])
				seen_angles.append(aims[0])
				scrap_view.call("show_shields", shield_spots, true)
				warden_view.call("show_blades", blade_spots, blade_angles)
				sentinel_view.call("show_revolvers", pivots, aims,
					PackedFloat32Array([SentinelRules.RECOIL_DISTANCE, SentinelRules.RECOIL_DISTANCE]))
				var elements: Array[Dictionary] = [hero_footprint]
				elements.append_array(sprite_elements(scrap_view.get("shields"), "shield", origin, basis))
				elements.append_array(sprite_elements(warden_view.get("blades"), "blade", origin, basis))
				elements.append_array(sprite_elements(sentinel_view.get("revolvers"), "revolver", origin, basis))
				if elements.size() != 1 + shields + blades + SentinelRules.REVOLVERS:
					clash = "missing element at %.2f s" % t
					break
				clash = Screen.first_clash(elements, int(Formation.MIN_GAP_PIXELS))
				if not clash.is_empty():
					clash += " at %.2f s" % t
					break
				samples += 1
				t += LOOP_STEP
			samples_total += samples
			tested[key] = true
			check(clash.is_empty() and samples >= int(Formation.FULL_LOOP_SECONDS / LOOP_STEP),
				"Warden rank %d (%d blades, %.1f m) + Scrap rank %d (%d shields) + 2 revolvers: >= %d px apart over the full %.1f s loop (%d samples)%s"
					% [warden_rank, blades, radius, scrap_rank, shields, int(Formation.MIN_GAP_PIXELS), Formation.FULL_LOOP_SECONDS,
						samples, "" if clash.is_empty() else ": " + clash])
	check(tested.size() == 6, "six distinct geometries were sampled (%d)" % tested.size())
	var covered := true
	for warden_rank in range(WardenRules.MAX_RANK + 1):
		for scrap_rank in range(ScrapRules.MAX_RANK + 1):
			for sentinel_rank in range(SentinelRules.MAX_RANK + 1):
				covered = covered and tested.has(geometry_key(warden_rank, scrap_rank, sentinel_rank))
	check(covered, "all 64 rank combinations map onto a sampled geometry (incl. the 3 + 3 + 2 maximum)")
	var buckets := {}
	for angle in seen_angles:
		buckets[int(floorf((angle + PI) / (TAU / 16.0))) % 16] = true
	check(buckets.size() == 16 and samples_total >= 6 * 190, "the revolver aims swept every 22.5 deg sector (%d samples)" % samples_total)


func geometry_key(warden_rank: int, scrap_rank: int, sentinel_rank: int) -> String:
	var sentinel := SentinelRules.rank_effect(sentinel_rank)
	return "%.3f|%d|%d|%.3f|%.3f" % [WardenRules.radius(warden_rank), WardenRules.blade_count(warden_rank),
		ScrapRules.shield_count(scrap_rank), float(sentinel.side), float(sentinel.height)]


func sprite_elements(sprites: Array, label: String, origin: Vector3, basis: Basis) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	for index in range(sprites.size()):
		var sprite: Sprite3D = sprites[index]
		if sprite.visible:
			result.append(Screen.element("%s%d" % [label, index], Screen.sprite_cells(sprite, origin, basis)))
	return result


# ----------------------------------------------------------------- muzzle --

func _test_muzzle() -> void:
	var view := new_view(SENTINEL_VIEW_PATH)
	var effect := new_effect(SENTINEL_EFFECT_PATH, view)
	await process_frame
	var basis := Formation.default_view_basis()
	var revolvers_used := {}
	for index in range(8):
		var direction := Vector3(cos(TAU * float(index) / 8.0), 0.0, sin(TAU * float(index) / 8.0))
		var aimed := add_target(direction * 4.0)
		await physics_frame
		var fired := await run_until_shot(effect, 0, 2.0)
		check(fired, "direction %d: a shot was fired" % index)
		var log_entries: Array = effect.call("fire_log")
		var last: Dictionary = log_entries[log_entries.size() - 1] if not log_entries.is_empty() else {}
		var firing := int(last.get("revolver", -1))
		revolvers_used[firing] = true
		var muzzle: Vector3 = last.get("muzzle", Vector3.INF)
		var started := false
		for record: Dictionary in effect.call("projectile_records"):
			started = started or ((record.position as Vector3).is_equal_approx(muzzle) and float(record.travelled) == 0.0)
		var drawn_tip: Vector3 = view.call("barrel_tip", firing) if firing >= 0 else Vector3.ZERO
		var miss := Screen.screen_distance(drawn_tip, muzzle, basis) if firing >= 0 else INF
		check(started and firing >= 0 and miss <= 0.5,
			"direction %d: the shot starts at the muzzle, which IS the drawn barrel tip (%.3f px)" % [index, miss])
		var angles: PackedFloat32Array = effect.call("revolver_angles")
		var shot_angle := Formation.screen_angle(last.get("direction", Vector3.RIGHT), basis)
		check(firing >= 0 and absf(wrapf(angles[maxi(firing, 0)] - shot_angle, -PI, PI)) < 0.0001
			and is_zero_approx(float((effect.call("revolver_recoils") as PackedFloat32Array)[maxi(firing, 0)])),
			"direction %d: the firing revolver points along its actual shot, no recoil yet at the firing step" % index)
		aimed.free()
		await run_for(effect, 0, 0.7)
	check(revolvers_used.has(0) and revolvers_used.has(1), "both revolvers fired (alternating ticks)")
	# Recoil, hold and return to rest.
	var target := add_target(Vector3(0.5, 0.0, -4.0))
	await physics_frame
	check(await run_until_shot(effect, 0, 2.0), "a shot for the recoil check")
	var shot: Dictionary = (effect.call("fire_log") as Array).back()
	var revolver := int(shot.revolver)
	var flash: Sprite3D = (view.get("muzzles") as Array)[revolver]
	check(flash.visible and flash.global_position.is_equal_approx(shot.muzzle), "the muzzle flash sits on the barrel tip")
	target.free()
	await step_effect(effect, 0)
	var kick := float((effect.call("revolver_recoils") as PackedFloat32Array)[revolver])
	var drawn: Sprite3D = (view.get("revolvers") as Array)[revolver]
	var pivot: Vector3 = (effect.call("revolver_positions") as Array)[revolver]
	check(kick > 0.0 and kick <= SentinelRules.RECOIL_DISTANCE and absf(drawn.global_position.distance_to(pivot) - kick) < 0.0001,
		"a small visible recoil follows the shot (%.3f m) along the barrel" % kick)
	var held := float((effect.call("revolver_angles") as PackedFloat32Array)[revolver])
	await run_for(effect, 0, SentinelRules.AIM_HOLD - 3.0 * STEP)
	check(is_equal_approx(float((effect.call("revolver_angles") as PackedFloat32Array)[revolver]), held)
		and is_zero_approx(float((effect.call("revolver_recoils") as PackedFloat32Array)[revolver])),
		"the aim holds for the aim-hold time; the recoil is over")
	await run_for(effect, 0, 3.0 * STEP + PI / SentinelRules.TURN_SPEED + 0.1)
	check((effect.call("revolver_angles") as PackedFloat32Array) == PackedFloat32Array([SentinelRules.rest_angle(0), SentinelRules.rest_angle(1)]),
		"idle: both revolvers return to their outward rest pose")
	var flips: Array = view.get("revolvers")
	check(bool((flips[0] as Sprite3D).flip_v) and not bool((flips[1] as Sprite3D).flip_v), "at rest the left gun is flipped (grip down)")
	# Alternation with one target.
	var steady := add_target(Vector3(0.0, 0.0, 3.5))
	await physics_frame
	var log_before := int(effect.get("shots_fired"))
	await run_for(effect, 0, 3.0)
	var order: Array[int] = []
	var entries: Array = effect.call("fire_log")
	for entry_index in range(entries.size() - (int(effect.get("shots_fired")) - log_before), entries.size()):
		order.append(int((entries[entry_index] as Dictionary).revolver))
	var alternating := order.size() >= 3
	for entry_index in range(order.size() - 1):
		alternating = alternating and order[entry_index] != order[entry_index + 1]
	check(alternating, "ranks 0-II: one shot per tick, alternating revolvers %s" % [order])
	steady.free()
	await run_for(effect, 0, 1.0)
	# Rank III: both revolvers fire in one tick, each from its own barrel tip.
	var left_target := add_target(Vector3(-3.0, 0.0, 1.0))
	var right_target := add_target(Vector3(3.0, 0.0, -1.0))
	await physics_frame
	var before := int(effect.get("shots_fired"))
	var double := false
	for index in range(60):
		await step_effect(effect, 3)
		if int(effect.get("shots_fired")) >= before + 2:
			double = true
			break
	var pair: Array = effect.call("fire_log")
	var both_tips := double and pair.size() >= 2
	if both_tips:
		for entry: Dictionary in [pair[pair.size() - 1], pair[pair.size() - 2]]:
			var pair_tip: Vector3 = view.call("barrel_tip", int(entry.revolver))
			both_tips = both_tips and Screen.screen_distance(pair_tip, entry.muzzle, basis) <= 0.5
		both_tips = both_tips and int((pair[pair.size() - 1] as Dictionary).revolver) != int((pair[pair.size() - 2] as Dictionary).revolver) \
			and int((pair[pair.size() - 1] as Dictionary).tick) == int((pair[pair.size() - 2] as Dictionary).tick)
	check(both_tips, "rank III: one tick fires from BOTH barrel tips")
	left_target.free()
	right_target.free()
	effect.call("close")


# -------------------------------------------------------------- collision --

func _test_collision() -> void:
	var view := new_view(SENTINEL_VIEW_PATH)
	var effect := new_effect(SENTINEL_EFFECT_PATH, view)
	await process_frame
	# A wall right beyond the right pivot (between it and its barrel tip) and
	# across both lines to the target: the eye -> pivot muzzle ray is clear,
	# every target line is not. No shot may start beyond it.
	var wall := add_wall(Vector3(1.5, 1.5, 0.0), Vector3(0.1, 3.0, 3.0))
	var target := add_target(Vector3(4.0, 0.0, 0.0))
	await physics_frame
	await run_for(effect, 0, 2.0)
	check(int(effect.get("shots_fired")) == 0 and int(target.get("hits_taken")) == 0, "no shot through the wall at the barrel")
	check(int(effect.get("los_blocked")) >= 1 and int(effect.get("muzzle_blocked")) == 0,
		"the pivot -> aim line refused it; the muzzles themselves were clear")
	wall.free()
	await run_for(effect, 0, SentinelRules.REFUSAL_MEMORY + 1.0)
	var clear := int(effect.get("shots_fired")) >= 1 and int(target.get("hits_taken")) >= 1
	for entry: Dictionary in effect.call("fire_log"):
		var query := PhysicsRayQueryParameters3D.create(entry.pivot, entry.muzzle, 1)
		clear = clear and space.intersect_ray(query).is_empty()
	check(clear, "without the wall the target is shot, and every pivot -> barrel tip line is clear")
	check(int(effect.get("max_tick_rays")) <= SentinelRules.LOS_RAY_BUDGET + SentinelRules.REVOLVERS
		and int(effect.get("max_tick_shapes")) <= SentinelRules.SEARCH_RINGS, "search budgets unchanged (rays %d, shapes %d)"
			% [int(effect.get("max_tick_rays")), int(effect.get("max_tick_shapes"))])
	effect.call("close")
	target.free()
	# Warden: the cut spark lies ON the touching blade.
	var warden_view := new_view(WARDEN_VIEW_PATH)
	var warden := new_effect(WARDEN_EFFECT_PATH, warden_view)
	await process_frame
	var cut_target := add_target(Vector3(WardenRules.BASE_RADIUS, 0.0, 0.0))
	await physics_frame
	for index in range(int(WardenRules.REVOLUTION_SECONDS / STEP) + 2):
		await step_effect(warden, 0)
		if int(warden.get("hits_confirmed")) >= 1:
			break
	var cuts: Array = warden.call("cut_log")
	var cut: Dictionary = cuts.back() if not cuts.is_empty() else {}
	var spot: Vector3 = cut.get("spot", Vector3.INF)
	var sweep := WardenRules.angular_speed() * WardenRules.BASE_RADIUS * STEP + 0.001
	check(not cuts.is_empty() and absf(flat(spot, hero.global_position) - WardenRules.BASE_RADIUS) < 0.05
		and absf(spot.y - WardenRules.BLADE_HEIGHT) < 0.0001 and spot.distance_to(cut.get("end", Vector3.INF)) <= sweep,
		"the cut spark is on the blade's swept segment at the drawn ring, not on the body")
	var shown := false
	for sprite: Sprite3D in warden_view.get("flashes"):
		shown = shown or (sprite.visible and sprite.global_position.is_equal_approx(spot))
	check(shown, "the spark sprite is drawn there")
	cut_target.free()
	# Warden teleport: a body on the jump line of a blade is never cut.
	await run_for(warden, 0, 0.7)
	var center := hero.global_position
	var blade: Vector3 = (warden.call("blade_positions") as Array)[0]
	var jump := Vector3(blade.x - center.x, 0.0, blade.z - center.z).normalized() * 4.5
	var phase_next := float(warden.get("phase")) + WardenRules.angular_speed() * STEP
	var predicted := center + jump + Vector3.UP * WardenRules.BLADE_HEIGHT + WardenRules.blade_offset(phase_next, 0, 2, WardenRules.BASE_RADIUS)
	var on_line := add_target(Vector3((blade.x + predicted.x) * 0.5, 0.0, (blade.z + predicted.z) * 0.5))
	await physics_frame
	var hits_before := int(warden.get("cut_attempts"))
	hero.global_position = center + jump
	await run_for(warden, 0, 0.5)
	check(int(warden.get("teleports")) == 1 and int(on_line.get("hits_taken")) == 0 and int(warden.get("cut_attempts")) == hits_before,
		"a 4.5 m jump is no sweep: the body on the jump line is never cut")
	check(flat(on_line.global_position, hero.global_position) < WardenRules.BASE_RADIUS - WardenRules.BLADE_RADIUS - 0.5,
		"(the body sits well inside the new ring, so only a jump sweep could have touched it)")
	on_line.free()
	# Scrap: drawn shields ARE the block centres; a teleport sweeps nothing.
	var scrap_view := new_view(SCRAP_VIEW_PATH)
	var scrap := new_effect(SCRAP_EFFECT_PATH, scrap_view)
	await process_frame
	await run_for(scrap, 0, 0.3)
	check(shields_drawn_at(scrap, scrap_view), "the drawn shields are the swept block centres")
	hero.global_position += Vector3(12.0, 0.0, -6.0)
	await step_effect(scrap, 0)
	check(int(scrap.get("teleports")) == 1 and (scrap.call("previous_positions") as Array) == (scrap.call("shield_positions") as Array),
		"a teleport restarts the shield sweep at the new place")
	check(shields_drawn_at(scrap, scrap_view) and flat((scrap.call("shield_positions") as Array)[0], hero.global_position) > ScrapRules.ORBIT_RADIUS - 0.01,
		"and the shields are drawn on the 2.2 m ring around the new place")
	await step_effect(scrap, 0)
	check(int(scrap.get("teleports")) == 1, "ordinary steps are no teleport")


func shields_drawn_at(scrap: RefCounted, view: Node3D) -> bool:
	var spots: Array = scrap.call("shield_positions")
	var shields: Array = view.get("shields")
	var shown := 0
	var same := true
	for index in range(shields.size()):
		var sprite: Sprite3D = shields[index]
		if sprite.visible:
			shown += 1
			same = same and index < spots.size() and sprite.global_position.is_equal_approx(spots[index])
	return same and shown == spots.size()


# ---------------------------------------------------------------- cleanup --

func _test_cleanup() -> void:
	var view := new_view(SENTINEL_VIEW_PATH)
	var effect := new_effect(SENTINEL_EFFECT_PATH, view)
	await process_frame
	var target := add_target(Vector3(-4.0, 0.0, 1.0))
	await physics_frame
	check(await run_until_shot(effect, 0, 2.0) and int(effect.call("active_count")) == 1, "a shot is in flight before travel")
	effect.call("reset_transient")
	check(int(effect.call("active_count")) == 0 and int(effect.call("live_context_count")) == 0
		and (view.call("visible_nodes") as Array).is_empty(), "travel: no shot, no flash, nothing drawn")
	check((effect.call("revolver_angles") as PackedFloat32Array) == PackedFloat32Array([PI, 0.0])
		and (effect.call("revolver_recoils") as PackedFloat32Array) == PackedFloat32Array([0.0, 0.0]),
		"travel: both revolvers back at rest, no recoil")
	target.free()
	await step_effect(effect, 0)
	check(int(view.get("shown_revolvers")) == 2, "the next PLAYING step draws the two revolvers again")
	effect.call("close")
	var steps := int(effect.get("steps"))
	await step_effect(effect, 0)
	check((view.call("visible_nodes") as Array).is_empty() and int(effect.get("steps")) == steps, "close: nothing steps or shows")
	var warden_view := new_view(WARDEN_VIEW_PATH)
	var warden := new_effect(WARDEN_EFFECT_PATH, warden_view)
	await process_frame
	await run_for(warden, 0, 0.2)
	warden.call("reset_transient")
	check((warden_view.call("visible_nodes") as Array).is_empty() and (warden.call("blade_positions") as Array).is_empty(),
		"Warden travel: blades and trails hidden, no sweep start kept")
	var scrap_view := new_view(SCRAP_VIEW_PATH)
	var scrap := new_effect(SCRAP_EFFECT_PATH, scrap_view)
	await process_frame
	await run_for(scrap, 0, 0.2)
	scrap.call("reset_transient")
	check((scrap_view.call("visible_nodes") as Array).is_empty() and not bool(scrap.call("is_armed")), "Scrap travel: shields hidden, not armed")
	scrap.call("close")
	await step_effect(scrap, 0)
	check((scrap_view.call("visible_nodes") as Array).is_empty(), "Scrap close: nothing shows")
