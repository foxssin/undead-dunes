extends SceneTree

# ---------------------------------------------------------------------------
# WEAPON DEATH VISUAL (docs/ARCHITECTURE.md "Weapon-dependent death
# presentation"): ACTUAL renderer captures of the weapon-dependent Walker
# deaths. Real composed arenas, the real camera / render pipeline, real
# director spawns, REAL Player triggers / bullets / scythe swings killing real
# Walkers at legal close range (no distant fake-hit override, no forced death,
# no production copy). Time advances only through production clocks: the tree
# is held PAUSED between stills and step(n) runs exactly n PLAYING physics
# steps (the ReaperPixelVisual handshake). No art, priority, opacity, palette,
# threshold or production value is changed for a capture.
#
# PER WINDOW SIZE (1280x720 and 640x480, WINDOWED, exact PNG size asserted;
# run twice: Forward+ and --rendering-method gl_compatibility) the REQUIRED
# stills (14 per size, 28 per renderer):
#   before_<size>               a live Walker; no weapon death piece exists
#   pistol-burst_<size>         a real pistol kill: directed burst + recoil body
#   pistol-collapse_<size>      the collapsed heap + the ground pool
#   shotgun-burst_<size>        a real shotgun kill: wide burst + bursting body
#   shotgun-fragments_<size>    >= 3 detached fragments in flight / landing
#   scythe-slash_<size>         a real scythe kill: slash line + split halves
#   scythe-split_<size>         the upper half falling away from the lower
#   settled-fade_<size>         settled pieces in their dithered FADE window
#   pause-a_<size> / pause-b_<size>  the REAL pause menu over a live death,
#                               30 frames apart: nothing moved
#   clear_<size>                the run's clear entry (travel / result / secured
#                               use it): every piece gone
#   overlap-near-player_<size>  a heap right behind the player
#   overflow_<size>             40 real scythe deaths in ONE frame: 32 records
#   fallback-runner_<size>      an out-of-scope Runner killed by a real pistol
#                               shot keeps its ORIGINAL squash, no piece
# plus the A/B companions "<still>-hidden" (only the weapon death view hidden)
# and "<still>-subject-hidden" (only the named body's own visual hidden).
#
# PIXEL PROOFS (rendered frames; logical -> PNG through root's stretch
# transform, asserted per PNG)
#   read-back   every drawn instance of the ONE weapon death view is READ BACK
#               from its MultiMesh buffer and decoded to its atlas cell (kind /
#               variant / frame; an undecodable instance fails). Every opaque
#               texel that is on screen, not behind a drawn enemy capsule or
#               the player's billboard, and not behind ANOTHER drawn weapon
#               death texel (exact self-occlusion along the camera ray) is
#               sampled at its projected native pixel and must show its own
#               palette colour (>= 70 % within 0.09; >= MIN_SAMPLED samples).
#               Required kinds per pose are asserted from the decoded cells.
#   A/B         the same still with ONLY the weapon death view hidden: at the
#               matched sample positions >= 75 % of the pixels change by more
#               than DIFF_EPSILON (identical draws are bit-identical), so the
#               proved pixels are produced by the effect (absence control).
#   subject     before / fallback: hiding ONLY the body's own visual changes
#               >= 3 of 5 samples on its projected capsule axis (the ORIGINAL
#               body is what is drawn there).
#   pause       pause-a and pause-b are identical at every read-back position
#               (DIFF_EPSILON), and the effect is still drawn under the menu's
#               dim (A/B with the view hidden under the same menu).
#   clear       no instance is drawn and <= 10 % of the pre-clear texel
#               positions still show their texel colour.
#   overlap     some heap texels are really BEHIND the player's billboard
#               (natural depth, no priority change), and the player's OPAQUE
#               sprite texels are identical with and without the effect
#               (>= 95 %): the death never conceals the player. The texels
#               come from the CURRENT SpriteFrames frame, read from its
#               decompressed atlas (_frame_image), >= 20 required.
#
#   REAL RENDERER REQUIRED (headless: the suite FAILS with an explicit
#   "UNSUPPORTED" line rather than passing).
#   <godot_console.exe> --path . --audio-driver Dummy --fixed-fps 60 --max-fps 60 \
#       --script res://tests/visual/weapon_death_visual.gd -- --out=<absolute folder OUTSIDE the project>
#   (again with --rendering-method gl_compatibility and another --out)
# Prints "SECTION", "CAPTURE", "info:" and
# "WEAPON DEATH VISUAL captures=N checks=N failures=M sections=K/7"; every
# section minimum is its full count over BOTH window sizes with a renderer
# (counted from the code). manifest.json lists every PNG.
# All four persistence leases; settings / profile files compared by SHA-256.
# ---------------------------------------------------------------------------

const Paths := preload("res://tests/support/test_paths.gd")
const DamageSource := preload("res://scripts/combat/damage_source.gd")
const Profiles := preload("res://scripts/presentation/weapon_death_profiles.gd")
const Art := preload("res://scripts/presentation/weapon_death_art.gd")
const ARENA_SCENE := "res://scenes/run/arena.tscn"
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const WALKER := "res://data/enemies/walker.tres"
const RUNNER := "res://data/enemies/runner.tres"
const OUTPUT := "weapon_death_visual"
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
const GUNSLINGER := 0
const REAPER := 1
const SCATTERGUNNER := 2
const FLOW_PAUSED := 1
const COLOR_TOLERANCE := 0.09
const DIFF_EPSILON := 0.02
const MIN_SAMPLED := 12
const ENEMY_SCREEN_HEIGHT := 2.2
const ENEMY_SCREEN_HALF_WIDTH := 0.6

var checks := 0
var failures := 0
var captures := 0
var section := ""
var section_counts := {}
# Full counts over BOTH window sizes with a real renderer (see the header).
var section_minimums := {"pistol": 44, "shotgun": 26, "scythe": 28, "lifecycle": 42, "overlap": 18, "overflow": 16,
	"fallback": 16}
var manifest: Array = []
var gi: Node
var gl: Node
var ga: Node
var gp: Node
var session: Node
var _cells := {}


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
	_build_cell_map()
	print("info: renderer method=%s adapter=%s display=%s physics_ticks=%d" % [RenderingServer.get_current_rendering_method(),
		RenderingServer.get_video_adapter_name(), DisplayServer.get_name(), Engine.physics_ticks_per_second])
	if not rendering():
		print("WEAPON DEATH VISUAL UNSUPPORTED MODE headless: no stills, no read-backs (real renderer required)")
	for size_value: Vector2i in [Vector2i(1280, 720), Vector2i(640, 480)]:
		var tag := "%dx%d" % [size_value.x, size_value.y]
		begin("pistol")
		var settled := await set_window(size_value)
		if not settled:
			print("info: %s window did not settle; captures assert their size" % tag)
		await _pistol(size_value, tag)
		begin("shotgun")
		await _shotgun(size_value, tag)
		begin("scythe")
		await _scythe(size_value, tag)
		begin("lifecycle")
		await _lifecycle(size_value, tag)
		begin("overlap")
		await _overlap(size_value, tag)
		begin("overflow")
		await _overflow(size_value, tag)
		begin("fallback")
		await _fallback(size_value, tag)
	_write_manifest()
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(6)
	session.selected_character = saved_character
	session.selected_map_id = &"desert_dunes"
	gp.end_debug_lease()
	ga.debug_persistence_leases = maxi(0, int(ga.debug_persistence_leases) - 1)
	gl.end_debug_lease()
	gi.end_debug_lease()
	ga.stop_all_sfx()
	ga.stop_music(0.0)
	await create_timer(0.3, true, false, true).timeout
	section = "teardown"
	check(_file_stamps() == stamps, "the real input/locale/audio/progress files are byte-identical (SHA-256)")
	if not rendering():
		failures += 1
		print("FAIL: UNSUPPORTED headless run (no stills, no read-backs); rerun with a real renderer")
	var complete := 0
	for section_name: String in section_minimums:
		var count := int(section_counts.get(section_name, 0))
		print("SECTION %s checks=%d" % [section_name, count])
		if count < int(section_minimums[section_name]):
			failures += 1
			print("FAIL: SECTION INCOMPLETE %s (%d < %d)" % [section_name, count, int(section_minimums[section_name])])
		else:
			complete += 1
	print("WEAPON DEATH VISUAL captures=%d checks=%d failures=%d sections=%d/%d" % [captures, checks, failures, complete,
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


func _build_cell_map() -> void:
	# Atlas rect position -> [kind, variant, frame] for every cell (FADE incl.).
	_cells.clear()
	for kind in range(Art.Kind.STREAK + 1):
		for base in range(Art.variant_count(kind)):
			for variant: int in [base, base | Art.FADE]:
				for frame in range(Art.frame_count(kind)):
					var entry := Art.cell(kind, variant, frame)
					if entry.size() == 3:
						_cells[(entry[0] as Rect2i).position] = [kind, variant, frame]


# ---------------------------------------------------------------- helpers --

func release_inputs() -> void:
	for action: StringName in [&"shoot", &"dash", &"move_left", &"move_right", &"move_forward", &"move_back"]:
		Input.action_release(action)


func new_arena(character_index: int, seed_value: int) -> Node:
	release_inputs()
	gp.end_debug_lease()
	gp.begin_debug_lease()
	paused = false
	session.selected_character = character_index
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


func fx_of(arena: Node) -> Node3D:
	return arena.combat.weapon_death_fx as Node3D


func live(arena: Node) -> int:
	return int(fx_of(arena).call(&"live_count"))


func view_of(arena: Node) -> MultiMeshInstance3D:
	return fx_of(arena).call(&"view_node") as MultiMeshInstance3D


func step(count: int) -> void:
	# Exactly `count` PLAYING iterations, then the tree is held again.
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


func spawn(arena: Node, path: String, offset: Vector3, health_multiplier: float = 1.0) -> Node3D:
	var hero: Node3D = arena.player
	var enemy: Node3D = arena.director.spawn_definition(load(path), {"health_multiplier": health_multiplier, "xp_reward": 0,
		"provenance": DamageSource.PROVENANCE_REGULAR}, hero.global_position + offset)
	if enemy != null:
		enemy.set("movement_speed", 0.0)
		enemy.set("player", null)
	return enemy


func alive(enemy: Variant) -> bool:
	return is_instance_valid(enemy) and not bool((enemy as Object).get("is_dead"))


func aim(arena: Node, enemy: Node3D) -> Vector3:
	var offset: Vector3 = enemy.global_position - (arena.player as Node3D).global_position
	offset.y = 0.0
	return offset.normalized()


func attack(arena: Node, direction: Vector3) -> void:
	arena.player.shot_cooldown = 0.0
	arena.player._perform_attack(direction)


func kill_by_shot(arena: Node, enemy: Node3D) -> bool:
	attack(arena, aim(arena, enemy))
	return await step_until(func() -> bool: return not alive(enemy), 60)


func first_age(arena: Node) -> float:
	var list: Array = fx_of(arena).call(&"records")
	return float(list[list.size() - 1]["age"]) if not list.is_empty() else -1.0


func camera_of(_arena: Node) -> Camera3D:
	return root.get_viewport().get_camera_3d()


func on_screen(camera: Camera3D, point: Vector3) -> bool:
	return camera != null and not camera.is_position_behind(point) \
		and root.get_visible_rect().has_point(camera.unproject_position(point))


func logical_to_image() -> Transform2D:
	# Camera3D.unproject_position works in the root viewport's LOGICAL space
	# (canvas_items stretch, aspect expand); the captured image is PHYSICAL.
	return root.get_stretch_transform()


func pixel_at(image: Image, camera: Camera3D, point: Vector3) -> Color:
	var physical := logical_to_image() * camera.unproject_position(point)
	var x := clampi(floori(physical.x), 0, image.get_width() - 1)
	var y := clampi(floori(physical.y), 0, image.get_height() - 1)
	return image.get_pixel(x, y)


func close_color(a: Color, b: Color, tolerance: float) -> bool:
	return absf(a.r - b.r) <= tolerance and absf(a.g - b.g) <= tolerance and absf(a.b - b.b) <= tolerance


func capture(arena: Node, file_name: String, expected: Vector2i, note: String, kind: String = "actual-layout") -> Image:
	# The tree is held; the renderer syncs, the next drawn frame is grabbed.
	var fx := fx_of(arena)
	fx.call(&"refresh")
	await frames(3)
	print("CAPTURE ", file_name)
	var entry := {"file": file_name + ".png", "size": "%dx%d" % [expected.x, expected.y], "kind": kind,
		"renderer": RenderingServer.get_current_rendering_method(), "note": note,
		"fx": (fx.call(&"snapshot") as Dictionary).duplicate(true), "records": (fx.call(&"records") as Array).size(),
		"staging": "immune player, spawning off, pinned real Walkers, real Player triggers / swings at close range"}
	manifest.append(entry)
	if not rendering():
		return null
	if window_size() != expected or root.size != expected or DisplayServer.window_get_mode() != DisplayServer.WINDOW_MODE_WINDOWED:
		await set_window(expected)
	var valid_path := Paths.output_file(OUTPUT, file_name + ".png")
	if FileAccess.file_exists(valid_path):
		DirAccess.remove_absolute(valid_path)
	await RenderingServer.frame_post_draw
	var image := root.get_texture().get_image()
	check(image != null and image.get_size() == expected, "%s: the capture is really %dx%d" % [file_name, expected.x, expected.y])
	if image == null:
		return null
	if image.get_size() != expected:
		image.save_png(Paths.output_file(OUTPUT, "%s.INVALID-%dx%d.png" % [file_name, image.get_width(), image.get_height()]))
		return null
	image.save_png(valid_path)
	captures += 1
	var logical := root.get_visible_rect()
	var mapped := Rect2(logical_to_image() * logical.position, Vector2.ZERO).expand(logical_to_image() * logical.end)
	var mapping_ok := mapped.position.distance_to(Vector2.ZERO) <= 1.0 and mapped.end.distance_to(Vector2(expected)) <= 1.0
	entry["logical_rect"] = str(logical)
	entry["mapped_rect"] = str(mapped)
	check(mapping_ok, "%s: the logical viewport %s maps onto the %dx%d PNG (%s)" % [file_name, str(logical), expected.x,
		expected.y, str(mapped)])
	return image if mapping_ok else null


# ------------------------------------------------------------ occlusion --

func _ray_hits_capsule(mesh_node: MeshInstance3D, world: Vector3, toward_camera: Vector3) -> bool:
	var capsule := mesh_node.mesh as CapsuleMesh
	var to_local := mesh_node.global_transform.affine_inverse()
	var origin := to_local * world
	var direction := (to_local.basis * toward_camera).normalized()
	var half := maxf(capsule.height * 0.5 - capsule.radius, 0.0)
	var points := Geometry3D.get_closest_points_between_segments(origin, origin + direction * 200.0,
		Vector3(0.0, -half, 0.0), Vector3(0.0, half, 0.0))
	return points.size() == 2 and points[0].distance_to(points[1]) <= capsule.radius


var _rig_image: Image
var _rig_frame := -1
var _rig_id := 0


func _rig_body(hero: Node) -> Sprite3D:
	var binding = hero.get("visual_binding")
	if binding == null or binding.model == null:
		return null
	return binding.model.get_node_or_null("Body") as Sprite3D


func _behind_sprite(sprite: SpriteBase3D, world: Vector3, camera: Camera3D) -> bool:
	# A camera-facing billboard hides a texel inside its frame rect that lies
	# behind its plane (conservative: the whole rect counts).
	if sprite.billboard == BaseMaterial3D.BILLBOARD_DISABLED:
		return false
	var texture := _sprite_texture(sprite)
	if texture == null:
		return false
	var facing := camera.global_basis.orthonormalized()
	var scale_value := sprite.global_basis.get_scale()
	var half_size := texture.get_size() * sprite.pixel_size * 0.5 * Vector2(absf(scale_value.x), absf(scale_value.y))
	var center := sprite.global_position + (facing.x * sprite.offset.x + facing.y * sprite.offset.y) * sprite.pixel_size
	var relative := world - center
	if texture is ViewportTexture:
		# The rig viewport has wide transparent margins for the weapon.
		# Count only opaque texels in the current rendered pose as cover.
		if relative.dot(facing.z) >= 0.0:
			return false
		if _rig_frame != Engine.get_frames_drawn() or _rig_id != texture.get_instance_id():
			_rig_image = _frame_image(texture)
			_rig_frame = Engine.get_frames_drawn()
			_rig_id = texture.get_instance_id()
		if _rig_image == null:
			return false
		var point := Vector2(relative.dot(facing.x), -relative.dot(facing.y))
		var pixel := Vector2i(((point / half_size + Vector2.ONE) * texture.get_size() * 0.5).floor())
		return Rect2i(Vector2i.ZERO, _rig_image.get_size()).has_point(pixel) and _rig_image.get_pixelv(pixel).a >= 0.99
	return absf(relative.dot(facing.x)) <= half_size.x and absf(relative.dot(facing.y)) <= half_size.y \
		and relative.dot(facing.z) < 0.0


func _sprite_texture(sprite: SpriteBase3D) -> Texture2D:
	if sprite is AnimatedSprite3D:
		var animated := sprite as AnimatedSprite3D
		if animated.sprite_frames != null:
			return animated.sprite_frames.get_frame_texture(animated.animation, animated.frame)
	elif sprite is Sprite3D:
		return (sprite as Sprite3D).texture
	return null


func _frame_image(texture: Texture2D) -> Image:
	# Decompressed frame read-back: a faithful, READ-ONLY CPU copy of the frame texture exactly as
	# a sprite lays it out (texture.get_size(), margin included), always
	# uncompressed RGBA8. AtlasTexture.get_image() cannot be used on a
	# compressed atlas: it blits the region out of the still-compressed atlas
	# image (engine error, empty image) before any decompress could help. So
	# the UNDERLYING atlas image is copied and decompressed first, then the
	# frame's region is extracted (the engine's own region rules: a zero size
	# means the whole atlas, clipped to the atlas) and placed at the margin
	# offset. Nothing of the texture resource, its import or the art changes.
	if texture == null:
		return null
	if texture is AtlasTexture:
		var atlas_texture := texture as AtlasTexture
		var source := _frame_image(atlas_texture.atlas)
		if source == null or source.is_empty():
			return null
		var region := atlas_texture.region
		if region.size.x == 0.0:
			region.size.x = float(source.get_width())
		if region.size.y == 0.0:
			region.size.y = float(source.get_height())
		var wanted := Rect2i(region)
		var clipped := wanted.intersection(Rect2i(Vector2i.ZERO, source.get_size()))
		var frame_size := Vector2i(texture.get_size())
		if clipped.size.x < 1 or clipped.size.y < 1 or frame_size.x < 1 or frame_size.y < 1:
			return null
		var frame := Image.create_empty(frame_size.x, frame_size.y, false, Image.FORMAT_RGBA8)
		frame.blit_rect(source, clipped, Vector2i(atlas_texture.margin.position) + clipped.position - wanted.position)
		return frame
	var whole := texture.get_image()
	if whole == null or whole.is_empty():
		return null
	# A private copy: decompressing / converting never touches a shared image.
	var image := whole.duplicate() as Image
	if image.is_compressed() and image.decompress() != OK:
		return null
	if image.get_format() != Image.FORMAT_RGBA8:
		image.convert(Image.FORMAT_RGBA8)
	return image


func _covered_by(camera: Camera3D, node: Node3D, height: float, half_width: float, point: Vector3) -> bool:
	var per_metre := float(root.get_visible_rect().size.y) / maxf(camera.size, 0.001)
	var screen := camera.unproject_position(point)
	var feet := camera.unproject_position(node.global_position)
	var head := camera.unproject_position(node.global_position + Vector3.UP * height)
	return Geometry2D.get_closest_point_to_segment(screen, feet, head).distance_to(screen) <= half_width * per_metre


func occluded(arena: Node, camera: Camera3D, world: Vector3) -> bool:
	# A texel really BEHIND a drawn body: an enemy's visible capsule (current
	# transform) or the player's visible billboard / capsule.
	var toward_camera := camera.global_basis.z.normalized()
	for enemy: Node in arena.enemies.get_children():
		if not is_instance_valid(enemy) or not (enemy is Node3D) or not (enemy as Node3D).is_visible_in_tree():
			continue
		var visual := enemy.get("visual_root") as MeshInstance3D
		if visual != null and visual.mesh is CapsuleMesh:
			if visual.is_visible_in_tree() and _ray_hits_capsule(visual, world, toward_camera):
				return true
		elif _covered_by(camera, enemy as Node3D, ENEMY_SCREEN_HEIGHT, ENEMY_SCREEN_HALF_WIDTH, world):
			return true
	var hero: Node3D = arena.player
	var rig := _rig_body(hero)
	if rig != null and rig.is_visible_in_tree() and _behind_sprite(rig, world, camera):
		return true
	for child: Node in hero.get_children():
		if child is SpriteBase3D and (child as SpriteBase3D).is_visible_in_tree() \
				and _behind_sprite(child as SpriteBase3D, world, camera):
			return true
		if child is MeshInstance3D and (child as MeshInstance3D).is_visible_in_tree() \
				and (child as MeshInstance3D).mesh is CapsuleMesh and _ray_hits_capsule(child as MeshInstance3D, world, toward_camera):
			return true
	return false


# -------------------------------------------------------------- read-back --

func readback(arena: Node) -> Array:
	# Every drawn instance: {placed, key [kind, variant, frame] or [], image}.
	var view := view_of(arena)
	var multimesh := view.multimesh
	var atlas := Art.atlas_image()
	var atlas_size := Vector2(atlas.get_width(), atlas.get_height())
	var result: Array = []
	for index in range(multimesh.visible_instance_count):
		var data := multimesh.get_instance_custom_data(index)
		var origin := Vector2i(roundi(data.r * atlas_size.x), roundi(data.g * atlas_size.y))
		var cell_size := Vector2i(roundi(data.b * atlas_size.x), roundi(data.a * atlas_size.y))
		var key: Array = _cells.get(origin, [])
		result.append({"placed": view.global_transform * multimesh.get_instance_transform(index), "key": key,
			"image": atlas.get_region(Rect2i(origin, cell_size)) if not key.is_empty() else null})
	return result


func _texel_world(instance: Dictionary, x: int, y: int) -> Vector3:
	var image := instance["image"] as Image
	var placed: Transform3D = instance["placed"]
	var local := Vector3((float(x) + 0.5) / float(image.get_width()) - 0.5, 0.5 - (float(y) + 0.5) / float(image.get_height()), 0.0)
	return placed * local


func _behind_fx(camera: Camera3D, world: Vector3, instances: Array, own: int) -> bool:
	# Exact SELF-occlusion: an opaque texel of ANOTHER drawn instance on the
	# camera ray through `world`, closer to the camera.
	var back := camera.global_basis.z.normalized()
	for index in range(instances.size()):
		if index == own:
			continue
		var other: Dictionary = instances[index]
		var image := other["image"] as Image
		if image == null:
			continue
		var placed: Transform3D = other["placed"]
		var normal := placed.basis.z
		var denominator := normal.dot(back)
		if absf(denominator) < 0.000001:
			continue
		var distance := normal.dot(placed.origin - world) / denominator
		if distance <= 0.0001:
			continue
		var local := placed.affine_inverse() * (world + back * distance)
		if absf(local.x) > 0.5 or absf(local.y) > 0.5:
			continue
		var tx := clampi(floori((local.x + 0.5) * float(image.get_width())), 0, image.get_width() - 1)
		var ty := clampi(floori((0.5 - local.y) * float(image.get_height())), 0, image.get_height() - 1)
		if image.get_pixel(tx, ty).a > 0.5:
			return true
	return false


func fx_proof(arena: Node, image: Image, label: String, want: String, required: Callable) -> Dictionary:
	# See PIXEL PROOFS (read-back). Returns the matched samples for the A/B.
	var camera := camera_of(arena)
	var instances := readback(arena)
	var undecoded := 0
	var sampled := 0
	var matched := 0
	var hidden_body := 0
	var hidden_self := 0
	var samples: Array = []
	for index in range(instances.size()):
		var instance: Dictionary = instances[index]
		if (instance["key"] as Array).is_empty():
			undecoded += 1
			continue
		var cell := instance["image"] as Image
		for y in range(cell.get_height()):
			for x in range(cell.get_width()):
				var texel := cell.get_pixel(x, y)
				if texel.a < 0.5:
					continue
				var world := _texel_world(instance, x, y)
				if camera == null or not on_screen(camera, world):
					continue
				if occluded(arena, camera, world):
					hidden_body += 1
					continue
				if _behind_fx(camera, world, instances, index):
					hidden_self += 1
					continue
				if image == null:
					continue
				sampled += 1
				if close_color(pixel_at(image, camera, world), texel, COLOR_TOLERANCE):
					matched += 1
					samples.append([world, texel])
	var kinds_ok := bool(required.call(instances))
	print("info: %s read-back instances=%d undecoded=%d sampled=%d matched=%d behind_body=%d behind_self=%d" % [label,
		instances.size(), undecoded, sampled, matched, hidden_body, hidden_self])
	if not rendering() or image == null:
		check(not rendering(), "%s: a rendered frame exists for the read-back proof" % label)
	else:
		check(undecoded == 0 and kinds_ok and sampled >= MIN_SAMPLED and float(matched) >= 0.7 * float(sampled),
			"%s: PIXEL PROOF %s; %d/%d uncovered texels show their own colour" % [label, want, matched, sampled])
	return {"samples": samples, "sampled": sampled, "matched": matched, "hidden_body": hidden_body, "instances": instances}


func count_kind(instances: Array, kind: int, frame: int = -1, fade_only: bool = false) -> int:
	var total := 0
	for instance: Dictionary in instances:
		var key: Array = instance["key"]
		if key.is_empty() or int(key[0]) != kind:
			continue
		if frame >= 0 and int(key[2]) != frame:
			continue
		if fade_only and (int(key[1]) & Art.FADE) == 0:
			continue
		total += 1
	return total


func ab_hidden(arena: Node, base_name: String, expected: Vector2i, shown: Image, proof: Dictionary) -> Image:
	# See PIXEL PROOFS (A/B): ONLY the weapon death view is hidden.
	var view := view_of(arena)
	view.visible = false
	var hidden := await capture(arena, base_name + "-hidden", expected, "A/B: only the weapon death view hidden", "ab-hidden")
	view.visible = true
	fx_of(arena).call(&"refresh")
	var samples: Array = proof["samples"]
	var changed := 0
	var camera := camera_of(arena)
	if hidden != null and shown != null and camera != null:
		for sample: Array in samples:
			if not close_color(pixel_at(shown, camera, sample[0]), pixel_at(hidden, camera, sample[0]), DIFF_EPSILON):
				changed += 1
	if not rendering() or hidden == null or shown == null:
		check(not rendering(), "%s: both A/B frames exist" % base_name)
	else:
		check(samples.size() >= 6 and float(changed) >= 0.75 * float(samples.size()),
			"%s: A/B hiding only the effect changes %d/%d proved pixels" % [base_name, changed, samples.size()])
	await frames(2)
	return hidden


func subject_hidden(arena: Node, base_name: String, expected: Vector2i, shown: Image, body: Node3D) -> void:
	# See PIXEL PROOFS (subject): ONLY the body's own visual is hidden.
	var visual: Node3D = body.get("visual_root") if is_instance_valid(body) else null
	var camera := camera_of(arena)
	var points: Array[Vector3] = []
	if is_instance_valid(body):
		for index in range(5):
			points.append(body.global_position + Vector3.UP * (0.45 + 0.225 * float(index)))
	if visual != null:
		visual.visible = false
	var hidden := await capture(arena, base_name + "-subject-hidden", expected, "A/B: only the body's own visual hidden",
		"subject-hidden")
	if visual != null:
		visual.visible = true
	var changed := 0
	if hidden != null and shown != null and camera != null:
		for point in points:
			if on_screen(camera, point) and not close_color(pixel_at(shown, camera, point), pixel_at(hidden, camera, point),
					DIFF_EPSILON):
				changed += 1
	if not rendering() or hidden == null or shown == null:
		check(not rendering(), "%s: both subject frames exist" % base_name)
	else:
		check(visual != null and changed >= 3, "%s: the body itself is drawn there (%d/5 samples change when ONLY it is hidden)"
			% [base_name, changed])
	await frames(2)


# ----------------------------------------------------------------- poses --

func _pistol(size_value: Vector2i, tag: String) -> void:
	var arena: Node = await new_arena(GUNSLINGER, 6101)
	var walker := spawn(arena, WALKER, Vector3(3.5, 0.0, 1.5))
	await step(2)
	check(alive(walker) and live(arena) == 0, "%s before: a live Walker and no weapon death record" % tag)
	var before := await capture(arena, "before_%s" % tag, size_value, "a live Walker before the kill")
	await subject_hidden(arena, "before_%s" % tag, size_value, before, walker)
	check(view_of(arena).multimesh.visible_instance_count == 0, "%s before: absence: no weapon death instance is drawn" % tag)
	var died := await kill_by_shot(arena, walker)
	check(died and int(walker.get("weapon_death_profile")) == Profiles.PISTOL and live(arena) == 1,
		"%s: a REAL pistol bullet killed the Walker (PISTOL)" % tag)
	check(first_age(arena) >= 0.0 and first_age(arena) <= 2.0 / 60.0 + 0.0001, "%s: captured in the burst (age %.3f s)" % [tag,
		first_age(arena)])
	var burst := await capture(arena, "pistol-burst_%s" % tag, size_value, "pistol: directed burst + recoiling body")
	var proof := fx_proof(arena, burst, "pistol-burst_%s" % tag, "burst + body", func(list: Array) -> bool:
		return count_kind(list, Art.Kind.BURST_SMALL) == 1 and count_kind(list, Art.Kind.BODY) == 1)
	await ab_hidden(arena, "pistol-burst_%s" % tag, size_value, burst, proof)
	await step(18)
	check(first_age(arena) >= 0.26 and live(arena) == 1, "%s: the collapse reached the heap stage (age %.3f s)" % [tag,
		first_age(arena)])
	var heap := await capture(arena, "pistol-collapse_%s" % tag, size_value, "pistol: collapsed heap + ground pool")
	var heap_proof := fx_proof(arena, heap, "pistol-collapse_%s" % tag, "heap + pool", func(list: Array) -> bool:
		return count_kind(list, Art.Kind.BODY, 3) == 1 and count_kind(list, Art.Kind.POOL) == 1)
	await ab_hidden(arena, "pistol-collapse_%s" % tag, size_value, heap, heap_proof)


func _shotgun(size_value: Vector2i, tag: String) -> void:
	var arena: Node = await new_arena(SCATTERGUNNER, 6202)
	var walker := spawn(arena, WALKER, Vector3(1.6, 0.0, 0.6))
	await step(2)
	var died := await kill_by_shot(arena, walker)
	check(died and int(walker.get("weapon_death_profile")) == Profiles.SHOTGUN and live(arena) == 1,
		"%s: a REAL shotgun trigger killed the Walker (SHOTGUN)" % tag)
	var burst := await capture(arena, "shotgun-burst_%s" % tag, size_value, "shotgun: wide burst + bursting silhouette")
	var proof := fx_proof(arena, burst, "shotgun-burst_%s" % tag, "wide burst + stump", func(list: Array) -> bool:
		return count_kind(list, Art.Kind.BURST_WIDE) >= 1 and count_kind(list, Art.Kind.STUMP) == 1)
	await ab_hidden(arena, "shotgun-burst_%s" % tag, size_value, burst, proof)
	await step(14)
	var pieces := await capture(arena, "shotgun-fragments_%s" % tag, size_value, "shotgun: detached fragments flying / landing")
	var piece_proof := fx_proof(arena, pieces, "shotgun-fragments_%s" % tag, "3..5 fragments", func(list: Array) -> bool:
		return count_kind(list, Art.Kind.FRAGMENT) >= 3 and count_kind(list, Art.Kind.FRAGMENT) <= 5)
	await ab_hidden(arena, "shotgun-fragments_%s" % tag, size_value, pieces, piece_proof)


func _scythe(size_value: Vector2i, tag: String) -> void:
	var arena: Node = await new_arena(REAPER, 6303)
	var walker := spawn(arena, WALKER, Vector3(2.0, 0.0, 0.8))
	await step(2)
	attack(arena, aim(arena, walker))
	check(not alive(walker) and int(walker.get("weapon_death_profile")) == Profiles.SCYTHE and live(arena) == 1,
		"%s: a REAL scythe swing killed the Walker (SCYTHE)" % tag)
	var slash := await capture(arena, "scythe-slash_%s" % tag, size_value, "scythe: slash line + blood arc + split halves")
	var proof := fx_proof(arena, slash, "scythe-slash_%s" % tag, "slash + both halves", func(list: Array) -> bool:
		return count_kind(list, Art.Kind.SLASH) == 1 and count_kind(list, Art.Kind.TOP_HALF) == 1 and count_kind(list, Art.Kind.BOTTOM_HALF) == 1)
	await ab_hidden(arena, "scythe-slash_%s" % tag, size_value, slash, proof)
	await step(20)
	var camera := camera_of(arena)
	var top := Vector3.INF
	var bottom := Vector3.INF
	for instance: Dictionary in readback(arena):
		var key: Array = instance["key"]
		if not key.is_empty() and int(key[0]) == Art.Kind.TOP_HALF:
			top = (instance["placed"] as Transform3D).origin
		elif not key.is_empty() and int(key[0]) == Art.Kind.BOTTOM_HALF:
			bottom = (instance["placed"] as Transform3D).origin
	var apart := 0.0
	if camera != null and top.is_finite() and bottom.is_finite():
		apart = camera.unproject_position(top).distance_to(camera.unproject_position(bottom))
	check(apart >= 0.3 * float(root.get_visible_rect().size.y) / maxf(camera.size if camera != null else 1.0, 0.001),
		"%s: the upper half has split away from the lower (%.1f logical px)" % [tag, apart])
	var split := await capture(arena, "scythe-split_%s" % tag, size_value, "scythe: the upper half falling away")
	var split_proof := fx_proof(arena, split, "scythe-split_%s" % tag, "both halves", func(list: Array) -> bool:
		return count_kind(list, Art.Kind.TOP_HALF) == 1 and count_kind(list, Art.Kind.BOTTOM_HALF) == 1)
	await ab_hidden(arena, "scythe-split_%s" % tag, size_value, split, split_proof)


func _lifecycle(size_value: Vector2i, tag: String) -> void:
	var arena: Node = await new_arena(GUNSLINGER, 6404)
	var walker := spawn(arena, WALKER, Vector3(3.0, 0.0, -1.0))
	await step(2)
	await kill_by_shot(arena, walker)
	await step_until(func() -> bool: return first_age(arena) >= 0.6, 60)
	check(live(arena) == 1 and Profiles.is_fading(Profiles.PISTOL, first_age(arena)), "%s: the death is in its FADE window" % tag)
	var settled := await capture(arena, "settled-fade_%s" % tag, size_value, "settled pieces fading (dithered)")
	var proof := fx_proof(arena, settled, "settled-fade_%s" % tag, "fading heap + fading pool", func(list: Array) -> bool:
		return count_kind(list, Art.Kind.BODY, 3, true) == 1 and count_kind(list, Art.Kind.POOL, -1, true) == 1)
	await ab_hidden(arena, "settled-fade_%s" % tag, size_value, settled, proof)
	# The REAL pause menu over a live death (staged left of the centred panel).
	await step(20)
	var paused_walker := spawn(arena, WALKER, Vector3(-7.0, 0.0, 0.5))
	await step(2)
	await kill_by_shot(arena, paused_walker)
	await step(6)
	paused = false
	arena.toggle_pause()
	await frames(4)
	check(int(arena.flow_state) == FLOW_PAUSED, "%s: the real pause menu is open" % tag)
	var ages_a: Array = (fx_of(arena).call(&"records") as Array).map(func(entry: Dictionary) -> float: return float(entry["age"]))
	var pause_a := await capture(arena, "pause-a_%s" % tag, size_value, "PAUSED: the death under the real pause menu")
	await frames(30)
	var pause_b := await capture(arena, "pause-b_%s" % tag, size_value, "PAUSED: 30 frames later, nothing moved")
	var ages_b: Array = (fx_of(arena).call(&"records") as Array).map(func(entry: Dictionary) -> float: return float(entry["age"]))
	check(ages_a == ages_b and not ages_a.is_empty(), "%s: the pause froze every age %s" % [tag, str(ages_a)])
	var positions := _positions(arena)
	var camera := camera_of(arena)
	var same := 0
	if pause_a != null and pause_b != null and camera != null:
		for point: Vector3 in positions:
			if close_color(pixel_at(pause_a, camera, point), pixel_at(pause_b, camera, point), DIFF_EPSILON):
				same += 1
	check(not rendering() or (positions.size() >= MIN_SAMPLED and same == positions.size()),
		"%s: pause-a and pause-b are identical at every effect texel (%d/%d)" % [tag, same, positions.size()])
	view_of(arena).visible = false
	var pause_hidden := await capture(arena, "pause-a_%s-hidden" % tag, size_value, "PAUSED A/B: only the effect hidden",
		"ab-hidden")
	view_of(arena).visible = true
	var drawn_under := 0
	if pause_a != null and pause_hidden != null and camera != null:
		for point: Vector3 in positions:
			if not close_color(pixel_at(pause_a, camera, point), pixel_at(pause_hidden, camera, point), DIFF_EPSILON):
				drawn_under += 1
	check(not rendering() or (positions.size() >= MIN_SAMPLED and float(drawn_under) >= 0.75 * float(positions.size())),
		"%s: the frozen effect is still drawn under the menu's dim (%d/%d)" % [tag, drawn_under, positions.size()])
	arena.toggle_pause()
	await frames(4)
	paused = true
	# The run's clear entry (travel entry / area swap / result / secured).
	var gone_positions := _texel_samples(arena)
	arena.combat.clear_attack_presentation()
	check(live(arena) == 0 and view_of(arena).multimesh.visible_instance_count == 0, "%s: clear removed every piece" % tag)
	var cleared := await capture(arena, "clear_%s" % tag, size_value, "after the clear entry: no piece left")
	var still := 0
	if cleared != null and camera != null:
		for sample: Array in gone_positions:
			if close_color(pixel_at(cleared, camera, sample[0]), sample[1], COLOR_TOLERANCE):
				still += 1
	check(not rendering() or (gone_positions.size() >= MIN_SAMPLED and float(still) <= 0.1 * float(gone_positions.size())),
		"%s: absence: %d/%d former texels still show their colour" % [tag, still, gone_positions.size()])


func _positions(arena: Node) -> Array[Vector3]:
	var result: Array[Vector3] = []
	for sample: Array in _texel_samples(arena):
		result.append(sample[0] as Vector3)
	return result


func _texel_samples(arena: Node) -> Array:
	# [world, colour] of every on-screen opaque texel not behind a body or
	# another effect texel (no image needed).
	var camera := camera_of(arena)
	var instances := readback(arena)
	var result: Array = []
	for index in range(instances.size()):
		var instance: Dictionary = instances[index]
		var cell := instance["image"] as Image
		if cell == null or camera == null:
			continue
		for y in range(cell.get_height()):
			for x in range(cell.get_width()):
				var texel := cell.get_pixel(x, y)
				if texel.a < 0.5:
					continue
				var world := _texel_world(instance, x, y)
				if on_screen(camera, world) and not occluded(arena, camera, world) and not _behind_fx(camera, world, instances, index):
					result.append([world, texel])
	return result


func _overlap(size_value: Vector2i, tag: String) -> void:
	var arena: Node = await new_arena(GUNSLINGER, 6505)
	# Right BEHIND the player (north): the heap lands under the player's body
	# on screen while its depth stays behind it (natural staging only).
	var walker := spawn(arena, WALKER, Vector3(0.0, 0.0, -1.0))
	await step(2)
	await kill_by_shot(arena, walker)
	await step_until(func() -> bool: return first_age(arena) >= 0.3, 40)
	var piece := Profiles.Piece.new()
	var camera := camera_of(arena)
	var record: Dictionary = (fx_of(arena).call(&"records") as Array)[0] if live(arena) == 1 else {}
	var heap_ok := not record.is_empty() and camera != null and Profiles.piece(Profiles.PISTOL, 0, float(record["age"]),
		int(record["seed"]), record["direction"], camera.global_basis.x, camera.global_basis.y, piece) and piece.frame == 3
	check(heap_ok, "%s: a real pistol kill right behind the player reached its heap" % tag)
	var shown := await capture(arena, "overlap-near-player_%s" % tag, size_value, "the heap behind the player")
	var proof := fx_proof(arena, shown, "overlap-near-player_%s" % tag, "heap", func(list: Array) -> bool:
		return count_kind(list, Art.Kind.BODY, 3) == 1)
	check(int(proof["hidden_body"]) > 0, "%s: some effect texels are really behind the player's body (%d)" % [tag,
		int(proof["hidden_body"])])
	var hidden := await ab_hidden(arena, "overlap-near-player_%s" % tag, size_value, shown, proof)
	var opaque := 0
	var same := 0
	var sprite: SpriteBase3D = _rig_body(arena.player)
	if sprite == null:
		sprite = arena.player.get("body_sprite") as AnimatedSprite3D
	if sprite != null and shown != null and hidden != null and camera != null:
		# The CURRENT animation frame's own pixels (frame read-back: decompressed from
		# its atlas first, see _frame_image), projected at native coordinates.
		var texture := _sprite_texture(sprite)
		var image := _frame_image(texture)
		print("info: %s player frame %s %s image %s" % [tag, sprite.name,
			texture.get_class() if texture != null else "none", str(image.get_size()) if image != null else "unreadable"])
		if image != null:
			var facing := camera.global_basis.orthonormalized()
			var scale_value := sprite.global_basis.get_scale()
			var center := sprite.global_position + (facing.x * sprite.offset.x + facing.y * sprite.offset.y) * sprite.pixel_size
			for y in range(0, image.get_height(), 2):
				for x in range(0, image.get_width(), 2):
					if image.get_pixel(x, y).a < 0.99:
						continue
					var u := (float(x) + 0.5 - float(image.get_width()) * 0.5) * (-1.0 if sprite.flip_h else 1.0)
					var v := float(image.get_height()) * 0.5 - (float(y) + 0.5)
					var world := center + facing.x * u * sprite.pixel_size * absf(scale_value.x) \
						+ facing.y * v * sprite.pixel_size * absf(scale_value.y)
					if not on_screen(camera, world):
						continue
					opaque += 1
					if close_color(pixel_at(shown, camera, world), pixel_at(hidden, camera, world), DIFF_EPSILON):
						same += 1
	elif shown != null and hidden != null and camera != null:
		# The Gunslinger now uses the capsule. Derive its actual visible
		# silhouette by hiding only that mesh in the effect-free frame.
		var body := arena.player.get("body_mesh") as MeshInstance3D
		var view := view_of(arena)
		if body != null and body.is_visible_in_tree():
			view.visible = false
			body.visible = false
			await frames(3)
			await RenderingServer.frame_post_draw
			var background := root.get_texture().get_image()
			body.visible = true
			view.visible = true
			var center := Vector2i(logical_to_image() * camera.unproject_position(arena.player.global_position + Vector3.UP))
			for y in range(maxi(center.y - 72, 0), mini(center.y + 72, hidden.get_height())):
				for x in range(maxi(center.x - 48, 0), mini(center.x + 48, hidden.get_width())):
					if close_color(hidden.get_pixel(x,y), background.get_pixel(x,y), DIFF_EPSILON):
						continue
					opaque += 1
					if close_color(shown.get_pixel(x,y), hidden.get_pixel(x,y), DIFF_EPSILON):
						same += 1
	check(not rendering() or (opaque >= 20 and float(same) >= 0.95 * float(opaque)),
		"%s: the player's visible body pixels are unchanged by the effect (%d/%d): never concealed" % [tag, same, opaque])


func _overflow(size_value: Vector2i, tag: String) -> void:
	var arena: Node = await new_arena(REAPER, 6606)
	var rings := [[1.4, 9], [2.2, 15], [2.9, 16]]
	for ring: Array in rings:
		for slot in range(int(ring[1])):
			var angle := TAU * float(slot) / float(int(ring[1]))
			spawn(arena, WALKER, Vector3(cos(angle), 0.0, sin(angle)) * float(ring[0]))
	# Four real swings in the SAME frame (no physics step moved a body).
	for quarter in range(4):
		attack(arena, Vector3.RIGHT.rotated(Vector3.UP, float(quarter) * PI * 0.5))
	var fx := fx_of(arena)
	check(int(fx.get("admitted")) == 40 and live(arena) == Profiles.MAX_RECORDS and int(fx.get("evicted")) == 8
		and int(fx.call(&"reserved_pieces")) <= Profiles.MAX_PIECES, "%s: 40 real deaths in one frame: 32 live, 8 oldest evicted" % tag)
	var shown := await capture(arena, "overflow_%s" % tag, size_value, "overflow: 40 scythe deaths, 32 records drawn")
	var proof := fx_proof(arena, shown, "overflow_%s" % tag, "32 split deaths", func(list: Array) -> bool:
		return list.size() <= Profiles.MAX_PIECES and count_kind(list, Art.Kind.TOP_HALF) == Profiles.MAX_RECORDS)
	await ab_hidden(arena, "overflow_%s" % tag, size_value, shown, proof)
	var orders: Array = (fx.call(&"records") as Array).map(func(entry: Dictionary) -> int: return int(entry["order"]))
	check(view_of(arena).multimesh.visible_instance_count <= Profiles.MAX_PIECES and not orders.is_empty()
		and int(orders.min()) == 9 and int(orders.max()) == 40, "%s: exactly the 32 NEWEST deaths stay drawn %s" % [tag, str([orders.min(),
		orders.max()])])


func _fallback(size_value: Vector2i, tag: String) -> void:
	var arena: Node = await new_arena(GUNSLINGER, 6707)
	var runner := spawn(arena, RUNNER, Vector3(3.5, 0.0, 1.0))
	await step(2)
	runner.set("health", 1.0)
	var offers_before := int(fx_of(arena).get("offers"))
	var died := await kill_by_shot(arena, runner)
	check(died and int(runner.get("weapon_death_profile")) == Profiles.NONE and live(arena) == 0
		and int(fx_of(arena).get("offers")) == offers_before, "%s: a real pistol kill of a Runner falls back (no offer)" % tag)
	await step(2)
	var body: Node3D = runner.get("visual_root") if is_instance_valid(runner) else null
	check(body != null and body.visible and body.scale.y < 1.0, "%s: its ORIGINAL squash is playing (scale %s)" % [tag,
		str(body.scale) if body != null else "freed"])
	var shown := await capture(arena, "fallback-runner_%s" % tag, size_value, "out of scope: the Runner's original squash")
	check(view_of(arena).multimesh.visible_instance_count == 0, "%s: no weapon death piece is drawn" % tag)
	await subject_hidden(arena, "fallback-runner_%s" % tag, size_value, shown, runner)
