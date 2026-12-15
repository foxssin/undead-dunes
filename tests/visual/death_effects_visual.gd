extends SceneTree

# ---------------------------------------------------------------------------
# DEATH EFFECTS visual fixture (combat lifecycle): captures of the REAL arena,
# camera and render pipeline showing the two real users of the shared death /
# deferred-effect primitives with their EXISTING, unchanged presentation (no
# new art, no new SFX):
#   bloated-warning   a REAL Bloated death -> its infectious puddle in the
#                     WARNING phase at the frozen death point (the corpse was
#                     moved by a `defeated` listener first: the puddle must
#                     NOT follow it)
#   bloated-active    the same puddle ACTIVE (after its 0.6 s warning)
#   powder-blast      a REAL marked kill -> the resolved Powder Mark explosion
#                     (pixel flipbook + exact rim) at the frozen death point,
#                     next to a surviving tank
#   combined          an ACTIVE puddle and a freshly resolved blast in one still
# Per window size (1280x720 and 640x480, WINDOWED, exact PNG size asserted).
# The tree is PAUSED for every still; time advances only through real PLAYING
# iterations (step(n)). Fixture staging (also in the manifest): immune player,
# spawning off, enemies pinned in place (no pursuit), the moved corpse.
#
#   <godot_console.exe> --path . --audio-driver Dummy --fixed-fps 60 \
#       --script res://tests/visual/death_effects_visual.gd [-- --out=<absolute folder>]
#   (renderer: add --rendering-method gl_compatibility for Compatibility;
#   Forward+ is the project default)
# Prints "SECTION", "CAPTURE", "info:" and
# "DEATH EFFECTS VISUAL captures=N checks=N failures=M sections=K/K"
# (captures=0 headless: every gameplay check still runs). A wrong-sized frame
# fails and is saved only as "<name>.INVALID-<W>x<H>.png". All four
# persistence leases; settings/profile files compared by SHA-256.
# ---------------------------------------------------------------------------

const Paths := preload("res://tests/support/test_paths.gd")
const Art := preload("res://scripts/presentation/gunslinger_pixel_art.gd")
const DamageSource := preload("res://scripts/combat/damage_source.gd")
const DeathContext := preload("res://scripts/combat/death_context.gd")
const PowderMarks := preload("res://scripts/combat/powder_marks.gd")
const ARENA_SCENE := "res://scenes/run/arena.tscn"
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const WALKER := "res://data/enemies/walker.tres"
const TANK := "res://data/enemies/tank.tres"
const BLOATED := "res://data/enemies/bloated.tres"
# x100 enemy-health unit contract (docs/ARCHITECTURE.md, "Enemy health unit x100"): the legacy lethal
# fixture hit 50.0 is x100 like enemy HP (Walker 100, Bloated 500 at
# health_multiplier 1.0), so every "real death" here is still a genuine kill.
const LETHAL_HIT := 5000.0
const OUTPUT := "death_effects_visual"
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
const PHASE_WARNING := 0
const PHASE_ACTIVE := 1

var checks := 0
var failures := 0
var captures := 0
var section := ""
var section_counts := {}
# Reachable headless, both window sizes together (captures add size checks).
var section_minimums := {"puddle": 18, "powder": 12, "combined": 14}
var manifest: Array = []
var captured: Array = []
var _mover_offset := Vector3.ZERO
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


func step(count: int) -> void:
	# `count` PLAYING physics iterations: unpause inside the physics_frame
	# emission that starts the first one, pause inside the one after the last.
	if count <= 0:
		return
	paused = true
	await physics_frame
	paused = false
	for index in range(count):
		await physics_frame
	paused = true


func step_until(condition: Callable, max_steps: int) -> bool:
	for index in range(max_steps):
		if bool(condition.call()):
			return true
		await step(1)
	return bool(condition.call())


func capture(arena: Node, file_name: String, expected: Vector2i, note: String = "") -> void:
	var fx: Node = arena.combat.pixel_fx
	fx.call("refresh")
	await frames(3)
	print("CAPTURE ", file_name)
	var entry := {"file": file_name + ".png", "size": "%dx%d" % [expected.x, expected.y], "kind": "actual-layout",
		"renderer": RenderingServer.get_current_rendering_method(), "puddles": _puddle_summary(arena),
		"powder": {"done": int(arena.combat.powder_marks.explosions_done), "pending": int(arena.combat.powder_marks.pending_count()),
			"rims": (arena.combat.powder_marks as PowderMarks).blast_visuals().size()},
		"draw_calls": int(RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME)),
		"staging": "immune player, spawning off, pinned enemies, corpse moved by a defeated listener"}
	if not note.is_empty():
		entry["note"] = note
	manifest.append(entry)
	if not rendering():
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
		return
	if image.get_size() != expected:
		image.save_png(Paths.output_file(OUTPUT, "%s.INVALID-%dx%d.png" % [file_name, image.get_width(), image.get_height()]))
		return
	image.save_png(valid_path)
	captures += 1


func _puddle_summary(arena: Node) -> Array:
	var result: Array = []
	for hazard: Node3D in arena.hazards.live_hazards():
		result.append({"id": String((hazard.get("definition") as HazardDefinition).id), "phase": int(hazard.get("phase")),
			"age_s": snappedf(float(hazard.get("age")), 0.001), "at": str(hazard.global_position)})
	return result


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
		begin("puddle")
		var settled := await set_window(size_value)
		check(not rendering() or settled, "%s: the window settled (windowed)" % tag)
		await _puddle(size_value, tag)
		begin("powder")
		await _powder(size_value, tag)
		begin("combined")
		await _combined(size_value, tag)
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
	print("DEATH EFFECTS VISUAL captures=%d checks=%d failures=%d sections=%d/%d" % [captures, checks, failures, complete,
		section_minimums.size()])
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
	await step(2)
	return arena


func spawn(arena: Node, path: String, offset: Vector3, health_multiplier: float) -> Node3D:
	var hero: Node3D = arena.player
	var enemy: Node3D = arena.director.spawn_definition(load(path), {"health_multiplier": health_multiplier, "xp_reward": 0},
		hero.global_position + offset)
	if enemy != null:
		enemy.set("movement_speed", 0.0)
		enemy.set("player", null)
	return enemy


func _move_corpse(enemy: Node3D) -> void:
	enemy.global_position += _mover_offset


func move_before_arena(arena: Node, enemy: Node3D, offset: Vector3) -> void:
	var arena_notice := Callable(arena, &"on_enemy_defeated")
	enemy.disconnect(&"defeated", arena_notice)
	_mover_offset = offset
	enemy.connect(&"defeated", _move_corpse)
	enemy.connect(&"defeated", arena_notice)


func on_screen(camera: Camera3D, point: Vector3) -> bool:
	return not camera.is_position_behind(point) and root.get_visible_rect().has_point(camera.unproject_position(point))


func puddles(arena: Node) -> Array[Node3D]:
	var result: Array[Node3D] = []
	for hazard: Node3D in arena.hazards.live_hazards():
		if (hazard.get("definition") as HazardDefinition).id == &"infectious_puddle":
			result.append(hazard)
	return result


func capture_payload(_origin: Vector3, _direction: Vector3, payload: AttackPayload, critical: bool) -> void:
	captured.append([payload, critical])


func marking_payloads(arena: Node) -> Array:
	var payloads: Array = []
	arena.player.shot_requested.connect(capture_payload)
	for index in range(3):
		captured.clear()
		arena.player.shot_cooldown = 0.0
		arena.player._perform_attack(Vector3.BACK)
		if not captured.is_empty():
			payloads.append(captured[0][0])
	arena.player.shot_requested.disconnect(capture_payload)
	for bullet: Node in arena.bullets.get_children():
		arena.bullets.remove_child(bullet)
		bullet.queue_free()
	return payloads


func free_dead(bodies: Array) -> int:
	# Only bodies that REALLY died: the queue_free their paused flash tween
	# would end with (the manifest says so).
	var removed := 0
	for body: Variant in bodies:
		if is_instance_valid(body) and bool((body as Node).get("is_dead")):
			(body as Node).queue_free()
			removed += 1
	return removed


func blasts_spawned(arena: Node) -> int:
	return int((arena.combat.pixel_fx.get("spawned") as Dictionary).get(Art.Kind.BLAST, 0))


# ----------------------------------------------------------------- puddle --

func _puddle(size_value: Vector2i, tag: String) -> void:
	var arena: Node = await new_arena(6161)
	var camera: Camera3D = arena.camera
	var bloated := spawn(arena, BLOATED, Vector3(3.0, 0.0, 1.5), 1.0)
	await step(2)
	var death_point := bloated.global_position
	move_before_arena(arena, bloated, Vector3(-6.0, 0.0, -2.0))
	paused = true
	check(bool(bloated.call("take_attributed_hit", LETHAL_HIT, DamageSource.PROJECTILE)), "%s puddle: a real lethal hit" % tag)
	var context: DeathContext = bloated.call("get_death_context")
	await frames(2)
	var live := puddles(arena)
	check(live.size() == 1, "%s puddle: ONE puddle from the real death" % tag)
	if live.size() != 1:
		return
	var puddle := live[0]
	check(context != null and flat(puddle.global_position, death_point) < 0.01 and flat(context.position, death_point) < 0.01,
		"%s puddle: at the frozen death point" % tag)
	check(free_dead([bloated]) == 1, "%s puddle: the moved corpse is removed (its own squash would end so)" % tag)
	await step(6)
	check(int(puddle.get("phase")) == PHASE_WARNING and on_screen(camera, puddle.global_position),
		"%s puddle: WARNING on camera" % tag)
	await capture(arena, "bloated-warning-%s" % tag, size_value, "real Bloated death; the corpse was moved 6.3 m by a listener before the request")
	var active := await step_until(func() -> bool: return int(puddle.get("phase")) == PHASE_ACTIVE, 60)
	await step(6)
	check(active and bool(puddle.call("can_infect")) and on_screen(camera, puddle.global_position), "%s puddle: ACTIVE on camera" % tag)
	var definition: HazardDefinition = puddle.get("definition")
	check(is_equal_approx(definition.radius, 2.2) and puddles(arena).size() == 1, "%s puddle: unchanged radius, still one puddle" % tag)
	await capture(arena, "bloated-active-%s" % tag, size_value)
	check(arena.hazards.find_touching(death_point) == puddle, "%s puddle: the contact judge sees it at the death point" % tag)


func flat(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()


# ----------------------------------------------------------------- powder --

func _powder(size_value: Vector2i, tag: String) -> void:
	var arena: Node = await new_arena(6262)
	var camera: Camera3D = arena.camera
	check(bool(arena.player.apply_upgrade(&"powder_mark")), "%s powder: Powder Mark rank 1" % tag)
	var payloads := marking_payloads(arena)
	var marked := spawn(arena, WALKER, Vector3(4.0, 0.0, 0.5), 1.0)
	var neighbour := spawn(arena, TANK, Vector3(4.9, 0.0, 1.6), 60.0)
	await step(2)
	for payload: AttackPayload in payloads:
		arena.combat.on_projectile_contact(marked, payload)
	var marks: PowderMarks = arena.combat.powder_marks
	check(marks.is_marked(marked) and marks.mark_visual_of(marked) != null, "%s powder: a real mark with its reticle" % tag)
	var death_point := marked.global_position
	move_before_arena(arena, marked, Vector3(-5.0, 0.0, 3.0))
	var done := marks.explosions_done
	marked.call("take_attributed_hit", LETHAL_HIT, DamageSource.PROJECTILE)
	var resolved := await step_until(func() -> bool: return marks.explosions_done > done, 8)
	check(resolved and blasts_spawned(arena) == 1 and marks.blast_visuals().size() == 1,
		"%s powder: ONE real explosion -> one flipbook and one exact rim" % tag)
	var rims := marks.blast_visuals()
	check(rims.size() == 1 and flat(rims[0].global_position, death_point) < 0.01,
		"%s powder: the rim is at the frozen death point" % tag)
	check(float(neighbour.get("health")) < float(neighbour.get("max_health")) and not bool(neighbour.get("is_dead")),
		"%s powder: the surviving neighbour took the flat blast damage" % tag)
	check(free_dead([marked]) == 1 and on_screen(camera, death_point), "%s powder: corpse removed, blast centre on camera" % tag)
	await frames(2)
	await capture(arena, "powder-blast-%s" % tag, size_value,
		"real marked kill; corpse moved 5.8 m before the blast; neighbour shows its real blast hit flash")


# --------------------------------------------------------------- combined --

func _one_active_puddle(arena: Node) -> bool:
	var live := puddles(arena)
	return live.size() == 1 and int(live[0].get("phase")) == PHASE_ACTIVE


func _combined(size_value: Vector2i, tag: String) -> void:
	var arena: Node = await new_arena(6363)
	var camera: Camera3D = arena.camera
	check(bool(arena.player.apply_upgrade(&"powder_mark")), "%s combined: Powder Mark rank 1" % tag)
	var payloads := marking_payloads(arena)
	var bloated := spawn(arena, BLOATED, Vector3(-3.5, 0.0, 1.0), 1.0)
	var marked := spawn(arena, WALKER, Vector3(3.5, 0.0, 0.0), 1.0)
	var tank := spawn(arena, TANK, Vector3(4.5, 0.0, 1.0), 60.0)
	await step(2)
	bloated.call("take_attributed_hit", LETHAL_HIT, DamageSource.PROJECTILE)
	var reached := await step_until(_one_active_puddle.bind(arena), 90)
	check(reached, "%s combined: the real puddle is ACTIVE" % tag)
	for payload: AttackPayload in payloads:
		arena.combat.on_projectile_contact(marked, payload)
	var marks: PowderMarks = arena.combat.powder_marks
	var done := marks.explosions_done
	marked.call("take_attributed_hit", LETHAL_HIT, DamageSource.PROJECTILE)
	var resolved := await step_until(func() -> bool: return marks.explosions_done > done, 8)
	check(resolved and marks.blast_visuals().size() == 1, "%s combined: the real blast resolved" % tag)
	check(puddles(arena).size() == 1 and int(puddles(arena)[0].get("phase")) == PHASE_ACTIVE,
		"%s combined: the puddle stays ACTIVE next to the blast" % tag)
	check(is_instance_valid(tank) and not bool(tank.get("is_dead")), "%s combined: the tank survives" % tag)
	free_dead([bloated, marked])
	await frames(2)
	check(on_screen(camera, puddles(arena)[0].global_position) and on_screen(camera, marks.blast_visuals()[0].global_position),
		"%s combined: both effects on camera" % tag)
	await capture(arena, "combined-%s" % tag, size_value, "real puddle (ACTIVE) and real Powder blast in one still")
	check(arena.combat.hazard_requests_ignored == 0, "%s combined: no hazard request was refused" % tag)
