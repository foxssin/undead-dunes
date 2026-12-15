extends SceneTree

# ---------------------------------------------------------------------------
# ENEMY INTERACTIONS VISUAL (docs/ARCHITECTURE.md "Enemy
# interactions"): ACTUAL renderer captures of the UNCHANGED existing hazard
# looks while they now damage normal units. Real composed arenas, the real
# Player trigger, real enemy spawns, the real HazardField / CombatController
# path, the real Gravebound Pursuer (accepted PursuerFixture staging).
#
#   poison   a player-killed Bloated's puddle in WARNING (target untouched),
#            ACTIVE (the target inside loses HP) and FADING, with a normal
#            Walker target standing in it
#   boss     a real Pursuer cleave: ACTIVE with a Walker inside (hit once)
#            and the boss itself at the apex (immune, untouched)
#   chain    the causal poison sequence: Bloated A (player kill) -> its
#            poison kills Bloated B -> B's generation-1 poison kills Walker C
#
# FIT / READABILITY (every capture, also headless): the piece's centre and
# every staged actor project inside the viewport with a margin, the field's
# projected radius is at least MIN_RADIUS_PX PHYSICAL pixels, and the target's
# screen point lies inside the projected field. With a renderer the captured
# image must have the exact window size and must not be flat (luminance spread
# in the field's screen box), so a blank or black frame can never pass.
# PHYSICAL PIXELS (stretch-aware sampling): projections are LOGICAL viewport coordinates of the
# canvas_items / expand stretch (1280 x 960 for a 640 x 480 window); every
# image sample and readability radius is converted to the image's physical
# pixels first. Per capture, explicit controls prove it: the logical viewport
# maps uniformly onto the whole image, a flat synthetic frame never passes,
# and one white pixel at the field's converted centre is sampled.
#
#   <godot_console.exe> --path . --audio-driver Dummy --fixed-fps 60 \
#       --script res://tests/visual/enemy_interactions_visual.gd [-- --out=<absolute folder>]
#   (Compatibility: add --rendering-method gl_compatibility; Forward+ is the
#   project default; run BOTH)
# Prints "SECTION", "CAPTURE", "info:" and
# "ENEMY INTERACTIONS VISUAL captures=N checks=N failures=M sections=K/3"
# (captures=0 headless: every gameplay and fit check still runs). A
# wrong-sized frame fails and is saved only as "<name>.INVALID-<W>x<H>.png".
# Four persistence leases; settings / profile files compared by SHA-256.
# ---------------------------------------------------------------------------

const Paths := preload("res://tests/support/test_paths.gd")
const PursuerFixture := preload("res://tests/support/pursuer_fixture.gd")
const DamageSource := preload("res://scripts/combat/damage_source.gd")
const EffectContext := preload("res://scripts/combat/enemy_effect_context.gd")
const ARENA_SCENE := "res://scenes/run/arena.tscn"
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const WALKER := "res://data/enemies/walker.tres"
const BLOATED := "res://data/enemies/bloated.tres"
const OUTPUT := "enemy_interactions_visual"
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
const MIN_RADIUS_PX := 24.0
const SCREEN_MARGIN := 8.0

var checks := 0
var failures := 0
var captures := 0
var section := ""
var section_counts := {}
# Reachable headless, both window sizes together.
var section_minimums := {"poison": 28, "boss": 16, "chain": 22}
var manifest: Array = []
var gi: Node
var gl: Node
var ga: Node
var gp: Node
var session: Node


func check(value: bool, label: String) -> void:
	checks += 1
	section_counts[section] = int(section_counts.get(section, 0)) + 1
	if not value:
		failures += 1
		print("FAIL: [", section, "] ", label)


func begin(section_name: String) -> void:
	section = section_name
	section_counts[section_name] = int(section_counts.get(section_name, 0))
	print("SECTION ", section_name)


func frames(count: int) -> void:
	for index in range(count):
		await process_frame


func rendering() -> bool:
	return DisplayServer.get_name() != "headless"


func wait_until(condition: Callable, max_msec: int) -> bool:
	var start := Time.get_ticks_msec()
	while not bool(condition.call()):
		if Time.get_ticks_msec() - start > max_msec:
			return bool(condition.call())
		await process_frame
	return true


func window_size() -> Vector2i:
	return DisplayServer.window_get_size() if rendering() else root.size


func set_window(size_value: Vector2i) -> bool:
	if rendering():
		if DisplayServer.window_get_mode() != DisplayServer.WINDOW_MODE_WINDOWED:
			DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED)
		DisplayServer.window_set_size(size_value)
	root.size = size_value
	var settled := await wait_until(func() -> bool: return window_size() == size_value and root.size == size_value, 2000)
	await frames(3)
	return settled and window_size() == size_value and root.size == size_value


func until(condition: Callable, max_steps: int) -> bool:
	paused = false
	for index in range(max_steps):
		if bool(condition.call()):
			return true
		await physics_frame
	return bool(condition.call())


func _initialize() -> void:
	_run_suite.call_deferred()


func _run_suite() -> void:
	gi = root.get_node("GameInput")
	gl = root.get_node("GameLocale")
	ga = root.get_node("GameAudio")
	gp = root.get_node("GameProgress")
	session = root.get_node("RunSession")
	var stamps := _file_stamps()
	var saved_character: int = session.selected_character
	gi.begin_debug_lease()
	gl.begin_debug_lease()
	ga.debug_persistence_leases += 1
	gp.begin_debug_lease()
	gl.set_locale_now("en")
	print("info: renderer method=%s adapter=%s display=%s" % [RenderingServer.get_current_rendering_method(),
		RenderingServer.get_video_adapter_name(), DisplayServer.get_name()])
	for size_value: Vector2i in [Vector2i(1280, 720), Vector2i(640, 480)]:
		var tag := "%dx%d" % [size_value.x, size_value.y]
		begin("poison")
		var settled := await set_window(size_value)
		check(not rendering() or settled, "%s: the window settled (windowed)" % tag)
		await _poison(size_value, tag)
		begin("boss")
		await _boss(size_value, tag)
		begin("chain")
		await _chain(size_value, tag)
	_write_manifest()
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(6)
	session.selected_character = saved_character
	gp.end_debug_lease()
	ga.debug_persistence_leases = maxi(0, int(ga.debug_persistence_leases) - 1)
	gl.end_debug_lease()
	gi.end_debug_lease()
	ga.stop_all_sfx()
	ga.stop_music(0.0)
	await create_timer(0.3, true, false, true).timeout
	section = "teardown"
	check(_file_stamps() == stamps, "the real input/locale/audio/progress files are byte-identical (SHA-256)")
	var complete := 0
	for section_name: String in section_minimums:
		var count := int(section_counts.get(section_name, 0))
		print("SECTION %s checks=%d" % [section_name, count])
		if count < int(section_minimums[section_name]):
			failures += 1
			print("FAIL: SECTION INCOMPLETE %s (%d < %d)" % [section_name, count, int(section_minimums[section_name])])
		else:
			complete += 1
	print("ENEMY INTERACTIONS VISUAL captures=%d checks=%d failures=%d sections=%d/%d" % [captures, checks, failures,
		complete, section_minimums.size()])
	quit(0 if failures == 0 and complete == section_minimums.size() else 1)


func _file_stamps() -> Dictionary:
	var result := {}
	for path: String in PERSISTED:
		result[path] = FileAccess.get_sha256(path) if FileAccess.file_exists(path) else "missing"
	return result


func _write_manifest() -> void:
	var file := FileAccess.open(Paths.output_file(OUTPUT, "manifest.json"), FileAccess.WRITE)
	if file != null:
		file.store_string(JSON.stringify(manifest, "  "))
		file.close()


# ---------------------------------------------------------------- helpers --

func new_arena(seed_value: int) -> Node:
	gp.end_debug_lease()
	gp.begin_debug_lease()
	paused = false
	session.selected_character = 0
	session.selected_mode = 0
	session.selected_map_id = &"desert_dunes"
	session.set_ultimate(0, &"")
	var arena: Node = (load(ARENA_SCENE) as PackedScene).instantiate()
	arena.set("travel_fade_seconds", 0.0)
	for property in ["upgrade_seed", "loot_seed", "spawn_seed", "boss_seed", "oasis_seed", "area_seed", "mutation_seed"]:
		arena.set(property, seed_value)
	change_scene_to_node(arena)
	await frames(6)
	arena.director.spawning_enabled = false
	arena.run_state.immunity_remaining = 1.0e6
	arena.combat.clear_transient_actors(null)
	await until(func() -> bool: return false, 2)
	return arena


func spawn(arena: Node, path: String, offset: Vector3, health_multiplier: float, xp: int = 0) -> Node3D:
	var hero: Node3D = arena.player
	var enemy: Node3D = arena.director.spawn_definition(load(path), {"health_multiplier": health_multiplier, "xp_reward": xp,
		"provenance": DamageSource.PROVENANCE_REGULAR}, hero.global_position + offset)
	if enemy != null:
		enemy.set("movement_speed", 0.0)
		enemy.set("player", null)
	return enemy


func alive(enemy: Node3D) -> bool:
	return is_instance_valid(enemy) and not bool(enemy.get("is_dead"))


func health(enemy: Node3D) -> float:
	return float(enemy.get("health")) if is_instance_valid(enemy) else -1.0


func shoot(arena: Node, enemy: Node3D) -> void:
	var offset: Vector3 = enemy.global_position - (arena.player as Node3D).global_position
	offset.y = 0.0
	arena.player.shot_cooldown = 0.0
	arena.player._perform_attack(offset.normalized())


func puddle_of(arena: Node, owner_id: int) -> Node3D:
	for hazard: Node in arena.hazards.get_children():
		if not hazard.is_queued_for_deletion() and int(hazard.get_meta(&"hazard_source_id", 0)) == owner_id:
			return hazard as Node3D
	return null


func camera_of(_arena: Node) -> Camera3D:
	# The arena's active gameplay camera (the root viewport's current camera).
	return root.get_viewport().get_camera_3d()


func fits(camera: Camera3D, point: Vector3) -> bool:
	if camera == null or camera.is_position_behind(point):
		return false
	var screen := camera.unproject_position(point)
	var rect := root.get_visible_rect().grow(-SCREEN_MARGIN)
	return rect.has_point(screen)


func projected_radius(camera: Camera3D, center: Vector3, radius: float) -> float:
	# LOGICAL viewport pixels (see PHYSICAL PIXELS).
	if camera == null:
		return 0.0
	var a := camera.unproject_position(center)
	var b := camera.unproject_position(center + Vector3(radius, 0.0, 0.0))
	return a.distance_to(b)


# PHYSICAL PIXELS (stretch-aware sampling). Camera3D.unproject_position and get_visible_rect()
# answer in the root viewport's LOGICAL 2D space: the content-scaled canvas of
# the project's canvas_items / expand stretch (base 1280 x 720), e.g. 1280 x 960
# for a 640 x 480 window. The captured Image (and the window) has PHYSICAL
# pixels. Every image sample and every readability radius is converted from
# logical to physical first; at 1280 x 720 the conversion is the identity.
func physical_scale(physical_size: Vector2i) -> Vector2:
	var visible := root.get_visible_rect()
	if visible.size.x <= 0.0 or visible.size.y <= 0.0:
		return Vector2.ZERO
	return Vector2(physical_size) / visible.size


func to_physical(point: Vector2, physical_size: Vector2i) -> Vector2:
	return (point - root.get_visible_rect().position) * physical_scale(physical_size)


func fit_checks(arena: Node, piece: Node3D, radius: float, actors: Array, label: String) -> void:
	# See FIT / READABILITY (gameplay-side, valid headless too).
	var camera := camera_of(arena)
	check(camera != null and is_instance_valid(piece) and fits(camera, piece.global_position), "%s: the field is on screen" % label)
	for actor: Variant in actors:
		var node := actor as Node3D
		check(is_instance_valid(node) and fits(camera, node.global_position), "%s: a staged actor is on screen" % label)
	if camera != null and is_instance_valid(piece):
		# Readability in PHYSICAL window pixels (see PHYSICAL PIXELS); the
		# projection is horizontal, so the uniform x scale applies.
		var pixels := projected_radius(camera, piece.global_position, radius) * physical_scale(root.size).x
		check(pixels >= MIN_RADIUS_PX, "%s: the field reads at %.1f physical px radius (>= %.0f)" % [label, pixels,
			MIN_RADIUS_PX])


func capture(arena: Node, file_name: String, expected: Vector2i, focus: Vector3, radius: float, note: String) -> void:
	paused = true
	await frames(3)
	print("CAPTURE ", file_name)
	manifest.append({"file": file_name + ".png", "size": "%dx%d" % [expected.x, expected.y], "kind": "actual-layout",
		"renderer": RenderingServer.get_current_rendering_method(), "note": note,
		"interactions": (arena.combat.enemy_interactions.call(&"snapshot") as Dictionary).duplicate(true),
		"staging": "immune player, spawning off, pinned enemies, real kills / real Pursuer"})
	if not rendering():
		paused = false
		return
	if window_size() != expected or root.size != expected:
		await set_window(expected)
	var valid_path := Paths.output_file(OUTPUT, file_name + ".png")
	if FileAccess.file_exists(valid_path):
		DirAccess.remove_absolute(valid_path)
	await RenderingServer.frame_post_draw
	var image := root.get_texture().get_image()
	check(image != null and image.get_size() == expected, "%s: the capture is really %dx%d" % [file_name, expected.x, expected.y])
	if image == null:
		paused = false
		return
	if image.get_size() != expected:
		image.save_png(Paths.output_file(OUTPUT, "%s.INVALID-%dx%d.png" % [file_name, image.get_width(), image.get_height()]))
		paused = false
		return
	_coordinate_controls(arena, file_name, expected, focus, radius)
	check(_spread(arena, image, focus, radius) > 0.04, "%s: the field region is not a flat frame" % file_name)
	image.save_png(valid_path)
	captures += 1
	paused = false


func _coordinate_controls(arena: Node, file_name: String, expected: Vector2i, focus: Vector3, radius: float) -> void:
	# Explicit controls of PHYSICAL PIXELS and of _spread itself, on
	# synthetic images of the capture's own size (never saved, never replacing
	# a capture; the real capture is judged by the unchanged > 0.04 check).
	var visible := root.get_visible_rect()
	var scale_value := physical_scale(expected)
	check(absf(scale_value.x - scale_value.y) < 0.01 and scale_value.x > 0.0 and scale_value.x <= 1.0
		and to_physical(visible.position, expected).is_equal_approx(Vector2.ZERO)
		and to_physical(visible.end, expected).is_equal_approx(Vector2(expected)),
		"%s: coordinate control: the logical viewport %s maps uniformly onto the whole %dx%d image (scale %.3f)"
		% [file_name, str(visible.size), expected.x, expected.y, scale_value.x])
	var flat := Image.create_empty(expected.x, expected.y, false, Image.FORMAT_RGBA8)
	flat.fill(Color(0.3, 0.5, 0.2))
	check(_spread(arena, flat, focus, radius) <= 0.04, "%s: negative control: a flat frame of this size never passes" % file_name)
	var camera := camera_of(arena)
	var marked := Image.create_empty(expected.x, expected.y, false, Image.FORMAT_RGBA8)
	marked.fill(Color.BLACK)
	var dot := Vector2i(-1, -1)
	if camera != null:
		var physical := to_physical(camera.unproject_position(focus), expected)
		dot = Vector2i(int(physical.x), int(physical.y))
	var inside := dot.x >= 0 and dot.y >= 0 and dot.x < expected.x and dot.y < expected.y
	if inside:
		marked.set_pixel(dot.x, dot.y, Color.WHITE)
	check(inside and _spread(arena, marked, focus, radius) > 0.04,
		"%s: positive control: ONE white pixel at the field's physical centre %s is sampled" % [file_name, str(dot)])


func _spread(arena: Node, image: Image, focus: Vector3, radius: float) -> float:
	# Luminance spread in the field's screen box (readability, never blank).
	# The box is converted from LOGICAL viewport coordinates to the image's
	# PHYSICAL pixels (see PHYSICAL PIXELS) before any sample is read.
	var camera := camera_of(arena)
	if camera == null:
		return 0.0
	var image_size := Vector2i(image.get_width(), image.get_height())
	var scale_value := physical_scale(image_size)
	var center := to_physical(camera.unproject_position(focus), image_size)
	var half := maxf(projected_radius(camera, focus, radius) * scale_value.x, 8.0)
	var low := 1.0
	var high := 0.0
	for y in range(9):
		for x in range(9):
			var point := center + Vector2(lerpf(-half, half, float(x) / 8.0), lerpf(-half, half, float(y) / 8.0))
			var px := clampi(int(point.x), 0, image.get_width() - 1)
			var py := clampi(int(point.y), 0, image.get_height() - 1)
			var luminance := image.get_pixel(px, py).get_luminance()
			low = minf(low, luminance)
			high = maxf(high, luminance)
	return high - low


# ---------------------------------------------------------------- scenes --

func _poison(size_value: Vector2i, tag: String) -> void:
	var arena: Node = await new_arena(5151)
	var bloated := spawn(arena, BLOATED, Vector3(2.5, 0.0, 2.0), 1.0)
	var target := spawn(arena, WALKER, Vector3(3.3, 0.0, 2.4), 20.0)
	await until(func() -> bool: return false, 2)
	bloated.set("health", 0.5)
	var bloated_id := bloated.get_instance_id()
	shoot(arena, bloated)
	check(await until(func() -> bool: return not alive(bloated), 90), "%s: a real player shot killed the Bloated" % tag)
	await frames(2)
	var puddle := puddle_of(arena, bloated_id)
	var context := puddle.get("enemy_effect") as EffectContext if puddle != null else null
	check(puddle != null and context != null and context.is_player_caused(), "%s: the real puddle carries a player-caused context" % tag)
	if puddle == null:
		return
	var radius := float((puddle.get("definition") as HazardDefinition).radius)
	var start := health(target)
	await until(func() -> bool: return float(puddle.get("phase_time")) >= 0.35, 60)
	check(int(puddle.get("phase")) == 0 and health(target) == start, "%s: WARNING: the target inside is untouched" % tag)
	fit_checks(arena, puddle, radius, [target], "%s warning" % tag)
	await capture(arena, "poison_warning_%s" % tag, size_value, puddle.global_position, radius, "WARNING: harmless, target inside")
	await until(func() -> bool: return bool(puddle.call(&"can_infect")) and health(target) < start, 120)
	check(bool(puddle.call(&"can_infect")) and health(target) < start, "%s: ACTIVE: the target inside lost HP" % tag)
	fit_checks(arena, puddle, radius, [target], "%s active" % tag)
	await capture(arena, "poison_active_%s" % tag, size_value, puddle.global_position, radius, "ACTIVE: target damaged")
	var during := health(target)
	puddle.call(&"evict")
	await until(func() -> bool: return false, 3)
	check(is_instance_valid(puddle) and int(puddle.get("phase")) == 2, "%s: FADING (evicted)" % tag)
	await capture(arena, "poison_fading_%s" % tag, size_value, puddle.global_position, radius, "FADING: harmless")
	check(health(target) == during, "%s: FADING never damages" % tag)
	check(start - during <= 100.0, "%s: the damage stays within the 100 HP cap" % tag)


func _boss(size_value: Vector2i, tag: String) -> void:
	var arena: Node = await new_arena(5252)
	var walker := spawn(arena, WALKER, Vector3(30.0, 0.0, 30.0), 30.0)
	paused = false
	var boss: Node3D = await PursuerFixture.spawn(self, arena)
	check(boss != null, "%s: a real Gravebound Pursuer" % tag)
	if boss == null:
		return
	var boss_health := health(boss)
	var started: bool = await PursuerFixture.force(self, arena, boss, PursuerFixture.CLEAVE, PursuerFixture.CLEAVE_RANGE,
		PursuerFixture.CLEAVE_BEARING)
	check(started, "%s: the real cleave started" % tag)
	await frames(2)
	var blade: Node3D = null
	for piece in PursuerFixture.pieces_of(arena, PursuerFixture.CLEAVE):
		blade = piece
	check(blade != null and blade.get("enemy_effect") != null, "%s: the cleave carries a boss context" % tag)
	if blade == null:
		return
	var shape := blade.get("shape") as HazardShape
	var axis := shape.direction()
	walker.global_position = Vector3(blade.global_position.x + axis.x * shape.radius * 0.6, walker.global_position.y,
		blade.global_position.z + axis.y * shape.radius * 0.6)
	var start := health(walker)
	await until(func() -> bool: return bool(blade.call(&"can_infect")) and health(walker) < start, 300)
	check(health(walker) == start - 100.0, "%s: the Walker inside took exactly 100 HP" % tag)
	check(health(boss) == boss_health, "%s: the boss at the apex is immune" % tag)
	var focus := blade.global_position + Vector3(axis.x, 0.0, axis.y) * shape.radius * 0.5
	fit_checks(arena, blade, shape.radius * 0.5, [walker, boss], "%s cleave" % tag)
	await capture(arena, "boss_cleave_active_%s" % tag, size_value, focus, shape.radius * 0.5, "ACTIVE cleave: walker hit, boss immune")


func _chain(size_value: Vector2i, tag: String) -> void:
	var arena: Node = await new_arena(5353)
	var a := spawn(arena, BLOATED, Vector3(-2.0, 0.0, 3.0), 1.0)
	var b := spawn(arena, BLOATED, Vector3(0.0, 0.0, 3.0), 1.0)
	var c := spawn(arena, WALKER, Vector3(2.0, 0.0, 3.0), 1.0, 1)
	await until(func() -> bool: return false, 2)
	a.set("health", 0.5)
	b.set("health", 10.0)
	c.set("health", 10.0)
	var a_id := a.get_instance_id()
	var b_id := b.get_instance_id()
	shoot(arena, a)
	check(await until(func() -> bool: return not alive(a), 90), "%s: the player's shot killed A" % tag)
	await frames(2)
	var a_puddle := puddle_of(arena, a_id)
	check(a_puddle != null and (a_puddle.get("enemy_effect") as EffectContext).generation == 0, "%s: A's root poison" % tag)
	if a_puddle == null:
		return
	var radius := float((a_puddle.get("definition") as HazardDefinition).radius)
	check(await until(func() -> bool: return not alive(b), 300), "%s: A's poison killed B" % tag)
	await frames(2)
	var b_puddle := puddle_of(arena, b_id)
	var b_context := b_puddle.get("enemy_effect") as EffectContext if b_puddle != null else null
	check(b_context != null and b_context.generation == 1 and b_context.is_player_caused(), "%s: B's generation-1 causal poison" % tag)
	if b_puddle == null:
		return
	fit_checks(arena, b_puddle, radius, [c], "%s chain B" % tag)
	await capture(arena, "chain_b_puddle_%s" % tag, size_value, b_puddle.global_position, radius, "B died; its puddle warns over C")
	check(await until(func() -> bool: return not alive(c), 300), "%s: B's poison killed C" % tag)
	await frames(2)
	check(int(arena.causal_chain_kills) == 2 and int(arena.direct_weapon_kills) == 1, "%s: two causal kills, one direct" % tag)
	fit_checks(arena, b_puddle, radius, [], "%s chain C" % tag)
	await capture(arena, "chain_c_killed_%s" % tag, size_value, b_puddle.global_position, radius, "C killed by the causal chain")
	check(int(arena.assist_kills) == 0, "%s: no assist credit in a causal chain" % tag)
