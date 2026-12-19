extends SceneTree

const PickupRegion := preload("res://tests/support/pickup_region.gd")

# ---------------------------------------------------------------------------
# COIN REWARDS VISUAL: the physical Coin pickups and the boss chest's Coin
# label (docs/ARCHITECTURE.md, "Coin rewards") in a REAL arena with a REAL
# renderer. Run it on Forward+ AND Compatibility (one --out folder each).
#
#
#   readability  1280x720 and 640x480: the three value tiers (20 / 40 / 100,
#                made by genuine kills and exact merges) project at least one
#                CAPTURE pixel per art pixel (the small window) and stay inside
#                the capture image (one viewport -> image mapping, calibrated
#                by a known-inside and a known-outside probe); nearest-filtered, alpha-scissor, unshaded pixel
#                art; an A/B proof (only the Coin root hidden) changes pixels
#                in their projected box and the changed pixels are GOLD
#   batches      exactly one MultiMeshInstance3D per tier plus ONE shadow
#                batch, no Label3D / Area3D / body / light / tween per Coin:
#                20 more Coins add no node; no real-time shadow casting, one
#                pixel shadow blot per ground Coin
#   labels       a boss chest that owes Coins names "100 Coins" on its world
#                label (owed, before opening); the reveal card model names
#                only ACTUALLY credited Coins ("Boss Spoils" / "+100 Coins")
#   collect      a collected Coin leaves every batch (instances and shadows)
#
# Staging (also in manifest.json): untainted Endless arena, spawning off,
# immune player, the tree paused per still (no collection runs), Coin rolls
# positioned with a probe copy of the run's own Coin stream (deterministic).
#
# Run (real renderer required; headless prints UNSUPPORTED and FAILS):
#   <godot_console.exe> --path . --audio-driver Dummy --fixed-fps 60 --max-fps 60 \
#       --script res://tests/visual/coin_rewards_visual.gd -- --out=<absolute folder>
#   (Compatibility: add --rendering-method gl_compatibility; use another folder)
# Prints "SECTION", "CAPTURE", "info:" and
# "COIN REWARDS VISUAL captures=N checks=N failures=M sections=K/4".
# ---------------------------------------------------------------------------

const Paths := preload("res://tests/support/test_paths.gd")
const DamageSource := preload("res://scripts/combat/damage_source.gd")
const CoinArt := preload("res://scripts/coins/coin_art.gd")
const CoinController := preload("res://scripts/coins/coin_drop_controller.gd")
const PresentationModel := preload("res://scripts/rewards/reward_presentation_model.gd")
const OUTPUT := "coin_rewards_visual"
const ARENA_SCENE := "res://scenes/run/arena.tscn"
const WALKER := "res://data/enemies/walker.tres"
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
const SIZES := [Vector2i(1280, 720), Vector2i(640, 480)]
# Per window size (with a real renderer): readability 15 (13 + 2 mapping
# calibration checks of the viewport -> image mapping), batches 8, labels 6, collect 4; both sizes.
# A headless run is short AND fails as UNSUPPORTED.
const SECTION_MINIMUMS := {"readability": 30, "batches": 16, "labels": 12, "collect": 8}
# Tier offsets from the player (never inside the 1.75 m pickup radius).
const TIER_OFFSETS := [Vector3(-3.0, 0.0, 0.5), Vector3(0.0, 0.0, 3.0), Vector3(3.0, 0.0, 0.5)]
const TIER_DROPS := [1, 2, 5]

var checks := 0
var failures := 0
var captures := 0
var section := ""
var section_counts := {}
var manifest: Array[Dictionary] = []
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


func rendering() -> bool:
	return DisplayServer.get_name() != "headless"


func frames(count: int = 3) -> void:
	for index in range(count):
		await process_frame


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


func _file_stamps() -> Dictionary:
	var result := {}
	for path: String in PERSISTED:
		result[path] = FileAccess.get_sha256(path) if FileAccess.file_exists(path) else "missing"
	return result


func _run_suite() -> void:
	gi = root.get_node("GameInput")
	gl = root.get_node("GameLocale")
	ga = root.get_node("GameAudio")
	gp = root.get_node("GameProgress")
	session = root.get_node("RunSession")
	var stamps := _file_stamps()
	var saved_character: int = session.selected_character
	var saved_mode: int = session.selected_mode
	var saved_map: StringName = session.selected_map_id
	var saved_ultimates: Dictionary = (session.selected_ultimates as Dictionary).duplicate()
	gi.begin_debug_lease()
	gl.begin_debug_lease()
	ga.debug_persistence_leases += 1
	gp.begin_debug_lease({"store": MemoryProfileStore.new(ProfileOwner.local_owner())})
	gl.set_locale_now("en")
	var renderer := RenderingServer.get_current_rendering_method()
	print("info: renderer=%s adapter=%s display=%s" % [renderer, RenderingServer.get_video_adapter_name(),
		DisplayServer.get_name()])
	if not rendering():
		print("COIN REWARDS VISUAL UNSUPPORTED MODE headless: no stills (real renderer required)")
	for size_value: Vector2i in SIZES:
		await _scenario(size_value, renderer)
	paused = false
	var neutral := Node.new()
	neutral.name = "VisualTeardown"
	change_scene_to_node(neutral)
	await frames(6)
	session.selected_character = saved_character
	session.selected_mode = saved_mode
	session.selected_map_id = saved_map
	session.selected_ultimates = saved_ultimates
	gp.end_debug_lease()
	gl.end_debug_lease()
	gi.end_debug_lease()
	ga.debug_persistence_leases = maxi(0, int(ga.debug_persistence_leases) - 1)
	ga.stop_all_sfx()
	ga.stop_music(0.0)
	section = "teardown"
	check(_file_stamps() == stamps, "the real input/locale/audio/progress files are byte-identical (SHA-256)")
	var file := FileAccess.open(Paths.output_file(OUTPUT, "manifest.json"), FileAccess.WRITE)
	if file != null:
		file.store_string(JSON.stringify({"suite": "coin_rewards_visual", "renderer": renderer,
			"staging": "untainted Endless arena, spawning off, immune player, tree paused per still, Coin rolls "
				+ "positioned with a probe copy of the run's own Coin stream; tiers made by genuine kills and exact merges",
			"captures": manifest}, "\t"))
		file.close()
	if not rendering():
		failures += 1
		print("FAIL: UNSUPPORTED headless run (no stills); rerun with a real renderer")
	var complete := 0
	for section_name: String in SECTION_MINIMUMS:
		var count := int(section_counts.get(section_name, 0))
		print("SECTION %s checks=%d" % [section_name, count])
		if count < int(SECTION_MINIMUMS[section_name]):
			failures += 1
			print("FAIL: SECTION INCOMPLETE %s (%d < %d)" % [section_name, count, int(SECTION_MINIMUMS[section_name])])
		else:
			complete += 1
	print("COIN REWARDS VISUAL captures=%d checks=%d failures=%d sections=%d/%d" % [captures, checks, failures,
		complete, SECTION_MINIMUMS.size()])
	quit.call_deferred(0 if failures == 0 and complete == SECTION_MINIMUMS.size() else 1)


# ---------------------------------------------------------------- staging --

func new_arena() -> Node:
	paused = false
	session.selected_character = 0
	session.selected_mode = 0
	session.selected_map_id = &"desert_dunes"
	session.set_ultimate(0, &"")
	var scene: Node = (load(ARENA_SCENE) as PackedScene).instantiate()
	scene.set("travel_fade_seconds", 0.0)
	for property in ["loot_seed", "spawn_seed", "area_seed", "boss_seed"]:
		scene.set(property, 7171)
	change_scene_to_node(scene)
	await frames(6)
	scene.director.spawning_enabled = false
	scene.run_state.immunity_remaining = 1.0e6
	scene.combat.clear_transient_actors(null)
	scene.player.set("combat_enabled", false)
	root.gui_release_focus()
	return scene


func force_hit(arena: Node) -> bool:
	# Deterministic: position the run's Coin stream at its next hit.
	# CHANGED CONTRACT (character base stats): the Gunslinger's +10 % relative Luck makes the
	# live roll ONE randf() < 5.5 %; predict with the controller's own
	# roll_hits(rng, luck) (the legacy integer draw at luck 0).
	var rng: RandomNumberGenerator = arena.coins.rng
	var probe := RandomNumberGenerator.new()
	probe.seed = rng.seed
	probe.state = rng.state
	for attempt in range(1000):
		var at: int = probe.state
		if bool(arena.coins.call("roll_hits", probe, float(arena.coins.luck_bonus))):
			rng.state = at
			return true
	return false


func drop_at(arena: Node, offset: Vector3) -> bool:
	# One genuine eligible kill that drops (or merges) a 20-Coin pickup.
	force_hit(arena)
	var before: int = arena.coins.drops_made
	var victim: Node3D = arena.director.spawn_definition(load(WALKER), {"xp_reward": 0},
		arena.player.global_position + offset)
	if victim == null:
		return false
	victim.set_physics_process(false)
	victim.take_attributed_hit(1.0e6, DamageSource.PROJECTILE)
	return int(arena.coins.drops_made) == before + 1


func clear_corpses(arena: Node) -> void:
	# Dying walkers would cover their own pickups in the stills: remove them
	# the way distance cleanup does (a removal, never a death or a reward).
	for enemy in arena.enemies.get_children():
		arena.enemies.remove_child(enemy)
		enemy.queue_free()


func grab(expected: Vector2i) -> Image:
	if not rendering():
		return null
	if window_size() != expected or root.size != expected:
		await set_window(expected)
	await frames(2)
	await RenderingServer.frame_post_draw
	return root.get_texture().get_image()


func capture(file_name: String, expected: Vector2i, note: Dictionary = {}) -> Image:
	print("CAPTURE ", file_name)
	var entry := {"file": file_name + ".png", "size": "%dx%d" % [expected.x, expected.y],
		"renderer": RenderingServer.get_current_rendering_method()}
	for key: Variant in note:
		entry[key] = note[key]
	manifest.append(entry)
	var image := await grab(expected)
	if not rendering():
		return null
	check(image != null and image.get_size() == expected, "%s: the capture is really %dx%d" % [file_name, expected.x, expected.y])
	if image == null or image.get_size() != expected:
		return null
	check(image.save_png(Paths.output_file(OUTPUT, file_name + ".png")) == OK, "%s: PNG written" % file_name)
	captures += 1
	return image


func coin_box(arena: Node, expected: Vector2i) -> Rect2i:
	# The projected box of every drawn Coin of the current area (image pixels).
	var camera := root.get_camera_3d()
	var box := Rect2()
	var first := true
	if camera == null:
		return Rect2i()
	for id: int in arena.coins.model.area_ids(arena.get_area_id()):
		var record: Dictionary = arena.coins.model.get_record(id)
		var tier := CoinArt.tier_of(int(record.coins))
		var size := CoinArt.world_size(tier)
		var center: Vector3 = (record.pos as Vector3) + Vector3(0.0, CoinController.HOVER_HEIGHT + size.y * 0.5, 0.0)
		for corner in [Vector3(size.x, size.y, 0.0), Vector3(-size.x, -size.y, 0.0), Vector3(size.x, -size.y, 0.0),
				Vector3(-size.x, size.y, 0.0)]:
			var point: Vector3 = center + camera.global_transform.basis * (corner as Vector3) * 0.6
			if camera.is_position_behind(point):
				continue
			var screen := viewport_to_image(camera.unproject_position(point), expected)
			box = Rect2(screen, Vector2.ZERO) if first else box.expand(screen)
			first = false
	return Rect2i(box.grow(3.0)).intersection(Rect2i(Vector2i.ZERO, expected))


func image_scale(expected: Vector2i) -> Vector2:
	# Capture-image pixels per viewport unit. Camera3D.unproject_position()
	# answers in the root viewport's coordinate space (root.get_visible_rect()),
	# which is NOT the window/capture size when the content scale differs
	# (e.g. 640x480 window, 1280x960 visible rect -> 0.5). Zero when degenerate,
	# so every mapped point collapses to the origin edge and no density passes.
	var visible := root.get_visible_rect()
	if visible.size.x <= 0.0 or visible.size.y <= 0.0:
		return Vector2.ZERO
	return Vector2(expected) / visible.size


func viewport_to_image(point: Vector2, expected: Vector2i) -> Vector2:
	# The ONE viewport -> capture-image mapping of this suite: used for the
	# on-screen bounds, the pixel density AND the A/B box. No clamping: a point
	# outside the visible rect stays outside the image.
	var scale := image_scale(expected)
	if scale == Vector2.ZERO:
		return Vector2(-1.0, -1.0)
	return (point - root.get_visible_rect().position) * scale


func pixels_per_art_pixel(_arena: Node, record: Dictionary, expected: Vector2i) -> float:
	# The projected HEIGHT of one art pixel in CAPTURE-IMAGE pixels (the spin
	# only narrows the width).
	var camera := root.get_camera_3d()
	if camera == null:
		return 0.0
	var tier := CoinArt.tier_of(int(record.coins))
	var size := CoinArt.world_size(tier)
	var up := camera.global_transform.basis.y.normalized()
	var center: Vector3 = (record.pos as Vector3) + Vector3(0.0, CoinController.HOVER_HEIGHT + size.y * 0.5, 0.0)
	var top := viewport_to_image(camera.unproject_position(center + up * size.y * 0.5), expected)
	var bottom := viewport_to_image(camera.unproject_position(center - up * size.y * 0.5), expected)
	return top.distance_to(bottom) / float(CoinArt.pixel_dimensions(tier).y)


func gold_changed(a: Image, b: Image, box: Rect2i) -> Vector2i:
	# x = changed pixels, y = changed pixels whose SHOWN colour is gold
	# (warm: red and green clearly above blue).
	var result := Vector2i.ZERO
	if a == null or b == null or a.get_size() != b.get_size():
		return result
	for y in range(box.position.y, box.end.y):
		for x in range(box.position.x, box.end.x):
			var ca := a.get_pixel(x, y)
			var cb := b.get_pixel(x, y)
			if absf(ca.r - cb.r) + absf(ca.g - cb.g) + absf(ca.b - cb.b) > 0.06:
				result.x += 1
				if ca.r > 0.5 and ca.g > 0.3 and ca.r > ca.b * 1.6 and ca.g > ca.b * 1.2:
					result.y += 1
	return result


# --------------------------------------------------------------- scenario --

func _scenario(size_value: Vector2i, renderer: String) -> void:
	var tag := "%s-%dx%d" % [renderer, size_value.x, size_value.y]
	section = "readability"
	check(not rendering() or await set_window(size_value), "%s: the window settled (windowed)" % tag)
	var arena: Node = await new_arena()
	paused = true
	var coins: Node = arena.coins
	var made := true
	for tier in range(TIER_OFFSETS.size()):
		for drop in range(int(TIER_DROPS[tier])):
			made = drop_at(arena, TIER_OFFSETS[tier]) and made
	clear_corpses(arena)
	await frames(2)
	paused = true
	check(made and int(coins.live_count()) == 3, "%s: three genuine pickups (20, 40 and 100 by exact merges)" % tag)
	var by_tier := [0, 0, 0]
	for id: int in coins.model.area_ids(arena.get_area_id()):
		by_tier[CoinArt.tier_of(int(coins.model.get_record(id).coins))] += 1
	check(by_tier == [1, 1, 1] and int(coins.tier_instance_count(0)) == 1 and int(coins.tier_instance_count(1)) == 1
		and int(coins.tier_instance_count(2)) == 1, "%s: one instance in each value tier (shape and size read the value)" % tag)
	# Every projection below goes through viewport_to_image(): bounds, density
	# and (later) the A/B box share one viewport -> capture-image mapping.
	var image_rect := Rect2(Vector2.ZERO, Vector2(size_value))
	var visible := root.get_visible_rect()
	var smallest := INF
	var inside := true
	var mapped_points: Array[String] = []
	for id: int in coins.model.area_ids(arena.get_area_id()):
		var record: Dictionary = coins.model.get_record(id)
		smallest = minf(smallest, pixels_per_art_pixel(arena, record, size_value))
		var camera := root.get_camera_3d()
		inside = inside and camera != null
		if camera != null:
			var screen := viewport_to_image(camera.unproject_position(record.pos as Vector3), size_value)
			inside = inside and not camera.is_position_behind(record.pos as Vector3) and image_rect.has_point(screen)
			mapped_points.append(str(screen))
	check(smallest >= 1.0, "%s: every Coin draws at least one capture pixel per art pixel (%.2f)" % [tag, smallest])
	check(inside and mapped_points.size() == 3, "%s: every Coin is on screen (image points %s)" % [tag, str(mapped_points)])
	# Mapping calibration (2 checks per size, real camera, no clamping):
	#   positive: world points that project to the visible-rect centre and to
	#     90% of its extent map INSIDE the image (centre within 1 px of the
	#     image centre; the visible-rect end maps exactly onto the image size).
	#     At a 1280x960 visible rect the 90% point is (1152, 864) raw, i.e.
	#     outside a 640x480 capture unless the mapping is applied.
	#   negative: world points that project 10% beyond the visible rect (left/
	#     top, right, bottom-right) map OUTSIDE the image.
	var calibration_camera := root.get_camera_3d()
	var calibrated_inside := false
	var calibrated_outside := false
	if calibration_camera != null and visible.size.x > 0.0 and visible.size.y > 0.0:
		var depth := maxf(1.0, calibration_camera.global_position.distance_to(arena.player.global_position))
		calibrated_inside = viewport_to_image(visible.end, size_value).distance_to(Vector2(size_value)) <= 0.01
		for viewport_point: Vector2 in [visible.get_center(), visible.position + visible.size * 0.9]:
			var world := calibration_camera.project_position(viewport_point, depth)
			var mapped := viewport_to_image(calibration_camera.unproject_position(world), size_value)
			calibrated_inside = calibrated_inside and not calibration_camera.is_position_behind(world) and image_rect.has_point(mapped)
		var centre_world := calibration_camera.project_position(visible.get_center(), depth)
		calibrated_inside = calibrated_inside and viewport_to_image(calibration_camera.unproject_position(centre_world),
			size_value).distance_to(Vector2(size_value) * 0.5) <= 1.0
		calibrated_outside = true
		for viewport_point: Vector2 in [visible.position - visible.size * 0.1,
				Vector2(visible.end.x + visible.size.x * 0.1, visible.get_center().y), visible.end + visible.size * 0.1]:
			var world := calibration_camera.project_position(viewport_point, depth)
			var mapped := viewport_to_image(calibration_camera.unproject_position(world), size_value)
			calibrated_outside = calibrated_outside and not calibration_camera.is_position_behind(world) \
				and not image_rect.has_point(mapped)
	check(calibrated_inside, "%s: calibration: known inside viewport points map inside the %dx%d image (visible %s)"
		% [tag, size_value.x, size_value.y, str(visible)])
	check(calibrated_outside, "%s: calibration: points beyond the visible rect stay OUTSIDE the image" % tag)
	for tier in range(CoinArt.tier_count()):
		var node: MultiMeshInstance3D = coins.get_tier_node(tier)
		var material := (node.multimesh.mesh as QuadMesh).material as StandardMaterial3D
		check(material != null and material.texture_filter == BaseMaterial3D.TEXTURE_FILTER_NEAREST
			and material.transparency == BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR
			and material.shading_mode == BaseMaterial3D.SHADING_MODE_UNSHADED and PickupRegion.matches(material, CoinArt.texture_for(tier)),
			"%s: tier %d is nearest-filtered, alpha-scissor, unshaded atlas pixel art" % [tag, tier])
	check(CoinArt.opaque_pixels(0) >= 40 and CoinArt.opaque_pixels(2) > CoinArt.opaque_pixels(1)
		and CoinArt.opaque_pixels(1) > CoinArt.opaque_pixels(0), "%s: the silhouettes grow with the value" % tag)
	var shown := await capture("coins-%s" % tag, size_value, {"tiers": [20, 40, 100],
		"coordinates": {"window": str(window_size()), "root_size": str(root.size), "visible_rect": str(visible),
			"image_scale": str(image_scale(size_value)), "coin_ground_image_points": mapped_points,
			"min_capture_pixels_per_art_pixel": smallest}})
	var box := coin_box(arena, size_value)
	if rendering() and shown != null:
		var visuals: Node3D = coins.get_visual_root()
		visuals.visible = false
		var hidden := await grab(size_value)
		visuals.visible = true
		await frames(2)
		var changed := gold_changed(shown, hidden, box)
		check(changed.x >= 30, "%s: hiding ONLY the Coin root changes %d pixels in their projected box %s" % [tag, changed.x, str(box)])
		check(changed.y >= 12, "%s: %d changed pixels read as gold" % [tag, changed.y])
	else:
		check(rendering(), "%s: the A/B proof needs a real renderer" % tag)
		check(rendering(), "%s: the gold proof needs a real renderer" % tag)
	# ------------------------------------------------------------ batches --
	section = "batches"
	var root_node: Node3D = coins.get_visual_root()
	var batch_nodes := root_node.get_child_count()
	var only_multimesh := true
	for child in root_node.get_children():
		only_multimesh = only_multimesh and child is MultiMeshInstance3D and child.get_child_count() == 0
	check(batch_nodes == CoinArt.tier_count() + 1 and only_multimesh, "%s: one MultiMesh per tier + ONE shadow batch" % tag)
	var shadow: MultiMeshInstance3D = coins.get_shadow_node()
	check(int(coins.shadow_count()) == 3 and shadow.multimesh.visible_instance_count == 3,
		"%s: one pixel shadow blot per ground Coin" % tag)
	var casting := shadow.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	for tier in range(CoinArt.tier_count()):
		casting = casting and coins.get_tier_node(tier).cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	check(casting, "%s: no real-time shadow casting (pixel blots only)" % tag)
	var extra := true
	for index in range(20):
		extra = drop_at(arena, Vector3(-6.0 + float(index % 5) * 1.5, 0.0, -4.0 - floorf(float(index) / 5.0) * 1.5)) and extra
	clear_corpses(arena)
	await frames(2)
	paused = true
	check(extra and int(coins.live_count()) == 23 and root_node.get_child_count() == batch_nodes,
		"%s: 20 more Coins add NO node (still %d batches)" % [tag, batch_nodes])
	var per_coin := 0
	for node in coins.find_children("*", "", true, false):
		if node is Label3D or node is Area3D or node is PhysicsBody3D or node is Light3D or node is MeshInstance3D:
			per_coin += 1
	var source := FileAccess.get_file_as_string("res://scripts/coins/coin_drop_controller.gd")
	check(per_coin == 0 and not source.contains("create_tween") and not source.contains("Label3D.new")
		and not source.contains("Area3D.new"), "%s: no Label3D / Area3D / body / light / mesh node or tween per Coin" % tag)
	check(int(coins.visible_count()) == 23 and int(coins.shadow_count()) == 23, "%s: 23 drawn, 23 shadows" % tag)
	await capture("coins-crowd-%s" % tag, size_value, {"coins": 23})
	# ------------------------------------------------------------- labels --
	section = "labels"
	var chests: Node = arena.reward_chests
	var point: Vector3 = arena.player.global_position + Vector3(0.0, 0.0, -3.0)
	var chest_id: int = chests.model.reserve("boss:424242", &"scheduled_boss", arena.get_area_id(), point,
		{"cures": 1, "cure_source": &"boss", "boss_coins": 424242})
	if chest_id > 0 and chests.model.mark_placed(chest_id, point):
		chests._build_node(chest_id, point)
	chests._refresh_presentation()
	var label: Label3D = null
	var chest_node: Node3D = chests.get_chest_node(chest_id)
	if chest_node != null:
		label = chest_node.get_node(^"Hint") as Label3D
	var label_text := ""
	if label != null:
		label_text = String(label.text)
	check(label != null and label.visible and label_text.contains(LocText.tr_format("{coins} Coins", {"coins": 100})),
		"%s: the boss chest label names its owed 100 Coins (%s)" % [tag, label_text.replace("\n", " | ")])
	check(label_text.contains(LocText.translate("Cure")), "%s: and keeps its existing Cure line" % tag)
	await capture("chest-label-%s" % tag, size_value, {"chest": "boss chest owing 100 Coins"})
	var cards := PresentationModel.chest_cards({"boss_coins": 100})
	var none := PresentationModel.chest_cards({"boss_coins": 0, "coins": 0, "points": 0})
	check(cards.size() == 1 and LocText.render([cards[0].title]) == LocText.translate("Boss Spoils")
		and LocText.render(cards[0].lines).contains("+100 Coins"), "%s: the reveal card names the credited +100 Coins" % tag)
	check(none.is_empty(), "%s: nothing credited, no Coin card" % tag)
	# ------------------------------------------------------------ collect --
	section = "collect"
	var before: int = coins.tier_instance_count(0)
	var lone: Dictionary = {}
	for id: int in coins.model.area_ids(arena.get_area_id()):
		var record: Dictionary = coins.model.get_record(id)
		if int(record.coins) == 20:
			lone = record
			break
	var lone_home: Vector3 = lone.get("home", Vector3.ZERO)
	arena.player.global_position = Vector3(lone_home.x + 0.5, arena.player.global_position.y, lone_home.z)
	for step in range(20):
		coins.advance(0.05)
	check(int(coins.tier_instance_count(0)) < before and int(coins.coins_credited) >= 20,
		"%s: a collected Coin leaves its batch (%d -> %d) and was credited" % [tag, before, int(coins.tier_instance_count(0))])
	check(int(coins.shadow_count()) == int(coins.live_count()) - int(coins.model.flying_count()),
		"%s: shadows follow the remaining ground Coins" % tag)
	await capture("coins-after-pickup-%s" % tag, size_value, {"collected": int(coins.coins_credited)})
	paused = false
