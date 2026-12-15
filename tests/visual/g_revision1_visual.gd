extends SceneTree

# ---------------------------------------------------------------------------
# ULTIMATE REFINEMENTS visual proofs (REAL renderer; headless prints UNSUPPORTED and
# fails). The real arena, Player, enemies and the run's ONE UltimatePixelFx
# (staging: tests/support/ultimate_pixel_fixture.gd). For 1280x720 AND
# 640x480, the tree paused for every still:
#   GAMEPLAY  the ordinary frame (world, actors, HUD) -> <name>-play-<size>.png
#   ISOLATED  every arena Node3D / CanvasLayer hidden except the camera and the
#             Ultimate's batched view -> <name>-clear-<size>.png; a reference
#             with the view hidden too gives the subject's REAL changed pixels.
# Proofs:
#   READ-BACK every drawn MultiMesh instance is decoded to its atlas cell
#             (tail-cropped HEAD-mode cells included) and EVERY opaque texel
#             is transformed by the instance's real transform.
#   PIXELS    changed pixels of the isolated frame are cast back onto the
#             effect's own horizontal plane (camera ray / plane) to world space.
#   sun       all 8 aims: every lance / trail texel and every changed pixel
#             is attributed to the REAL live shot / muzzle flash that owns it
#             (slack: one measured pixel footprint): no orphan, nothing behind
#             its own muzzle, nothing of a volley of the LIVE aim behind the
#             player (older volleys keep their own aim; the pixels of theirs
#             behind the live aim are counted and measured); then a YOUNG
#             emission still (a volley that has just left the muzzle)
#   crossfire the impact cluster: broad changed area around the REAL impact,
#             pellet and cluster pixels never beyond 12 m + 6 m on a miss
#   dragon    all 8 aims: projectile texels never behind their real spawn
#             point; with the Ultimate view hidden the bullets draw NOTHING
#             (the old round pellet is gone, never drawn twice)
#   fire      ENGULFING body fire on a walker, a tank, an inherited walker and
#             a real boss at once (the real pellets' flight and the spread
#             awaited as a bounded physical condition), EARLY / MID / LATE in
#             the burn: in the gameplay frame (vs. the same frame with the
#             Ultimate view hidden) rendered fire pixels cover each body's
#             BOTTOM, MIDDLE and TOP band (warm gold / orange), its interior
#             stays mostly unchanged and its CHEST on the axis unchanged (the
#             model stays recognizable); READ-BACK: 8 tongues + 1 core flame per
#             body, every texel inside ITS OWN body's real screen silhouette +
#             the stated fire envelope (FIRE_SIDE / FIRE_BELOW / FIRE_ENVELOPE_ABOVE)
#   titan     the swept band covers the real arc at every ring; bodies stay
#             legible in the gameplay frame
#   <godot_console.exe> --path . --audio-driver Dummy --fixed-fps 60 --max-fps 60 \
#       --script res://tests/visual/g_revision1_visual.gd -- --out=<absolute folder OUTSIDE the project>
# Prints "G REVISION 1 VISUAL captures=N checks=N failures=M".
# ---------------------------------------------------------------------------

const Fixture := preload("res://tests/support/ultimate_pixel_fixture.gd")
const Catalog := preload("res://scripts/ultimates/ultimate_catalog.gd")
const PixelArt := preload("res://scripts/presentation/ultimate_pixel_art.gd")
const PixelFx := preload("res://scripts/presentation/ultimate_pixel_fx.gd")
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
const CHANGE := 0.03
const TEXEL := PixelArt.PIXEL_SIZE
const ABOMINATION := "res://data/enemies/dune_abomination.tres"
# Body-fire sampling: lifts as fractions of the body height per band, plus two
# points ABOVE the head (metres) in the top band; columns x the body radius.
const FIRE_BANDS := {"bottom": [0.08, 0.18, 0.28], "middle": [0.4, 0.5, 0.6], "top": [0.78, 0.92]}
const FIRE_ABOVE := [0.2, 0.4]
const FIRE_COLUMNS := [-1.0, -0.5, 0.0, 0.5, 1.0]
# The stated FIRE ENVELOPE around a body's real screen silhouette (screen
# metres; see _body_box). The layout (PixelFx BODY FIRE LAYOUT) keeps every
# cell inside it: the widest edge cell (L, 0.83 m) is centred on the edge
# (<= 0.42 m beside it), the foot row stands ON the silhouette's bottom, the
# crown is sunk half a tongue into the head (<= 0.51 m above it, the core flame
# <= 0.45 m). Texels outside it are floaters, never widened away.
const FIRE_SIDE := 0.45
const FIRE_BELOW := 0.05
const FIRE_ENVELOPE_ABOVE := 0.6

var checks := 0
var failures := 0
var captures := 0
var out_folder := ""
var gi: Node
var gl: Node
var ga: Node
var gp: Node
var session: Node
var _hidden: Array = []


func check(value: bool, label: String) -> void:
	checks += 1
	if not value:
		failures += 1
		print("FAIL: ", label)


func rendering() -> bool:
	return DisplayServer.get_name() != "headless"


func frames(count: int) -> void:
	for index in range(count):
		await process_frame


func step(count: int) -> void:
	paused = false
	for index in range(count):
		await physics_frame
	paused = true


func _initialize() -> void:
	_run_suite.call_deferred()


func _run_suite() -> void:
	gi = root.get_node("GameInput")
	gl = root.get_node("GameLocale")
	ga = root.get_node("GameAudio")
	gp = root.get_node("GameProgress")
	session = root.get_node("RunSession")
	var stamps := Fixture.file_stamps(PERSISTED)
	var saved_character: int = session.selected_character
	var saved_ultimates: Dictionary = (session.selected_ultimates as Dictionary).duplicate()
	gi.begin_debug_lease()
	gl.begin_debug_lease()
	ga.debug_persistence_leases += 1
	gp.begin_debug_lease()
	gl.set_locale_now("en")
	for argument in OS.get_cmdline_user_args():
		if argument.begins_with("--out="):
			out_folder = argument.trim_prefix("--out=")
	var project := ProjectSettings.globalize_path("res://").simplify_path().to_lower()
	if not out_folder.is_absolute_path() or out_folder.simplify_path().to_lower().begins_with(project):
		out_folder = ""
	else:
		DirAccess.make_dir_recursive_absolute(out_folder)
	if rendering():
		for size_value: Vector2i in [Vector2i(1280, 720), Vector2i(640, 480)]:
			var tag := "%dx%d" % [size_value.x, size_value.y]
			check(await set_window(size_value), "%s: the window settled" % tag)
			await _sun(tag)
			await _crossfire(tag)
			await _dragon(tag)
			await _dragon_fire(tag)
			await _titan(tag)
	else:
		print("G REVISION 1 VISUAL UNSUPPORTED MODE headless (real renderer required)")
	Fixture.unpin_aim(gi)
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(6)
	session.selected_character = saved_character
	session.selected_ultimates = saved_ultimates
	session.selected_map_id = &"desert_dunes"
	gp.end_debug_lease()
	ga.debug_persistence_leases = maxi(0, int(ga.debug_persistence_leases) - 1)
	gl.end_debug_lease()
	gi.end_debug_lease()
	ga.stop_all_sfx()
	await create_timer(0.3, true, false, true).timeout
	check(Fixture.file_stamps(PERSISTED) == stamps, "the real input/locale/audio/progress files are byte-identical (SHA-256)")
	check(not out_folder.is_empty(), "--out named an absolute folder outside the project")
	if not rendering():
		failures += 1
	print("G REVISION 1 VISUAL captures=%d checks=%d failures=%d" % [captures, checks, failures])
	quit(0 if failures == 0 else 1)


func set_window(size_value: Vector2i) -> bool:
	if DisplayServer.window_get_mode() != DisplayServer.WINDOW_MODE_WINDOWED:
		DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED)
	DisplayServer.window_set_size(size_value)
	root.size = size_value
	for attempt in range(120):
		if DisplayServer.window_get_size() == size_value and root.size == size_value:
			break
		await process_frame
	await frames(3)
	return DisplayServer.window_get_size() == size_value and root.size == size_value


func new_arena(ultimate_id: StringName, seed_value: int) -> Node:
	paused = false
	var arena: Node = await Fixture.build_arena(self, gp, session, ultimate_id, seed_value)
	Fixture.pin_aim(gi, arena, Vector3.RIGHT)
	await step(2)
	return arena


func activate(arena: Node) -> bool:
	Fixture.fill_charge(arena)
	var before := int(Fixture.controller_of(arena).get("activations"))
	paused = false
	await Fixture.press_ultimate(self)
	paused = true
	return int(Fixture.controller_of(arena).get("activations")) == before + 1


func grab() -> Image:
	await frames(2)
	await RenderingServer.frame_post_draw
	return root.get_texture().get_image()


func save(image: Image, file_name: String) -> void:
	if image == null or out_folder.is_empty():
		return
	image.save_png(out_folder.path_join(file_name + ".png"))
	captures += 1


func isolate(arena: Node, on: bool) -> void:
	# ISOLATED frame: every arena Node3D / CanvasLayer except the camera hidden
	# (the Ultimate view lives under the UltimateController, a plain Node).
	if on:
		_hidden.clear()
		for child in arena.get_children():
			if child is Camera3D:
				continue
			if (child is Node3D and (child as Node3D).visible) or (child is CanvasLayer and (child as CanvasLayer).visible):
				_hidden.append(child)
				child.set("visible", false)
	else:
		for node: Node in _hidden:
			if is_instance_valid(node):
				node.set("visible", true)
		_hidden.clear()


func subject_pair(arena: Node, fx: Node, prefix: String, tag: String, save_png: bool) -> Array:
	# [gameplay frame, isolated frame, isolated frame with the view hidden].
	fx.call("refresh")
	var play := await grab()
	isolate(arena, true)
	var clear := await grab()
	var view := fx.call("view_node") as Node3D
	view.visible = false
	var empty := await grab()
	view.visible = true
	isolate(arena, false)
	if save_png:
		save(play, "%s-play-%s" % [prefix, tag])
		save(clear, "%s-clear-%s" % [prefix, tag])
	check(play != null and play.get_size() == root.size, "%s-%s: the frame is really %s" % [prefix, tag, str(root.size)])
	return [play, clear, empty]


func changed_points(arena: Node, clear: Image, empty: Image, plane_y: float) -> Array:
	# Every pixel the subject really changed, cast onto the plane y = plane_y.
	var camera: Camera3D = arena.camera
	var to_logical := root.get_stretch_transform().affine_inverse()
	var result: Array = []
	var stride := 2 if clear.get_width() > 800 else 1
	for y in range(0, clear.get_height(), stride):
		for x in range(0, clear.get_width(), stride):
			var a := clear.get_pixel(x, y)
			var b := empty.get_pixel(x, y)
			if absf(a.r - b.r) + absf(a.g - b.g) + absf(a.b - b.b) <= CHANGE:
				continue
			var logical := to_logical * Vector2(float(x) + 0.5, float(y) + 0.5)
			var from := camera.project_ray_origin(logical)
			var normal := camera.project_ray_normal(logical)
			if absf(normal.y) < 0.0001:
				continue
			var t := (plane_y - from.y) / normal.y
			if t > 0.0:
				result.append(from + normal * t)
	return result


func decoded(fx: Node) -> Array:
	# READ-BACK: every drawn instance -> {kind, texels: Array[Vector3] (world)}.
	var result: Array = []
	var view := fx.call("view_node") as MultiMeshInstance3D
	var atlas := PixelArt.atlas_image()
	var atlas_size := Vector2(atlas.get_width(), atlas.get_height())
	var cells: Array = []
	for key: int in PixelArt.cell_keys():
		var id := PixelArt.decode_key(key)
		cells.append([id, PixelArt.cell(id.x, id.y, id.z)[0]])
	for index in range(view.multimesh.visible_instance_count):
		var data := view.multimesh.get_instance_custom_data(index)
		var origin := Vector2i(roundi(data.r * atlas_size.x), roundi(data.g * atlas_size.y))
		var size := Vector2i(maxi(roundi(data.b * atlas_size.x), 1), maxi(roundi(data.a * atlas_size.y), 1))
		var kind := -1
		for entry: Array in cells:
			var rect: Rect2i = entry[1]
			if rect.position.y == origin.y and rect.size.y == size.y and origin.x >= rect.position.x and absi(origin.x + size.x - rect.end.x) <= 1:
				kind = (entry[0] as Vector3i).x
				break
		var placed := view.global_transform * view.multimesh.get_instance_transform(index)
		var region := atlas.get_region(Rect2i(origin, size))
		var texels: Array = []
		for y in range(size.y):
			for x in range(size.x):
				if region.get_pixel(x, y).a >= 0.5:
					texels.append(placed * Vector3((float(x) + 0.5) / float(size.x) - 0.5, 0.5 - (float(y) + 0.5) / float(size.y), 0.0))
		result.append({"kind": kind, "texels": texels})
	return result


# -------------------------------------------------------------------- sun --

func step_until(condition: Callable, max_steps: int) -> int:
	# Unpaused PROCESSED physics steps until `condition` holds (read between
	# steps), at most max_steps; the steps it took, or -1. (A physics_frame
	# signal precedes its step's processing: pausing inside the signal stops
	# before that step, so `condition` sees the state after the previous one.)
	paused = false
	await physics_frame
	var taken := 0
	while not bool(condition.call()) and taken < max_steps:
		await physics_frame
		taken += 1
	paused = true
	return taken if bool(condition.call()) else -1


func footprint(arena: Node, image: Image, plane_y: float) -> float:
	# The ground distance between two neighbouring pixel centres cast onto the
	# plane y = plane_y (the larger of the two screen axes), at the image centre.
	# With no anti-aliasing a changed pixel's centre lies on a drawn texel, so
	# one footprint bounds the rasterization / texel-rounding error of a cast.
	var camera: Camera3D = arena.camera
	var to_logical := root.get_stretch_transform().affine_inverse()
	var centre := Vector2(image.get_width(), image.get_height()) * 0.5
	var cast := func(pixel: Vector2) -> Vector3:
		var logical := to_logical * pixel
		var from := camera.project_ray_origin(logical)
		var normal := camera.project_ray_normal(logical)
		return from + normal * ((plane_y - from.y) / normal.y)
	var base: Vector3 = cast.call(centre)
	return maxf((cast.call(centre + Vector2(1, 0)) as Vector3).distance_to(base), (cast.call(centre + Vector2(0, 1)) as Vector3).distance_to(base))


func _flat_frame(point: Vector3, origin: Vector3, direction: Vector3) -> Vector2:
	# (along, |across|) of a point in a flat item's frame.
	var rel := Vector3(point.x - origin.x, 0.0, point.z - origin.z)
	return Vector2(rel.dot(direction), absf(rel.x * direction.z - rel.z * direction.x))


func _sun_owners(lance: RefCounted, fx: Node, eye: Vector3, aim: Vector3) -> Array:
	# Every LIVE drawn Sun item that can own a pixel: each real shot (its lance
	# and trail lie on [origin, head + 1 texel], laterally inside the widest
	# lance / trail cell) and each live muzzle flash (its cell's box around the
	# barrel tip, along the volley's aim). current = fired along THIS aim.
	var half := 0.0
	var ahead := 0.0
	for kind: int in [PixelArt.Kind.LANCE, PixelArt.Kind.LANCE_TRAIL]:
		for frame in range(2):
			var entry := PixelArt.cell(kind, 0, frame)
			half = maxf(half, float((entry[0] as Rect2i).size.y) * TEXEL * 0.5)
			if kind == PixelArt.Kind.LANCE:
				ahead = maxf(ahead, (float((entry[0] as Rect2i).size.x) - (entry[1] as Vector2).x) * TEXEL)
	var flash := Rect2(INF, INF, 0.0, 0.0)
	for frame in range(PixelArt.frame_count(PixelArt.Kind.SUN_MUZZLE)):
		var entry := PixelArt.cell(PixelArt.Kind.SUN_MUZZLE, 0, frame)
		var rect: Rect2i = entry[0]
		var pivot: Vector2 = entry[1]
		var box := Rect2(-pivot.x * TEXEL, -maxf(pivot.y, float(rect.size.y) - pivot.y) * TEXEL, float(rect.size.x) * TEXEL,
			2.0 * maxf(pivot.y, float(rect.size.y) - pivot.y) * TEXEL)
		flash = box if not flash.position.is_finite() else flash.merge(box)
	var muzzle := eye + aim * PixelFx.MUZZLE_FORWARD
	var owners: Array = []
	for record: Dictionary in lance.call("shot_records"):
		owners.append({"flash": false, "origin": record["origin"], "direction": record["direction"], "half": half,
			"from": -PixelArt.head_reach(PixelArt.Kind.LANCE), "to": float(record["travelled"]) + ahead,
			"current": (record["origin"] as Vector3).distance_to(muzzle) < 0.02, "young": float(record["travelled"]) < PixelArt.head_reach(PixelArt.Kind.LANCE)})
	for record: Dictionary in fx.call("transients"):
		if int(record["kind"]) == PixelArt.Kind.SUN_MUZZLE and int(record["frame"]) >= 0:
			owners.append({"flash": true, "origin": record["point"], "direction": record["direction"], "half": flash.end.y,
				"from": flash.position.x, "to": flash.end.x, "current": (record["point"] as Vector3).distance_to(muzzle) < 0.02, "young": false})
	return owners


func _sun_judge(points: Array, owners: Array, eye: Vector3, aim: Vector3, slack: float) -> Dictionary:
	# Every point (a changed pixel cast to the shot plane, or a read-back texel)
	# is attributed to the live items whose footprint contains it (+ slack).
	#   orphan        on NO live shot / flash: something drawn that is not a real shot
	#   behind_own    only on a shot's footprint BEHIND that shot's own muzzle
	#                 (the reach an uncropped lance would have): drawn backwards
	#   behind_live   behind the player along THIS aim (count, worst metres)
	#   from_current  of those, ones owned by a volley fired along THIS aim
	#   worst_own     the most-backward point relative to its best owner's muzzle
	var result := {"orphan": 0, "behind_own": 0, "behind_live": 0, "from_current": 0, "worst_live": 0.0, "worst_own": INF}
	for point: Vector3 in points:
		var explained := false
		var best_own := -INF
		var current_owner := false
		for item: Dictionary in owners:
			var frame := _flat_frame(point, item["origin"] as Vector3, item["direction"] as Vector3)
			if frame.y > float(item["half"]) + slack or frame.x < float(item["from"]) - slack or frame.x > float(item["to"]) + slack:
				continue
			explained = true
			# A flash is judged from the player (its barrel tip is 0.5 m ahead).
			var own := frame.x + (PixelFx.MUZZLE_FORWARD if bool(item["flash"]) else 0.0)
			best_own = maxf(best_own, own)
			current_owner = current_owner or (bool(item["current"]) and own >= -slack)
		if not explained:
			result["orphan"] = int(result["orphan"]) + 1
			continue
		result["worst_own"] = minf(float(result["worst_own"]), best_own)
		if best_own < -slack:
			result["behind_own"] = int(result["behind_own"]) + 1
		var live := Vector3(point.x - eye.x, 0.0, point.z - eye.z).dot(aim)
		if live < -slack:
			result["behind_live"] = int(result["behind_live"]) + 1
			result["worst_live"] = minf(float(result["worst_live"]), live)
			result["from_current"] = int(result["from_current"]) + (1 if current_owner else 0)
	return result


func _sun(tag: String) -> void:
	# CORRECTION (real Forward+ run, aims 3 / 7 at 1280 x 720): the first
	# version judged EVERY changed pixel against the NEW aim. But a Sun shot
	# lives 22 m / 90 m/s = 0.24 s, longer than the 5 processed steps per aim,
	# so the volley fired TWO aims earlier (90 degrees away; its fan spans +-20
	# degrees) still flies 15 .. 21 m out, half of it past the perpendicular,
	# i.e. "behind" the new aim. Only the wide 16:9 frame shows that far out
	# (aims 3 / 7 fly toward the screen's side edges). Not rasterization slack
	# (no AA; the ortho camera's pixel footprint is ~0.03 m) and not wrong
	# geometry. Each changed pixel is now attributed to the REAL live shot or
	# flash that owns it (slack = ONE pixel footprint, measured): no orphan, none
	# behind its own muzzle, none behind the player from a volley of THIS aim;
	# the pixels behind the live aim are counted and measured (worst metres).
	var arena: Node = await new_arena(Catalog.SUN_LANCE, 9601)
	var hero: Node3D = arena.player
	var fx: Node = Fixture.fx_of(arena)
	check(await activate(arena), "%s sun: activated by the real action" % tag)
	var lance: RefCounted = Fixture.effect_of(arena)
	var index := 0
	for aim in [Vector3.RIGHT, Vector3(1, 0, -1), Vector3.FORWARD, Vector3(-1, 0, -1), Vector3.LEFT, Vector3(-1, 0, 1),
			Vector3.BACK, Vector3(1, 0, 1)]:
		var direction := (aim as Vector3).normalized()
		Fixture.pin_aim(gi, arena, direction)
		await step(7 if index == 0 else 6)
		var eye := hero.global_position + Vector3.UP * Fixture.SHOT_HEIGHT
		var texel_points: Array = []
		var undecoded := 0
		for layer: Dictionary in decoded(fx):
			var kind := int(layer["kind"])
			if kind < 0:
				undecoded += 1
				continue
			if kind == PixelArt.Kind.LANCE or kind == PixelArt.Kind.LANCE_TRAIL:
				texel_points.append_array(layer["texels"])
		var owners := _sun_owners(lance, fx, eye, direction)
		# Read-back texel centres: 1.5 texels of slack (a tail-cropped cell's UV
		# width is rounded to whole texels when decoded).
		var texels := _sun_judge(texel_points, owners, eye, direction, 1.5 * TEXEL)
		var pair := await subject_pair(arena, fx, "sun-aim%d" % index, tag, index == 0 or index == 3)
		var points := changed_points(arena, pair[1], pair[2], eye.y)
		var slack := footprint(arena, pair[1] as Image, eye.y)
		var pixels := _sun_judge(points, owners, eye, direction, slack)
		print("info: sun %s aim %d texels=%d %s | changed=%d footprint=%.3f m %s" % [tag, index, texel_points.size(), str(texels),
			points.size(), slack, str(pixels)])
		check(undecoded == 0 and texel_points.size() > 50 and int(texels["orphan"]) == 0 and int(texels["behind_own"]) == 0,
			"%s sun aim %d: every read-back instance decodes; all %d lance / trail texels lie on a live shot, none behind its muzzle (worst %.3f m)"
			% [tag, index, texel_points.size(), float(texels["worst_own"])])
		check(points.size() >= 40 and slack < 0.1 and int(pixels["orphan"]) == 0 and int(pixels["behind_own"]) == 0 and int(pixels["from_current"]) == 0,
			"%s sun aim %d: %d rendered pixels, each on a REAL live shot / flash (footprint %.3f m), none behind its own muzzle, none of THIS aim's volleys behind the player (%d older-aim pixels behind the live aim, worst %.2f m)"
			% [tag, index, points.size(), slack, int(pixels["behind_live"]), float(pixels["worst_live"])])
		index += 1
	# YOUNG EMISSION: step until a NEW volley has just left the muzzle (its
	# shots are shorter than one lance), then the same read-back and pixel proof.
	var emitted: int = lance.get("volleys_emitted")
	var taken := await step_until(func() -> bool: return int(lance.get("volleys_emitted")) > emitted, 12)
	var eye_now := hero.global_position + Vector3.UP * Fixture.SHOT_HEIGHT
	var live_aim := Vector3(1, 0, 1).normalized()
	var young_owners := _sun_owners(lance, fx, eye_now, live_aim)
	var young := 0
	for item: Dictionary in young_owners:
		young += 1 if bool(item["young"]) and bool(item["current"]) else 0
	fx.call("refresh")
	var young_texels: Array = []
	for layer: Dictionary in decoded(fx):
		if int(layer["kind"]) == PixelArt.Kind.LANCE or int(layer["kind"]) == PixelArt.Kind.LANCE_TRAIL:
			young_texels.append_array(layer["texels"])
	var young_judged := _sun_judge(young_texels, young_owners, eye_now, live_aim, 1.5 * TEXEL)
	var young_pair := await subject_pair(arena, fx, "sun-young", tag, true)
	var young_slack := footprint(arena, young_pair[1] as Image, eye_now.y)
	var young_pixels := _sun_judge(changed_points(arena, young_pair[1], young_pair[2], eye_now.y), young_owners, eye_now, live_aim, young_slack)
	print("info: sun %s young after %d steps: young shots=%d texels %s pixels %s" % [tag, taken, young, str(young_judged), str(young_pixels)])
	check(taken >= 0 and young >= 1 and int(young_judged["orphan"]) == 0 and int(young_judged["behind_own"]) == 0
		and int(young_pixels["orphan"]) == 0 and int(young_pixels["behind_own"]) == 0 and int(young_pixels["from_current"]) == 0,
		"%s sun young emission: %d shots younger than one lance; their texels and rendered pixels start at their muzzle, never behind it or the player" % [tag, young])
	# Read-back origin proof per shot: every lance texel ahead of ITS muzzle.
	var records: Array = (Fixture.effect_of(arena)).call("shot_records")
	var worst := INF
	for layer: Dictionary in decoded(fx):
		if int(layer["kind"]) != PixelArt.Kind.LANCE:
			continue
		for point: Vector3 in layer["texels"]:
			var best := INF
			for record: Dictionary in records:
				var origin: Vector3 = record["origin"]
				var dir: Vector3 = record["direction"]
				var rel := Vector3(point.x - origin.x, 0.0, point.z - origin.z)
				if absf(rel.cross(dir).y) <= 4.0 * TEXEL and rel.dot(dir) <= float(record["travelled"]) + 2.0 * TEXEL:
					best = minf(best, absf(minf(rel.dot(dir), 0.0)))
			if best < INF:
				worst = minf(worst, -best)
	check(worst >= -1.5 * TEXEL, "%s sun: every transformed lance texel lies on its own shot ahead of that shot's muzzle (worst %.3f m)" % [tag, worst])
	Fixture.controller_of(arena).cancel_for_travel()
	Fixture.pin_aim(gi, arena, Vector3.RIGHT)


# -------------------------------------------------------------- crossfire --

func _crossfire(tag: String) -> void:
	var arena: Node = await new_arena(Catalog.CROSSFIRE, 9602)
	var fx: Node = Fixture.fx_of(arena)
	var aimed := Fixture.spawn(arena, Fixture.TANK, Vector3(8.0, 0.0, 0.0), 500.0)
	for offset: Vector3 in Fixture.cluster_crowd(8.0 - float(aimed.call("get_body_radius"))):
		Fixture.spawn(arena, Fixture.WALKER, offset, 500.0)
	await step(2)
	check(await activate(arena), "%s cross: activated" % tag)
	var cross: RefCounted = Fixture.effect_of(arena)
	Fixture.fire(arena, Vector3.RIGHT)
	var impact: Vector3 = (cross.call("last_impact") as Dictionary).get("point", Vector3.INF)
	var pair := await subject_pair(arena, fx, "cross-hit", tag, true)
	var points := changed_points(arena, pair[1], pair[2], impact.y)
	var near_count := 0
	var low := Vector2(INF, INF)
	var high := Vector2(-INF, -INF)
	for point: Vector3 in points:
		var rel := Vector2(point.x - impact.x, point.z - impact.z)
		if rel.length() <= 6.3:
			near_count += 1
			low = low.min(rel)
			high = high.max(rel)
	print("info: cross %s hits=%d changed=%d near=%d extent=%s" % [tag, int(cross.get("cross_hits")), points.size(), near_count, str(high - low)])
	check(int(cross.get("cross_hits")) == 12 and near_count >= 60 and (high - low).x >= 8.0 and (high - low).y >= 8.0,
		"%s cross-hit: the REAL impact cluster is drawn as a broad crossing area around the aimed hit (%d px, %s m) and struck 12 others"
		% [tag, near_count, str(high - low)])
	await step(20)
	fx.call("refresh")
	check(int(fx.call("transient_count", PixelArt.Kind.TRACER)) == 0, "%s cross: the fine lines are gone after 0.33 s (no lasting lattice)" % tag)
	# MISS toward an empty bearing: everything ends 12 m (+ 6 m of lines) ahead.
	Fixture.pin_aim(gi, arena, Vector3.LEFT)
	await step(2)
	Fixture.fire(arena, Vector3.LEFT)
	var miss: Vector3 = (cross.call("last_impact") as Dictionary).get("point", Vector3.INF)
	var muzzle := Fixture.muzzle(arena)
	var miss_pair := await subject_pair(arena, fx, "cross-miss", tag, true)
	var beyond := 0
	var around := 0
	for point: Vector3 in changed_points(arena, miss_pair[1], miss_pair[2], miss.y):
		if Vector2(point.x - muzzle.x, point.z - muzzle.z).length() > 12.0 + 6.0 + 0.3:
			beyond += 1
		if Vector2(point.x - miss.x, point.z - miss.z).length() <= 6.3:
			around += 1
	check(around >= 40 and beyond == 0 and absf(Vector2(miss.x - muzzle.x, miss.z - muzzle.z).length() - 12.0) < 0.01,
		"%s cross-miss: the shot fizzles 12 m ahead (%d px around it, %d px beyond)" % [tag, around, beyond])
	Fixture.controller_of(arena).cancel_for_travel()
	Fixture.pin_aim(gi, arena, Vector3.RIGHT)


# ----------------------------------------------------------------- dragon --

func _dragon(tag: String) -> void:
	var arena: Node = await new_arena(Catalog.DRAGON_BREATH, 9603)
	var fx: Node = Fixture.fx_of(arena)
	check(await activate(arena), "%s dragon: activated" % tag)
	var index := 0
	for aim in [Vector3.RIGHT, Vector3(1, 0, -1), Vector3.FORWARD, Vector3(-1, 0, -1), Vector3.LEFT, Vector3(-1, 0, 1),
			Vector3.BACK, Vector3(1, 0, 1)]:
		var direction := (aim as Vector3).normalized()
		Fixture.pin_aim(gi, arena, direction)
		await step(2)
		Fixture.fire(arena, direction)
		await step(3)
		fx.call("refresh")
		var records: Array = fx.call("dragon_shot_records")
		var shots: Array = []
		for layer: Dictionary in decoded(fx):
			if int(layer["kind"]) == PixelArt.Kind.DRAGON_SHOT:
				shots.append(layer)
		var worst := INF
		for slot in range(mini(shots.size(), records.size())):
			var origin: Vector3 = records[slot]["origin"]
			var dir: Vector3 = records[slot]["direction"]
			for point: Vector3 in shots[slot]["texels"]:
				worst = minf(worst, Vector3(point.x - origin.x, 0.0, point.z - origin.z).dot(dir))
		check(shots.size() == records.size() and records.size() >= 3 and worst >= -1.5 * TEXEL,
			"%s dragon aim %d: %d slim projectiles drawn from the live bullets, every texel ahead of its spawn point (worst %.3f m)"
			% [tag, index, shots.size(), worst])
		if index == 0 or index == 5:
			var pair := await subject_pair(arena, fx, "dragon-aim%d" % index, tag, true)
			# With the Ultimate view hidden, hiding the bullets changes NOTHING:
			# the old round sphere / shell / trail are never drawn.
			var view := fx.call("view_node") as Node3D
			view.visible = false
			var with_bullets := await grab()
			(arena.bullets as Node3D).visible = false
			var without := await grab()
			(arena.bullets as Node3D).visible = true
			view.visible = true
			var diff := 0
			for y in range(0, with_bullets.get_height(), 2):
				for x in range(0, with_bullets.get_width(), 2):
					var a := with_bullets.get_pixel(x, y)
					var b := without.get_pixel(x, y)
					diff += 1 if absf(a.r - b.r) + absf(a.g - b.g) + absf(a.b - b.b) > CHANGE else 0
			var drawn := changed_points(arena, pair[1], pair[2], Fixture.SHOT_HEIGHT)
			check(diff == 0 and drawn.size() >= 20,
				"%s dragon aim %d: the bullets themselves draw nothing (%d px); the new projectiles / fan really render (%d px)" % [tag, index, diff, drawn.size()])
		index += 1
	Fixture.controller_of(arena).cancel_for_travel()
	Fixture.pin_aim(gi, arena, Vector3.RIGHT)


# ------------------------------------------------------------ body fire --

func _fire_pixel(play: Image, bare: Image, pixel: Vector2) -> Vector2i:
	# (changed, warm) of a 3 x 3 neighbourhood: a fire texel really rendered
	# there (warm = gold / orange / white-hot, never the dark outline).
	var changed := 0
	var warm := 0
	for dy in range(-1, 2):
		for dx in range(-1, 2):
			var at := Vector2i(clampi(int(pixel.x) + dx, 0, play.get_width() - 1), clampi(int(pixel.y) + dy, 0, play.get_height() - 1))
			var a := play.get_pixelv(at)
			var b := bare.get_pixelv(at)
			if absf(a.r - b.r) + absf(a.g - b.g) + absf(a.b - b.b) <= CHANGE:
				continue
			changed = 1
			if a.r >= 0.55 and a.r >= a.g and a.g >= a.b:
				warm = 1
	return Vector2i(changed, warm)


func _fire_bands(arena: Node, play: Image, bare: Image, record: Dictionary) -> Dictionary:
	# Per band: Vector3i(samples on screen, changed, warm); "interior" = the
	# body's middle (|column| <= 0.4, 30 .. 75 % of its height).
	var camera: Camera3D = arena.camera
	var to_image := root.get_stretch_transform()
	var right := Vector3(camera.global_basis.x.x, 0.0, camera.global_basis.x.z).normalized()
	var feet: Vector3 = record["feet"]
	var radius := float(record["radius"])
	var height := float(record["height"])
	var area := Rect2(Vector2.ZERO, Vector2(play.get_size()))
	var result := {}
	for band: String in FIRE_BANDS:
		var lifts: Array[float] = []
		for fraction: float in FIRE_BANDS[band]:
			lifts.append(fraction * height)
		if band == "top":
			for above: float in FIRE_ABOVE:
				lifts.append(height + above)
		var tally := Vector3i.ZERO
		for lift in lifts:
			for column: float in FIRE_COLUMNS:
				var pixel := to_image * camera.unproject_position(feet + right * radius * column + Vector3.UP * lift)
				if not area.has_point(pixel):
					continue
				var hit := _fire_pixel(play, bare, pixel)
				tally += Vector3i(1, hit.x, hit.y)
		result[band] = tally
	var inside := Vector3i.ZERO
	var centre := Vector3i.ZERO
	for fraction: float in [0.3, 0.45, 0.6, 0.75]:
		for column: float in [-0.4, 0.0, 0.4]:
			var pixel := to_image * camera.unproject_position(feet + right * radius * column + Vector3.UP * fraction * height)
			if area.has_point(pixel):
				var hit := _fire_pixel(play, bare, pixel)
				inside += Vector3i(1, hit.x, hit.y)
				# The CHEST on the body's axis (45 / 60 % of its height): the
				# model must stay recognizable there in every stage.
				if is_zero_approx(column) and (fraction == 0.45 or fraction == 0.6):
					centre += Vector3i(1, hit.x, hit.y)
	result["interior"] = inside
	result["centre"] = centre
	return result


func _body_box(arena: Node, record: Dictionary) -> Rect2:
	# The image box of a body's REAL screen silhouette plus the stated fire
	# envelope (FIRE_SIDE beside it, FIRE_BELOW under it, FIRE_ENVELOPE_ABOVE over the
	# head; screen metres), grown by one pixel.
	# CORRECTION: the first box was spanned by WORLD corners (feet - 0.1 m ..
	# height + 1.3 m). The gameplay camera is orthographic and tilted, so those
	# vertical metres shrink to 0.574 on screen (1.3 m -> 0.75 m) while every
	# camera-facing tongue keeps its full size, and the capsule's own lowest
	# screen point (its bottom cap seen from above) lies r x (1 - 0.574) BELOW
	# the feet. The silhouette is now built from the capsule itself: an
	# upright metre shows `upright` = |UP . camera up| on screen and both caps
	# are circles of the full radius, so it spans r x upright - r .. (h - r) x
	# upright + r along the camera's up axis and +-r along its right axis.
	var camera: Camera3D = arena.camera
	var to_image := root.get_stretch_transform()
	var basis := camera.global_basis.orthonormalized()
	var upright := absf(basis.y.y)
	var feet: Vector3 = record["feet"]
	var radius := float(record["radius"])
	var height := float(record["height"])
	var bottom := radius * upright - radius - FIRE_BELOW
	var top := (height - radius) * upright + radius + FIRE_ENVELOPE_ABOVE
	var box := Rect2(to_image * camera.unproject_position(feet + basis.x * -(radius + FIRE_SIDE) + basis.y * bottom), Vector2.ZERO)
	for corner: Vector3 in [feet + basis.x * (radius + FIRE_SIDE) + basis.y * bottom, feet + basis.x * -(radius + FIRE_SIDE) + basis.y * top,
			feet + basis.x * (radius + FIRE_SIDE) + basis.y * top]:
		box = box.expand(to_image * camera.unproject_position(corner))
	return box.grow(1.0)


func _cast_burning(dragon: RefCounted, cast: Array, heir: Node3D) -> bool:
	# Every body of the cast really burns: the heir by the INHERITED immediate
	# spread, the others PRIMARY (the walker / tank by the real trigger).
	for body: Node3D in cast:
		var burn: Dictionary = dragon.call("burn_of", body)
		if burn.is_empty() or bool(burn["inherited"]) != (body == heir):
			return false
	return true


func _dragon_fire(tag: String) -> void:
	var arena: Node = await new_arena(Catalog.DRAGON_BREATH, 9605)
	var fx: Node = Fixture.fx_of(arena)
	var walker := Fixture.spawn(arena, Fixture.WALKER, Vector3(3.5, 0.0, -1.0), 500.0)
	var tank := Fixture.spawn(arena, Fixture.TANK, Vector3(3.5, 0.0, 1.2), 500.0)
	var heir := Fixture.spawn(arena, Fixture.WALKER, Vector3(3.5, 0.0, -3.2), 500.0)
	var boss := Fixture.spawn(arena, ABOMINATION, Vector3(-5.5, 0.0, 0.5), 500.0)
	# STAGING (as ultimates_gameplay): the boss's FSM frozen in its targetable
	# APPROACH state; its burn is applied by the effect's own apply_burn.
	boss.set_physics_process(false)
	boss.set("state", 1)
	await step(2)
	check(await activate(arena), "%s fire: activated" % tag)
	var dragon: RefCounted = Fixture.effect_of(arena)
	Fixture.fire(arena, Vector3.RIGHT)
	dragon.call("apply_burn", boss, float(dragon.get("primary_tick")), false, Fixture.context_of(arena))
	var cast := [walker, tank, heir, boss]
	var names := ["walker", "tank", "heir", "boss"]
	# The pellets fly ~3 m before their real hits ignite the walker and tank;
	# the heir burns by the spread a step later: a bounded PHYSICAL wait.
	var ignited := await step_until(func() -> bool: return _cast_burning(dragon, cast, heir), 60)
	check(ignited >= 0, "%s fire: walker and tank ignited by the real pellets, the heir by the real immediate spread (%d steps)" % [tag, ignited])
	# Stages after the ignition (step(n) = n - 1 processed steps): ~0.5 s (the
	# trigger's embers / smoke are gone), ~1.5 s, ~2.5 s of the 3 s burns.
	for stage: Array in [["early", 30], ["mid", 60], ["late", 60]]:
		await step(int(stage[1]))
		var records: Array = dragon.call("blaze_records")
		var by_id := {}
		for record: Dictionary in records:
			by_id[int(record["id"])] = record
		var pair := await subject_pair(arena, fx, "dragon-fire-%s" % stage[0], tag, true)
		var view := fx.call("view_node") as Node3D
		view.visible = false
		var bare := await grab()
		view.visible = true
		var engulfed := records.size() == 4
		for index in range(cast.size()):
			var record: Dictionary = by_id.get((cast[index] as Node3D).get_instance_id(), {})
			if record.is_empty():
				engulfed = false
				continue
			var bands := _fire_bands(arena, pair[0], bare, record)
			var line := "info: fire %s %s %s" % [tag, stage[0], names[index]]
			for band: String in ["bottom", "middle", "top"]:
				var tally: Vector3i = bands[band]
				line += " %s=%d/%d warm=%d" % [band, tally.y, tally.x, tally.z]
				engulfed = engulfed and tally.x >= 6 and float(tally.y) >= 0.3 * float(tally.x) and float(tally.z) >= 0.5 * float(tally.y)
			var inside: Vector3i = bands["interior"]
			var chest: Vector3i = bands["centre"]
			line += " interior=%d/%d chest=%d/%d" % [inside.y, inside.x, chest.y, chest.x]
			engulfed = engulfed and inside.x >= 6 and float(inside.y) <= 0.8 * float(inside.x) and chest.x == 2 and chest.y == 0
			print(line)
		check(engulfed,
			"%s fire %s: walker, tank, inherited walker AND boss each show rendered gold / orange fire over their bottom, middle and top (above the head) while their chest stays visible"
			% [tag, stage[0]])
		if stage[0] == "early":
			# READ-BACK: 8 BLAZE tongues + 1 core flame per body, every texel
			# inside ITS OWN body's box (live items are written body by body in
			# the blaze_records order: FLAME, then 8 BLAZE).
			var tongues := 0
			var cores := 0
			var outside := 0
			var camera: Camera3D = arena.camera
			var to_image := root.get_stretch_transform()
			var boxes: Array[Rect2] = []
			for record: Dictionary in records:
				boxes.append(_body_box(arena, record))
			var reach := Vector4(-INF, -INF, -INF, -INF)
			for layer: Dictionary in decoded(fx):
				var kind := int(layer["kind"])
				var body := -1
				if kind == PixelArt.Kind.BLAZE:
					body = floori(float(tongues) / float(PixelFx.BLAZE_TONGUES))
					tongues += 1
				elif kind == PixelArt.Kind.FLAME:
					body = cores
					cores += 1
				if body < 0:
					continue
				if body >= boxes.size():
					outside += (layer["texels"] as Array).size()
					continue
				var box: Rect2 = boxes[body]
				for point: Vector3 in layer["texels"]:
					var pixel := to_image * camera.unproject_position(point)
					outside += 0 if box.has_point(pixel) else 1
					# Distance beyond the box (left, right, top, bottom; px).
					reach = Vector4(maxf(reach.x, box.position.x - pixel.x), maxf(reach.y, pixel.x - box.end.x),
						maxf(reach.z, box.position.y - pixel.y), maxf(reach.w, pixel.y - box.end.y))
			print("info: fire %s read-back tongues=%d cores=%d outside=%d worst px beyond the box (left, right, top, bottom; < 0 = inside) %s"
				% [tag, tongues, cores, outside, str(reach)])
			check(tongues == PixelFx.BLAZE_TONGUES * records.size() and cores == records.size() and outside == 0,
				"%s fire: read-back %d BLAZE tongues (%d per body) and %d core flames, every transformed texel inside ITS OWN body's silhouette + fire envelope (%d outside)"
				% [tag, tongues, PixelFx.BLAZE_TONGUES, cores, outside])
	Fixture.controller_of(arena).cancel_for_travel()
	Fixture.pin_aim(gi, arena, Vector3.RIGHT)


# ------------------------------------------------------------------ titan --

func _titan(tag: String) -> void:
	var arena: Node = await new_arena(Catalog.TITAN_SCYTHE, 9604)
	var hero: Node3D = arena.player
	var fx: Node = Fixture.fx_of(arena)
	var payload := AttackPayload.from_stats(hero.call("get_stats"))
	var reach := payload.reach * 2.5
	var half := deg_to_rad(clampf(payload.arc_degrees * 1.35, payload.arc_degrees, maxf(payload.arc_degrees, 300.0)) * 0.5)
	for offset: Vector3 in [Vector3(reach * 0.7, 0.0, 1.0), Vector3(reach * 0.5, 0.0, -2.0)]:
		Fixture.spawn(arena, Fixture.TANK, offset, 500.0)
	await step(2)
	check(await activate(arena), "%s titan: activated" % tag)
	Fixture.fire(arena, Vector3.RIGHT)
	var seconds := clampf(float((hero.get("weapon") as WeaponDefinition).swing_seconds), 0.05, 0.4)
	await step(ceili(seconds * 60.0) + 1)
	var pair := await subject_pair(arena, fx, "titan-swing", tag, true)
	var camera: Camera3D = arena.camera
	var to_image := root.get_stretch_transform()
	var sampled := 0
	var covered := 0
	var radius := reach - 0.15
	for ring: float in PixelFx.SWEEP_RINGS:
		for sample in range(24):
			var angle := -half + 2.0 * half * (float(sample) + 0.5) / 24.0
			var world := hero.global_position + Vector3.RIGHT.rotated(Vector3.UP, angle) * radius * ring + Vector3.UP * 0.1
			var pixel := to_image * camera.unproject_position(world)
			if not Rect2(Vector2.ZERO, Vector2((pair[1] as Image).get_size())).has_point(pixel):
				continue
			sampled += 1
			var hit := false
			for dy in range(-2, 3):
				for dx in range(-2, 3):
					var at := Vector2i(clampi(int(pixel.x) + dx, 0, (pair[1] as Image).get_width() - 1),
						clampi(int(pixel.y) + dy, 0, (pair[1] as Image).get_height() - 1))
					var a := (pair[1] as Image).get_pixelv(at)
					var b := (pair[2] as Image).get_pixelv(at)
					hit = hit or absf(a.r - b.r) + absf(a.g - b.g) + absf(a.b - b.b) > CHANGE
			covered += 1 if hit else 0
	print("info: titan %s band coverage %d / %d" % [tag, covered, sampled])
	check(sampled >= 48 and float(covered) >= 0.7 * float(sampled),
		"%s titan-swing: the swept band visibly covers the real arc at every ring (%d / %d samples)" % [tag, covered, sampled])
	# Legibility in the gameplay frame: the enemies' upright bodies still read.
	var bodies := 0
	var changed := 0
	var play: Image = pair[0]
	isolate(arena, false)
	var view := fx.call("view_node") as Node3D
	view.visible = false
	var no_band := await grab()
	view.visible = true
	for enemy: Node in arena.enemies.get_children():
		for height: float in [0.6, 1.0, 1.4]:
			var pixel := to_image * camera.unproject_position((enemy as Node3D).global_position + Vector3.UP * height)
			if not Rect2(Vector2.ZERO, Vector2(play.get_size())).has_point(pixel):
				continue
			bodies += 1
			var a := play.get_pixelv(Vector2i(pixel))
			var b := no_band.get_pixelv(Vector2i(pixel))
			changed += 1 if absf(a.r - b.r) + absf(a.g - b.g) + absf(a.b - b.b) > CHANGE else 0
	check(bodies >= 4 and float(changed) <= 0.34 * float(bodies),
		"%s titan-swing: enemy bodies stay readable over the band (%d of %d body samples changed)" % [tag, changed, bodies])
	check(int(fx.call("echo_count")) <= PixelFx.MAX_ECHOES, "%s titan: at most two blade echoes" % tag)
	Fixture.controller_of(arena).cancel_for_travel()
