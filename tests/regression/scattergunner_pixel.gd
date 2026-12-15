extends SceneTree

# ---------------------------------------------------------------------------
# SCATTERGUNNER PIXEL regression (Scattergunner pixel-art pass: attack VFX + cue routing). It
# exercises the PRODUCTION art module (CPU atlas copy), the run's
# Scattergunner renderer (CombatController.scatter_fx), real arenas, real
# Player triggers, real pellets in real physics steps, the real Heavy Impact
# collision path and the real ShrapnelField. Gameplay balance stays covered by
# character_balance / character_skill_expansion / character_skill_audio /
# dragon_breath_damage (unchanged, independent contracts); here only the
# presentation boundary and that it changes no gameplay fact.
#
#   art         one shared atlas: every cell alpha 0/1, <= 6 colours, closed
#               tinted outline; primary muzzle ~12 x 10-11, the follow-up its
#               own smaller canvas and drawing (every frame's opaque mask
#               differs from the nearest-resized primary mask), compact
#               pellets / hits, impact chips,
#               5 x 4 shards with foot pivot, mirrored sides, amber (not lava)
#               fire, no shader TIME, a shared two-step shard shadow
#   ownership   only the shotgun resource is styled; from_stats / incendiary
#               are not; copies keep the stamp; ImpactContext's old
#               constructor stays unstyled; a Dragon Breath trigger keeps its
#               flame shells and carries an unstyled impact; flying pellets and
#               an armed context keep their style after a loadout change
#   volley      ONE primary muzzle per real trigger, every real pellet drawn;
#               the Double Blast FOLLOW muzzle only at the real delayed volley
#               (none before), trigger_fired stays primary-only; partial cap =
#               one muzzle, a fully refused volley or follow-up = none (no
#               ghost from the shared attack id); RNG use unchanged
#   hits        every real contact accepted and reported (shown or throttled),
#               pierce flecks for Breach Shot, per-frame accent quota; the
#               same pellets deal the same damage styled or unstyled
#   impact      puff only after a CONFIRMED collision (none at arming), MAX 3
#               per trigger, refused claims / walls / unstyled contexts /
#               incendiary triggers draw nothing; one cue event per collision;
#               the LIVE puff, both bodies and the source's knock are read on
#               the physics frame the collision is noted (real contact point
#               and knock direction); its bounded camera-depth lift keeps the
#               projected anchor, clears both touching bodies and still lets a
#               body in front hide it (depth test on)
#   shrapnel    one sprite per live shard (drop, strike, expiry, wall stop,
#               replacement cap 32, pause, clear), strike accent at the real
#               shard, shadow nodes keep ownership naming, no extra drops
#   backpedal   one dust accent per REAL activation, none inside the lock
#   lifecycle   pause freezes, a huge step ends bursts silently, travel /
#               secured cancellation / result clear, Restart frees
#   saturation  a combined high-rate build: every shot and contact accepted
#               while decoration is bounded / throttled
#   gunslinger  the Gunslinger pixel renderer and report stay the Gunslinger's own
#
#   HEADLESS-SAFE (no MultiMesh/GPU readbacks here; quad-corner containment
#   lives in tests/visual/scattergunner_pixel_visual.gd):
#   <godot_console.exe> --headless --path . --audio-driver Dummy --fixed-fps 60 \
#       --script res://tests/regression/scattergunner_pixel.gd
# Prints "SECTION <name>", "FAIL: ..." lines, "SECTION <name> checks=N" and
# "SCATTERGUNNER PIXEL CHECKS=N FAILURES=M sections=K/K"; exits 1 on any
# failure. All four persistence leases are held; the real settings/profile
# files are compared byte-for-byte (SHA-256) at the end.
# ---------------------------------------------------------------------------

const Art := preload("res://scripts/presentation/scattergunner_pixel_art.gd")
const Fx := preload("res://scripts/presentation/scattergunner_pixel_fx.gd")
const GunArt := preload("res://scripts/presentation/gunslinger_pixel_art.gd")
const ImpactContext := preload("res://scripts/combat/impact_context.gd")
const ShrapnelField := preload("res://scripts/combat/shrapnel_field.gd")
const DamageSource := preload("res://scripts/combat/damage_source.gd")
const ARENA_SCENE := "res://scenes/run/arena.tscn"
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const PISTOL := "res://data/weapons/pistol.tres"
const SHOTGUN := "res://data/weapons/shotgun.tres"
const SABER := "res://data/weapons/saber.tres"
const WALKER := "res://data/enemies/walker.tres"
const TANK := "res://data/enemies/tank.tres"
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
const GUNSLINGER := 0
const REAPER := 1
const SCATTERGUNNER := 2
const FLOW_RESULT := 3
const LAVA_BODY := Color(0.95, 0.38, 0.12)
# Floors = the checks each section makes unconditionally (counted from the
# source below; no padding, no early-return branch skips a counted check).
const SECTION_MINIMUMS := {"art": 30, "ownership": 12, "volley": 18, "hits": 6, "impact": 18, "shrapnel": 13,
	"backpedal": 4, "lifecycle": 7, "saturation": 9, "gunslinger": 4}

var checks := 0
var failures := 0
var section := ""
var section_counts := {}
var captured: Array = []
var trigger_notices: int = 0
var follow_notices: int = 0
var ga: Node
var gi: Node
var gl: Node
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


func physics(count: int) -> void:
	for index in range(maxi(count, 0)):
		await physics_frame


func steps(seconds: float) -> int:
	return int(ceilf(seconds * float(Engine.physics_ticks_per_second)))


func near(a: float, b: float, tolerance: float = 0.0001) -> bool:
	return absf(a - b) <= tolerance


func _initialize() -> void:
	_run_suite.call_deferred()


func _run_suite() -> void:
	ga = root.get_node("GameAudio")
	gi = root.get_node("GameInput")
	gl = root.get_node("GameLocale")
	gp = root.get_node("GameProgress")
	session = root.get_node("RunSession")
	var stamps := _file_stamps()
	var saved_character: int = session.selected_character
	var saved_mode: int = session.selected_mode
	gi.begin_debug_lease()
	gl.begin_debug_lease()
	ga.debug_persistence_leases += 1
	gp.begin_debug_lease()
	gl.set_locale_now("en")
	_test_art()
	await _test_ownership()
	await _test_volley()
	await _test_hits()
	await _test_impact()
	await _test_shrapnel()
	await _test_backpedal()
	await _test_lifecycle()
	await _test_saturation()
	await _test_gunslinger()
	release_inputs()
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(6)
	session.selected_character = saved_character
	session.selected_mode = saved_mode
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
	for section_name: String in SECTION_MINIMUMS:
		var count := int(section_counts.get(section_name, 0))
		print("SECTION %s checks=%d" % [section_name, count])
		if count < int(SECTION_MINIMUMS[section_name]):
			failures += 1
			print("FAIL: SECTION INCOMPLETE %s (%d < %d)" % [section_name, count, int(SECTION_MINIMUMS[section_name])])
		else:
			complete += 1
	print("SCATTERGUNNER PIXEL CHECKS=%d FAILURES=%d sections=%d/%d" % [checks, failures, complete, SECTION_MINIMUMS.size()])
	quit(0 if failures == 0 and complete == SECTION_MINIMUMS.size() else 1)


func _file_stamps() -> Dictionary:
	var result := {}
	for path: String in PERSISTED:
		result[path] = FileAccess.get_sha256(path) if FileAccess.file_exists(path) else "missing"
	return result


# ---------------------------------------------------------------- helpers --

func release_inputs() -> void:
	for action: StringName in [&"shoot", &"dash", &"move_left", &"move_right", &"move_forward", &"move_back"]:
		Input.action_release(action)


func new_arena(character_index: int) -> Node:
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
		arena.set(property, 4747)
	change_scene_to_node(arena)
	await frames(5)
	arena.director.spawning_enabled = false
	arena.run_state.immunity_remaining = 1.0e6
	arena.combat.clear_transient_actors(null)
	await physics(2)
	trigger_notices = 0
	follow_notices = 0
	arena.player.trigger_fired.connect(_count_trigger)
	arena.player.follow_up_fired.connect(_count_follow)
	return arena


func _count_trigger(_origin: Vector3, _direction: Vector3, _payload: AttackPayload) -> void:
	trigger_notices += 1


func _count_follow(_origin: Vector3, _direction: Vector3, _payload: AttackPayload) -> void:
	follow_notices += 1


func spawn(arena: Node, path: String, offset: Vector3, health_multiplier: float) -> Node3D:
	var hero: Node3D = arena.player
	var enemy: Node3D = arena.director.spawn_definition(load(path), {"health_multiplier": health_multiplier, "xp_reward": 0},
		hero.global_position + offset)
	if enemy != null:
		enemy.set("movement_speed", 0.0)
	return enemy


func give(arena: Node, id: StringName, ranks: int) -> bool:
	var ok := true
	for index in range(ranks):
		ok = bool(arena.player.apply_upgrade(id)) and ok
	return ok


func capture(origin: Vector3, direction: Vector3, payload: AttackPayload, critical: bool) -> void:
	captured.append([payload, critical, origin, direction])


func bullet_cap(arena: Node) -> int:
	# The PRODUCTION live-bullet cap, read from the controller script itself.
	var constants: Dictionary = (arena.combat.get_script() as Script).get_script_constant_map()
	return int(constants.get("MAX_LIVE_BULLETS", -1))


func fire(arena: Node, direction: Vector3) -> void:
	# One REAL trigger through Player._perform_attack, cooldown reset first.
	arena.player.shot_cooldown = 0.0
	arena.player._perform_attack(direction)


func fx_of(arena: Node) -> Fx:
	return arena.combat.scatter_fx as Fx


func spawned(fx: Fx, kind: int) -> int:
	return int(fx.spawned.get(kind, 0))


func muzzles(fx: Fx, variant: int) -> int:
	return int(fx.muzzles_by_variant.get(variant, 0))


func played(id: StringName) -> int:
	return int(ga.sfx_counts.get(id, 0))


func quiet_audio() -> void:
	# Stop old voices BEFORE resetting the counters (assertions assume an idle pool).
	ga.stop_all_sfx()
	ga.reset_stats()


func routed(arena: Node, table: String, cue: StringName) -> int:
	var router: RefCounted = arena.combat.skill_audio
	return int((router.get(table) as Dictionary).get(cue, 0))


func health_lost(enemy: Node) -> float:
	return float(enemy.get("max_health")) - float(enemy.get("health"))


func add_wall(arena: Node, center: Vector3, size_value: Vector3) -> StaticBody3D:
	var body := StaticBody3D.new()
	body.name = "TestWall"
	body.collision_layer = 1
	body.collision_mask = 0
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = size_value
	shape.shape = box
	body.add_child(shape)
	arena.add_child(body)
	body.global_position = center
	return body


func fill_bullets(arena: Node, total: int) -> Array[Node3D]:
	# FIXTURE STAGING: inert placeholders under the real bullet root, so the
	# PRODUCTION cap (CombatController.MAX_LIVE_BULLETS) is reached for real.
	var fillers: Array[Node3D] = []
	var root_node: Node3D = arena.bullets
	while root_node.get_child_count() < total:
		var filler := Node3D.new()
		filler.name = "CapFiller"
		filler.process_mode = Node.PROCESS_MODE_DISABLED
		root_node.add_child(filler)
		fillers.append(filler)
	return fillers


func drop_fillers(fillers: Array[Node3D]) -> void:
	for filler in fillers:
		if is_instance_valid(filler):
			filler.get_parent().remove_child(filler)
			filler.free()


func opaque_box(image: Image) -> Rect2i:
	var box := Rect2i()
	var found := false
	for y in range(image.get_height()):
		for x in range(image.get_width()):
			if image.get_pixel(x, y).a > 0.5:
				box = Rect2i(x, y, 1, 1) if not found else box.expand(Vector2i(x, y)).expand(Vector2i(x + 1, y + 1))
				found = true
	return box


func opaque_count(image: Image) -> int:
	var count := 0
	for y in range(image.get_height()):
		for x in range(image.get_width()):
			if image.get_pixel(x, y).a > 0.5:
				count += 1
	return count


func mask_vs_resized(source: Image, drawn: Image) -> int:
	# Texels where `drawn`'s opaque mask (cropped to its opaque bounds) differs
	# from `source`'s opaque mask cropped to ITS bounds and resized with nearest
	# sampling to the same size. 0 = `drawn` is exactly a nearest-scaled
	# `source`; -1 = a missing or empty cell (counts as no evidence).
	if source == null or drawn == null:
		return -1
	var source_box := opaque_box(source)
	var drawn_box := opaque_box(drawn)
	if not source_box.has_area() or not drawn_box.has_area():
		return -1
	var resized := source.get_region(source_box)
	resized.resize(drawn_box.size.x, drawn_box.size.y, Image.INTERPOLATE_NEAREST)
	var cropped := drawn.get_region(drawn_box)
	var differing := 0
	for y in range(cropped.get_height()):
		for x in range(cropped.get_width()):
			if (cropped.get_pixel(x, y).a > 0.5) != (resized.get_pixel(x, y).a > 0.5):
				differing += 1
	return differing


func capsule_front(point: Vector3, feet: Vector3, radius: float, height: float, view_basis: Basis) -> float:
	# Orthographic view (view_basis = the camera basis, z = back): the depth
	# along z of the FRONT surface of an upright capsule standing at `feet` on
	# the view ray through `point`, or -INF when that ray misses it. The capsule
	# is its sphere-swept axis (radius .. height - radius), sampled finely.
	var best := -INF
	var samples := 96
	for index in range(samples + 1):
		var axis := feet + Vector3.UP * (radius + (height - 2.0 * radius) * float(index) / float(samples))
		var offset := point - axis
		var across := offset.dot(view_basis.x)
		var along := offset.dot(view_basis.y)
		var spread := radius * radius - across * across - along * along
		if spread >= 0.0:
			best = maxf(best, axis.dot(view_basis.z) + sqrt(spread))
	return best


func puff_texels(anchor: Vector3, frame: int, variant: int, lift: float, view_basis: Basis) -> Array[Vector3]:
	# World centres of the opaque texels of one IMPACT cell, placed exactly as
	# ScattergunnerPixelFx._write places a quad (pivot texel on `anchor`,
	# PIXEL_SIZE per texel, camera right / up, `lift` along the back vector).
	var result: Array[Vector3] = []
	var entry := Art.cell(Art.Kind.IMPACT, variant, frame, 0)
	var image := Art.cell_image(Art.Kind.IMPACT, variant, frame, 0)
	if entry.size() < 3 or image == null:
		return result
	var pivot: Vector2 = entry[1]
	for y in range(image.get_height()):
		for x in range(image.get_width()):
			if image.get_pixel(x, y).a > 0.5:
				result.append(anchor + view_basis.x * ((float(x) + 0.5 - pivot.x) * Art.PIXEL_SIZE)
					+ view_basis.y * ((pivot.y - float(y) - 0.5) * Art.PIXEL_SIZE) + view_basis.z * lift)
	return result


func same_color(a: Color, b: Color) -> bool:
	return absf(a.r - b.r) < 0.006 and absf(a.g - b.g) < 0.006 and absf(a.b - b.b) < 0.006


func has_color(image: Image, color: Color) -> bool:
	for y in range(image.get_height()):
		for x in range(image.get_width()):
			var pixel := image.get_pixel(x, y)
			if pixel.a > 0.5 and same_color(pixel, color):
				return true
	return false


func cell_problem(image: Image, outline: Color) -> String:
	# "" when the cell is drop-style pixel art: alpha 0/1, <= 6 colours, every
	# coloured texel enclosed by opaque texels (only the outline may border
	# transparency).
	if image == null:
		return "missing"
	var palette := {}
	for y in range(image.get_height()):
		for x in range(image.get_width()):
			var pixel := image.get_pixel(x, y)
			if pixel.a > 0.001 and pixel.a < 0.999:
				return "partial alpha at %d,%d" % [x, y]
			if pixel.a < 0.5:
				continue
			palette[pixel.to_html(false)] = true
			if same_color(pixel, outline):
				continue
			for offset: Vector2i in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
				var next := Vector2i(x, y) + offset
				if next.x < 0 or next.y < 0 or next.x >= image.get_width() or next.y >= image.get_height() \
						or image.get_pixel(next.x, next.y).a < 0.5:
					return "open edge at %d,%d" % [x, y]
	if palette.size() > 6:
		return "%d colours" % palette.size()
	return ""


func shader_code_without_comments(code: String) -> String:
	var without_blocks := RegEx.create_from_string("(?s)/\\*.*?\\*/").sub(code, " ", true)
	return RegEx.create_from_string("//[^\\n]*").sub(without_blocks, "", true)


# -------------------------------------------------------------------- art --

func _test_art() -> void:
	begin("art")
	var texture := Art.atlas_texture()
	var builds := int(Art.atlas_builds)
	check(Art.atlas_texture() == texture and int(Art.atlas_builds) == builds, "one atlas, built once and shared")
	var image := Art.atlas_image()
	check(image != null and image.get_width() == Art.ATLAS_WIDTH and image.get_height() <= 256,
		"a small atlas (%s)" % (str(image.get_size()) if image != null else "none"))
	var kinds := [Art.Kind.MUZZLE, Art.Kind.PELLET, Art.Kind.HIT, Art.Kind.IMPACT, Art.Kind.STING, Art.Kind.SHARD, Art.Kind.DUST]
	for kind: int in kinds:
		var problems := PackedStringArray()
		var cells := 0
		var outline: Color = Art.colors_for(kind)[Art.K_OUTLINE]
		for variant in range(Art.variant_count(kind)):
			for frame in range(Art.frame_count(kind, variant)):
				for octant in range(8 if Art.is_directional(kind) else 1):
					if not Art.has_cell(kind, variant, frame, octant):
						problems.append("missing %d/%d/%d" % [variant, frame, octant])
						continue
					cells += 1
					var problem := cell_problem(Art.cell_image(kind, variant, frame, octant), outline)
					if not problem.is_empty():
						problems.append("%d/%d/%d %s" % [variant, frame, octant, problem])
		check(problems.is_empty() and cells > 0, "kind %d: %d cells are alpha 0/1, <= 6 colours, closed by a tinted outline %s"
			% [kind, cells, str(problems.slice(0, 3))])
	# Sizes (opaque extent incl. outline, east-facing first frame).
	var primary_image := Art.cell_image(Art.Kind.MUZZLE, Art.MUZZLE_PRIMARY, 0, 0)
	var follow_image := Art.cell_image(Art.Kind.MUZZLE, Art.MUZZLE_FOLLOW, 0, 0)
	var primary := opaque_box(primary_image)
	var follow := opaque_box(follow_image)
	print("info: muzzle boxes primary=%s follow=%s" % [str(primary.size), str(follow.size)])
	check(primary.size.x >= 11 and primary.size.x <= 13 and primary.size.y >= 9 and primary.size.y <= 11,
		"the primary blast star is about 12 x 10 (%s)" % str(primary.size))
	check(follow.size.x < primary.size.x and follow.size.y < primary.size.y
		and (Art.cell(Art.Kind.MUZZLE, Art.MUZZLE_FOLLOW, 0, 0)[0] as Rect2i).size.x < (Art.cell(Art.Kind.MUZZLE, Art.MUZZLE_PRIMARY, 0, 0)[0] as Rect2i).size.x,
		"the Double Blast follow-up muzzle is smaller, on its own smaller canvas (%s)" % str(follow.size))
	# Own canvas: every follow-up cell (3 frames x 8 octants) sits on its own
	# MUZZLE_SIZES[FOLLOW] canvas, smaller than the primary's, and its opaque
	# shape lies fully inside that canvas (nothing borrowed or clipped from the
	# primary canvas).
	var follow_canvas := Vector2i(int(Art.MUZZLE_SIZES[Art.MUZZLE_FOLLOW]), int(Art.MUZZLE_SIZES[Art.MUZZLE_FOLLOW]))
	var primary_canvas := Vector2i(int(Art.MUZZLE_SIZES[Art.MUZZLE_PRIMARY]), int(Art.MUZZLE_SIZES[Art.MUZZLE_PRIMARY]))
	var own_canvas := follow_canvas.x < primary_canvas.x
	for frame in range(Art.frame_count(Art.Kind.MUZZLE, Art.MUZZLE_FOLLOW)):
		for octant in range(8):
			var follow_rect: Rect2i = Art.cell(Art.Kind.MUZZLE, Art.MUZZLE_FOLLOW, frame, octant)[0]
			var primary_rect: Rect2i = Art.cell(Art.Kind.MUZZLE, Art.MUZZLE_PRIMARY, frame, octant)[0]
			var shape := opaque_box(Art.cell_image(Art.Kind.MUZZLE, Art.MUZZLE_FOLLOW, frame, octant))
			own_canvas = own_canvas and follow_rect.size == follow_canvas and primary_rect.size == primary_canvas \
				and shape.has_area() and Rect2i(Vector2i.ZERO, follow_canvas).encloses(shape)
	check(own_canvas, "every follow-up muzzle cell has its own %s canvas (primary %s) and stays inside it"
		% [str(follow_canvas), str(primary_canvas)])
	# Shape: a scaled primary would equal the primary's opaque mask resized
	# (nearest) to the follow-up's opaque bounds. The follow-up's mask must
	# differ from that in EVERY frame, so no follow-up frame is a resampled
	# primary frame.
	var drawn_frames := 0
	var mismatches := PackedStringArray()
	for frame in range(Art.frame_count(Art.Kind.MUZZLE, Art.MUZZLE_FOLLOW)):
		var differing := mask_vs_resized(Art.cell_image(Art.Kind.MUZZLE, Art.MUZZLE_PRIMARY, frame, 0),
			Art.cell_image(Art.Kind.MUZZLE, Art.MUZZLE_FOLLOW, frame, 0))
		mismatches.append("f%d:%d" % [frame, differing])
		if differing > 0:
			drawn_frames += 1
	print("info: follow-up vs nearest-resized primary mask, differing texels per frame %s" % str(mismatches))
	check(drawn_frames == Art.frame_count(Art.Kind.MUZZLE, Art.MUZZLE_FOLLOW),
		"the follow-up star is its own drawing, not a resized primary (every frame differs from the nearest-resized primary mask %s)"
		% str(mismatches))
	var north := opaque_box(Art.cell_image(Art.Kind.MUZZLE, Art.MUZZLE_PRIMARY, 0, 2))
	check(north.size.y >= 11 and north.size.x <= 11, "the star turns with the real aim (north octant %s)" % str(north.size))
	var pellets_compact := true
	for octant in range(8):
		var box := opaque_box(Art.cell_image(Art.Kind.PELLET, 0, 0, octant))
		pellets_compact = pellets_compact and box.size.x <= 7 and box.size.y <= 7 and box.size.x >= 3
	check(pellets_compact, "every pellet octant is a compact readable sprite (<= 7 x 7)")
	var plain := opaque_count(Art.cell_image(Art.Kind.HIT, Art.HIT_PLAIN, 0, 0))
	var pierce := opaque_count(Art.cell_image(Art.Kind.HIT, Art.HIT_PIERCE, 0, 0))
	check(opaque_box(Art.cell_image(Art.Kind.HIT, Art.HIT_PLAIN, 0, 0)).size.x <= 7 and pierce < plain,
		"hit sparks are small and the pierce fleck is reduced (%d < %d)" % [pierce, plain])
	var impact_right := Art.cell_image(Art.Kind.IMPACT, Art.SIDE_RIGHT, 1, 0)
	var impact_left := Art.cell_image(Art.Kind.IMPACT, Art.SIDE_LEFT, 1, 0)
	check(has_color(impact_right, Art.SAND_COLORS[Art.K_ACCENT]) and has_color(impact_right, Art.SAND_COLORS[Art.K_BODY]),
		"the impact puff is sand with angular stone chips")
	var mirrored := impact_right.get_width() == impact_left.get_width()
	if mirrored:
		for y in range(impact_right.get_height()):
			for x in range(impact_right.get_width()):
				if impact_right.get_pixel(x, y) != impact_left.get_pixel(impact_right.get_width() - 1 - x, y):
					mirrored = false
	check(mirrored, "SIDE_LEFT is the exact mirror of SIDE_RIGHT")
	var shards_ok := true
	for shape in range(Art.SHARD_SHAPES):
		var box := opaque_box(Art.cell_image(Art.Kind.SHARD, shape, Art.SHARD_REST, 0))
		shards_ok = shards_ok and box.size.x >= 5 and box.size.x <= 7 and box.size.y >= 4 and box.size.y <= 6
	check(shards_ok, "every shard is a small ~5 x 4 sprite (plus outline)")
	check(has_color(Art.cell_image(Art.Kind.SHARD, 0, Art.SHARD_LAND, 0), Art.STEEL_COLORS[Art.K_ACCENT])
		and not has_color(Art.cell_image(Art.Kind.SHARD, 0, Art.SHARD_REST, 0), Art.STEEL_COLORS[Art.K_ACCENT]),
		"only the landing frame kicks up sand flecks")
	var shard_entry := Art.cell(Art.Kind.SHARD, 0, Art.SHARD_REST, 0)
	check(shard_entry.size() == 3 and near((shard_entry[1] as Vector2).y, float((shard_entry[0] as Rect2i).size.y)),
		"shards, impacts, stings and dust stand on a foot pivot")
	check(not has_color(primary_image, LAVA_BODY) and has_color(primary_image, Art.MUZZLE_COLORS[Art.K_BODY]),
		"own fire is amber / gold, never the lava body colour")
	var code := shader_code_without_comments((Art.upright_material().shader as Shader).code)
	check(not code.contains("TIME"), "the atlas shader never reads TIME (frames come from the gameplay clock)")
	check(Art.upright_quad() == Art.upright_quad() and Art.upright_quad().material == Art.upright_material(),
		"one shared quad and material")
	var shadow := Art.shard_shadow_mesh()
	var shadow_material := shadow.material as StandardMaterial3D
	check(shadow == Art.shard_shadow_mesh() and ShrapnelField.shared_shard_mesh() == shadow and int(Art.shadow_builds) == 1,
		"ONE shared shard shadow plane, also the field's shared mesh")
	var levels := {}
	var shadow_image := Art.shadow_image()
	for y in range(shadow_image.get_height()):
		for x in range(shadow_image.get_width()):
			levels[snappedf(shadow_image.get_pixel(x, y).a, 0.01)] = true
	check(levels.size() <= 3 and shadow_material.render_priority == Art.SHADOW_PRIORITY
		and shadow_material.texture_filter == BaseMaterial3D.TEXTURE_FILTER_NEAREST,
		"the shadow has two fixed opacity steps, nearest filter, under every actor (%s)" % str(levels.keys()))
	check(Art.shard_frame(0.0, 7) == Art.SHARD_LAND and Art.shard_frame(1.0, 7) == Art.shard_frame(1.0, 7)
		and Art.shard_frame(1.0, 7) != Art.SHARD_LAND, "shard frames are a pure function of age and serial")
	var phases := {}
	for serial in range(6):
		var first_glint := -1
		for tick in range(60):
			if Art.shard_frame(0.2 + float(tick) / 60.0, serial) == Art.SHARD_GLINT:
				first_glint = tick
				break
		phases[first_glint] = true
	check(phases.size() >= 3, "deterministic glint phases differ between neighbours (%d phases)" % phases.size())
	check(Art.frame_at(Art.timeline(Art.Kind.MUZZLE, 0), Art.total_seconds(Art.Kind.MUZZLE, 0) + 0.001) == -1
		and Art.total_seconds(Art.Kind.MUZZLE, 0) <= 0.15 and Art.total_seconds(Art.Kind.IMPACT, 0) <= 0.4,
		"muzzles end within 0.15 s, impact puffs within 0.4 s")
	check(int(Art.cell_count()) > 60 and Art.has_cell(Art.Kind.DUST, Art.SIDE_LEFT, 2, 0), "the full set of cells exists")


# -------------------------------------------------------------- ownership --

func _test_ownership() -> void:
	begin("ownership")
	check(Art.style_for_weapon(load(SHOTGUN)) == Art.STYLE_ID and Art.style_for_weapon(load(PISTOL)) == &""
		and Art.style_for_weapon(load(SABER)) == &"" and Art.style_for_weapon(null) == &"",
		"only the shotgun resource is Scattergunner-styled")
	var stats := WeaponStats.new()
	var plain := AttackPayload.from_stats(stats)
	check(plain.shot_style == &"" and not Art.owns(plain), "a payload built without a Player trigger keeps the old look")
	plain.shot_style = Art.STYLE_ID
	plain.incendiary = true
	check(not Art.owns(plain), "an incendiary (Dragon Breath) trigger is never styled")
	plain.incendiary = false
	check(plain.make_follow_up(0.6).shot_style == Art.STYLE_ID and plain.make_boosted(stats, false, 0.5).shot_style == Art.STYLE_ID
		and Art.muzzle_variant(plain.make_follow_up(0.6)) == Art.MUZZLE_FOLLOW and Art.muzzle_variant(plain) == Art.MUZZLE_PRIMARY,
		"follow-up and boosted copies keep the stamp; the follow-up picks its own muzzle")
	check(not GunArt.owns(plain), "a Scattergunner stamp never feeds the Gunslinger look")
	var legacy := ImpactContext.new(1.0)
	var styled := ImpactContext.new(1.0, Art.STYLE_ID)
	check(legacy.style == &"" and not legacy.observer.is_valid() and is_equal_approx(legacy.damage, 1.0)
		and styled.style == Art.STYLE_ID and is_equal_approx(styled.damage, 1.0),
		"ImpactContext's old constructor stays unstyled; the style is an extra, frozen field")
	# Real Player triggers.
	var arena: Node = await new_arena(SCATTERGUNNER)
	var player: Node = arena.player
	check(give(arena, &"stopping_power", 3), "Stopping Power (Heavy Impact) applies")
	player.shot_requested.connect(capture)
	captured.clear()
	fire(arena, Vector3.RIGHT)
	var first: AttackPayload = captured[0][0] if not captured.is_empty() else null
	check(first != null and Art.owns(first) and first.impact != null and first.impact.style == Art.STYLE_ID,
		"a real shotgun trigger is styled and its Heavy Impact budget carries the frozen style")
	var flying: Node3D = arena.bullets.get_child(0) if arena.bullets.get_child_count() > 0 else null
	# Loadout change: the Dragon Breath shot style.
	player.call("set_ultimate_shot_style", &"ultimate_dragon_shot", true)
	captured.clear()
	fire(arena, Vector3.LEFT)
	var flame_payload: AttackPayload = captured[0][0] if not captured.is_empty() else null
	var flame: Node3D = arena.bullets.get_child(arena.bullets.get_child_count() - 1) as Node3D
	check(flame_payload != null and not Art.owns(flame_payload) and flame_payload.impact != null and flame_payload.impact.style == &"",
		"a Dragon Breath trigger is not styled and its impact budget carries no style")
	check(not bool(flame.get("scatter_style")) and flame.get_node_or_null(^"FlameShell") != null
		and (flame.get_node("MeshInstance3D") as Node3D).visible, "a Dragon Breath pellet keeps its flame shell and sphere")
	check(flying != null and is_instance_valid(flying) and bool(flying.get("scatter_style")) and fx_of(arena).is_tracked(flying),
		"the earlier pellet stays styled and drawn in flight")
	player.call("set_ultimate_shot_style", &"", false)
	# Weapon swap staging: an armed / in-flight context never re-derives style.
	var saved_weapon: Resource = player.get("weapon")
	player.set("weapon", load(PISTOL))
	check(first != null and first.impact.style == Art.STYLE_ID and first.shot_style == Art.STYLE_ID,
		"after a loadout change the earlier trigger's payload and impact keep their frozen style")
	player.set("weapon", saved_weapon)
	player.shot_requested.disconnect(capture)


# ----------------------------------------------------------------- volley --

func _test_volley() -> void:
	begin("volley")
	var arena: Node = await new_arena(SCATTERGUNNER)
	var player: Node = arena.player
	var fx := fx_of(arena)
	var stats: WeaponStats = player.get_stats()
	player.shot_requested.connect(capture)
	captured.clear()
	quiet_audio()
	fire(arena, Vector3.RIGHT)
	var bodies_hidden: bool = arena.bullets.get_child_count() > 0
	for bullet: Node in arena.bullets.get_children():
		bodies_hidden = bodies_hidden and bool(bullet.get("scatter_style")) and not (bullet.get_node("MeshInstance3D") as Node3D).visible \
			and not (bullet.get_node("GPUParticles3D") as GPUParticles3D).emitting and fx.is_tracked(bullet as Node3D)
	check(captured.size() == stats.projectile_count and arena.bullets.get_child_count() == stats.projectile_count
		and fx.projectile_count() == stats.projectile_count, "every real pellet of the trigger (%d, from the live stats) is a tracked record"
		% stats.projectile_count)
	check(bodies_hidden, "styled pellets hide the legacy sphere and particle trail")
	check(muzzles(fx, Art.MUZZLE_PRIMARY) == 1 and muzzles(fx, Art.MUZZLE_FOLLOW) == 0 and trigger_notices == 1,
		"ONE primary muzzle for ONE trigger (never per pellet)")
	check(played(&"shotgun_blast") == 1 and played(&"double_blast") == 0, "ONE shotgun_blast report")
	var origin: Vector3 = captured[0][2]
	var muzzle: Dictionary = fx.bursts()[0] if not fx.bursts().is_empty() else {}
	check(not muzzle.is_empty() and (muzzle["point"] as Vector3).distance_to(origin + Vector3.RIGHT * Fx.MUZZLE_FORWARD) < 0.01,
		"the muzzle sits on the real firing ray")
	# Double Blast (fixture staging: a live chance of 1.0).
	await physics(steps(0.6))
	check(give(arena, &"fast_pump", 1) and give(arena, &"double_blast", 3), "Fast Pump and Double Blast apply")
	stats = player.get_stats()
	stats.double_blast_chance = 1.0
	captured.clear()
	quiet_audio()
	var blasts_before: int = player.double_blast_count
	var follow_before := muzzles(fx, Art.MUZZLE_FOLLOW)
	fire(arena, Vector3.RIGHT)
	check(player.pending_volley != null and muzzles(fx, Art.MUZZLE_FOLLOW) == follow_before and follow_notices == 0,
		"no speculative follow-up muzzle before the real second volley")
	var primary_count := captured.size()
	var released := false
	for index in range(steps(0.5)):
		await physics_frame
		if int(player.double_blast_count) > blasts_before:
			released = true
			break
	var follow_pellets := captured.size() - primary_count
	check(released and muzzles(fx, Art.MUZZLE_FOLLOW) == follow_before + 1 and follow_notices == 1,
		"ONE follow-up muzzle at the real delayed volley")
	check(trigger_notices == 2, "trigger_fired stays primary-only (Ultimates never see the follow-up)")
	check(played(&"double_blast") == 1 and played(&"shotgun_blast") == 1, "the follow-up plays its own lighter double_blast once")
	var follow_entry: Array = captured[primary_count] if captured.size() > primary_count else []
	var newest := {}
	for entry: Dictionary in fx.bursts():
		if int(entry["kind"]) == Art.Kind.MUZZLE and (newest.is_empty() or int(entry["order"]) > int(newest["order"])):
			newest = entry
	check(not follow_entry.is_empty() and int(newest.get("variant", -1)) == Art.MUZZLE_FOLLOW
		and (newest["point"] as Vector3).distance_to((follow_entry[2] as Vector3) + Vector3.RIGHT * Fx.MUZZLE_FORWARD) < 0.01,
		"the follow-up muzzle stands at the ACTUAL second-volley origin and direction")
	check(follow_pellets == ceili(float(primary_count) * stats.double_blast_pellet_fraction),
		"the follow-up keeps its real pellet count (%d of %d)" % [follow_pellets, primary_count])
	check(player.follow_up_fired.get_connections().size() == 2, "follow_up_fired: the combat renderer (+ this fixture's counter) only")
	# Cap: a partly refused primary = one muzzle; a fully refused one = none.
	await physics(steps(0.6))
	arena.combat.clear_transient_actors(null)
	stats.double_blast_chance = 0.0
	var cap := bullet_cap(arena)
	var fillers := fill_bullets(arena, cap - 2)
	var primary_before := muzzles(fx, Art.MUZZLE_PRIMARY)
	fire(arena, Vector3.RIGHT)
	check(cap == 256 and arena.bullets.get_child_count() == cap and muzzles(fx, Art.MUZZLE_PRIMARY) == primary_before + 1,
		"a partly refused volley (2 accepted pellets under the unchanged 256 cap) still shows ONE muzzle")
	drop_fillers(fillers)
	arena.combat.clear_transient_actors(null)
	fillers = fill_bullets(arena, cap)
	quiet_audio()
	primary_before = muzzles(fx, Art.MUZZLE_PRIMARY)
	var refused_before: int = arena.combat.scatter_muzzles_refused
	fire(arena, Vector3.RIGHT)
	check(muzzles(fx, Art.MUZZLE_PRIMARY) == primary_before and int(arena.combat.scatter_muzzles_refused) == refused_before + 1,
		"a fully refused volley shows NO muzzle")
	check(played(&"shotgun_blast") == 1, "the trigger's one report rule is unchanged (it still reports once)")
	drop_fillers(fillers)
	arena.combat.clear_transient_actors(null)
	# Ghost case: the primary is accepted, its follow-up is fully refused.
	stats.double_blast_chance = 1.0
	await physics(2)
	fire(arena, Vector3.RIGHT)
	var accepted_primary := muzzles(fx, Art.MUZZLE_PRIMARY)
	fillers = fill_bullets(arena, cap)
	follow_before = muzzles(fx, Art.MUZZLE_FOLLOW)
	refused_before = arena.combat.scatter_muzzles_refused
	blasts_before = player.double_blast_count
	for index in range(steps(0.5)):
		await physics_frame
		if int(player.double_blast_count) > blasts_before:
			break
	check(int(player.double_blast_count) == blasts_before + 1 and muzzles(fx, Art.MUZZLE_FOLLOW) == follow_before
		and int(arena.combat.scatter_muzzles_refused) == refused_before + 1 and accepted_primary >= 1,
		"a follow-up whose pellets were ALL refused draws no ghost muzzle (shared attack id)")
	drop_fillers(fillers)
	arena.combat.clear_transient_actors(null)
	# RNG: the presentation never draws from combat_rng.
	await physics(steps(0.6))
	stats.double_blast_chance = 0.5
	player.combat_rng.seed = 91
	var probe := RandomNumberGenerator.new()
	probe.seed = 91
	probe.randf()
	fire(arena, Vector3.RIGHT)
	check(player.combat_rng.state == probe.state, "one trigger consumes exactly its one Double Blast roll (no cosmetic RNG)")
	player.shot_requested.disconnect(capture)


# ------------------------------------------------------------------- hits --

func _test_hits() -> void:
	begin("hits")
	var arena: Node = await new_arena(SCATTERGUNNER)
	var player: Node = arena.player
	var fx := fx_of(arena)
	give(arena, &"breach_shot", 1)
	var front: Array[Node3D] = []
	for z in [-1.4, 0.0, 1.4]:
		front.append(spawn(arena, TANK, Vector3(3.0, 0.0, float(z)), 60.0))
		spawn(arena, TANK, Vector3(4.6, 0.0, float(z)), 60.0)
	await physics(3)
	player.shot_requested.connect(capture)
	captured.clear()
	var direct_before: int = arena.combat.direct_hits
	var shown_before := spawned(fx, Art.Kind.HIT)
	var throttled_before := fx.throttled_hits
	var per_frame_ok := true
	fire(arena, Vector3.RIGHT)
	var last := spawned(fx, Art.Kind.HIT)
	var live_peak := 0
	for index in range(steps(0.5)):
		await physics_frame
		per_frame_ok = per_frame_ok and spawned(fx, Art.Kind.HIT) - last <= Fx.HITS_PER_FRAME
		last = spawned(fx, Art.Kind.HIT)
		live_peak = maxi(live_peak, fx.live_count(Art.Kind.HIT))
	var contacts: int = int(arena.combat.direct_hits) - direct_before
	var reported := spawned(fx, Art.Kind.HIT) - shown_before + fx.throttled_hits - throttled_before
	print("info: hits contacts=%d shown=%d throttled=%d variants=%s" % [contacts, spawned(fx, Art.Kind.HIT) - shown_before,
		fx.throttled_hits - throttled_before, str(fx.hits_by_variant)])
	check(contacts > 0 and reported == contacts, "every real contact was accepted and reported once (%d / %d)" % [reported, contacts])
	check(int(fx.hits_by_variant.get(Art.HIT_PIERCE, 0)) >= 1 and int(fx.hits_by_variant.get(Art.HIT_PLAIN, 0)) >= 1,
		"Breach Shot: reduced through-hit flecks, plain sparks at the last contact")
	check(per_frame_ok and live_peak <= Fx.HIT_BUDGET, "at most %d new accents per frame, <= %d live" % [Fx.HITS_PER_FRAME, Fx.HIT_BUDGET])
	# The same pellets deal the same damage styled or unstyled.
	var styled_loss := 0.0
	for tank in front:
		styled_loss += health_lost(tank)
	var replays: Array = captured.duplicate()
	player.shot_requested.disconnect(capture)
	arena.combat.clear_transient_actors(null)
	await physics(2)
	var again: Array[Node3D] = []
	for z in [-1.4, 0.0, 1.4]:
		again.append(spawn(arena, TANK, Vector3(3.0, 0.0, float(z)), 60.0))
		spawn(arena, TANK, Vector3(4.6, 0.0, float(z)), 60.0)
	await physics(3)
	var plain_shown := spawned(fx, Art.Kind.HIT) + fx.throttled_hits
	for entry: Array in replays:
		var copy := (entry[0] as AttackPayload).make_boosted(player.get_stats(), false, 0.0)
		copy.shot_style = &""
		copy.shrapnel = null
		arena.combat.spawn_bullet(entry[2], entry[3], copy, bool(entry[1]))
	await physics(steps(0.5))
	var plain_loss := 0.0
	for tank in again:
		plain_loss += health_lost(tank)
	check(replays.size() > 0 and near(styled_loss, plain_loss, 0.001),
		"styled and unstyled pellets deal identical damage (%.3f / %.3f)" % [styled_loss, plain_loss])
	check(spawned(fx, Art.Kind.HIT) + fx.throttled_hits == plain_shown, "unstyled pellets feed no Scattergunner accent")
	check(arena.combat.bullets_spawned > 0 and fx.untracked_projectiles == 0, "every styled pellet had a record")


# ----------------------------------------------------------------- impact --

func _impact_pair(arena: Node, target_x: float = 3.5) -> Array[Node3D]:
	var source := spawn(arena, WALKER, Vector3(2.5, 0.0, 0.0), 50.0)
	var target := spawn(arena, WALKER, Vector3(target_x, 0.0, 0.0), 50.0)
	return [source, target]


func _test_impact() -> void:
	begin("impact")
	var arena: Node = await new_arena(SCATTERGUNNER)
	var player: Node3D = arena.player
	var fx := fx_of(arena)
	give(arena, &"stopping_power", 3)
	# A wider gap than the balance test: the shove needs several steps, so the
	# armed-but-not-yet-collided state is observable.
	var pair := _impact_pair(arena, 3.9)
	await physics(3)
	player.shot_requested.connect(capture)
	captured.clear()
	var puffs_before := spawned(fx, Art.Kind.IMPACT)
	var cue_before := routed(arena, "events", Art.IMPACT_CUE)
	fire(arena, Vector3.RIGHT)
	var context: ImpactContext = (captured[0][0] as AttackPayload).impact if not captured.is_empty() else null
	var armed_without_puff := false
	# The puff is a short burst (4 frames at 12 fps, ~0.33 s): it is captured
	# LIVE on the physics frame its confirmed collision is noted, together with
	# both bodies' positions and the source's knock at that same frame (no
	# lifetime extension, no production history).
	var puff := {}
	var noted_frame := -1
	var source_at := Vector3.INF
	var target_at := Vector3.INF
	var knock := Vector3.ZERO
	for index in range(steps(0.8)):
		var knock_before: Vector3 = pair[0].get("knockback_velocity")
		await physics_frame
		if int(pair[0].get("impact_arms")) >= 1 and context != null and context.procs == 0:
			armed_without_puff = spawned(fx, Art.Kind.IMPACT) == puffs_before
		if noted_frame < 0 and context != null and context.collisions_noted == 1:
			noted_frame = index
			source_at = pair[0].global_position
			target_at = pair[1].global_position
			knock = knock_before
			for entry: Dictionary in fx.bursts():
				if int(entry["kind"]) == Art.Kind.IMPACT and int(entry["frame"]) >= 0:
					puff = entry
	print("info: impact noted at step %d puff=%s source=%s target=%s knock=%s" % [noted_frame, str(puff), str(source_at),
		str(target_at), str(knock)])
	check(armed_without_puff, "arming and the initial pellet contact draw no puff")
	check(context != null and context.procs == 1 and context.collisions_noted == 1 and spawned(fx, Art.Kind.IMPACT) == puffs_before + 1
		and int(arena.combat.impact_collisions_shown) == 1, "ONE puff after the ONE confirmed collision")
	check(routed(arena, "events", Art.IMPACT_CUE) == cue_before + 1 and routed(arena, "requested", Art.IMPACT_CUE) <= 1,
		"one impact cue event for the confirmed collision")
	check(context != null and near(health_lost(pair[1]), context.damage, 0.0005), "the target takes exactly the impact damage")
	check(noted_frame >= 0 and not puff.is_empty() and spawned(fx, Art.Kind.IMPACT) == puffs_before + 1,
		"the puff is live on the very physics frame its collision is noted (step %d)" % noted_frame)
	# The real contact lies on the segment between the two touching bodies (the
	# slide contact of two radius-0.45 capsules), at the source's floor height.
	var at: Vector3 = puff.get("point", Vector3.INF)
	var flat_at := Vector2(at.x, at.z)
	var flat_source := Vector2(source_at.x, source_at.z)
	var flat_target := Vector2(target_at.x, target_at.z)
	var on_segment := Geometry2D.get_closest_point_to_segment(flat_at, flat_source, flat_target)
	var bodies_touch := flat_source.distance_to(flat_target)
	check(at.is_finite() and source_at.is_finite() and on_segment.distance_to(flat_at) < 0.1
		and flat_at.distance_to(flat_source) > 0.2 and flat_at.distance_to(flat_target) > 0.2 and bodies_touch < 1.0
		and absf(at.y - source_at.y) < 0.001,
		"the puff stands on the floor at the real contact between the touching bodies (%s; source %s, target %s, %.3f m apart)"
		% [str(at), str(source_at), str(target_at), bodies_touch])
	var real_knock := Vector3(knock.x, 0.0, knock.z)
	var puff_direction: Vector3 = puff.get("direction", Vector3.ZERO)
	check(real_knock.length() > 0.001 and puff_direction.dot(real_knock.normalized()) > 0.999
		and puff_direction.dot((target_at - source_at).normalized()) > 0.7,
		"it follows the source's real knock direction (%s vs knock %s)" % [str(puff_direction), str(real_knock)])
	# IMPACT DEPTH (headless geometry of the REAL arena camera and the LIVE
	# contact / bodies above; the rendered pixels are asserted by the visual
	# fixture). Every opaque texel of all four puff frames, placed like
	# ScattergunnerPixelFx._write places it, is tested against the exact
	# orthographic front surface of both touching walker capsules.
	var camera: Camera3D = arena.camera
	var view_basis := camera.global_basis.orthonormalized()
	var lift := Fx.impact_lift(view_basis.z)
	var walker := load(WALKER) as EnemyDefinition
	var anchor := at + Vector3.UP * Fx.FOOT_LIFT
	var side := Art.SIDE_RIGHT if puff_direction.dot(view_basis.x) >= 0.0 else Art.SIDE_LEFT
	var flat_back := Vector3(view_basis.z.x, 0.0, view_basis.z.z).normalized()
	var bystander := at + flat_back * 1.2
	# A body whose axis stands NEARER the camera than the contact may rightly
	# cover the dust behind it; only bodies at or behind the contact line are
	# required to show the puff in front of them (both, in a side-by-side shove).
	var required: Array[Vector3] = []
	for body_at: Vector3 in [source_at, target_at]:
		if (body_at - at).dot(flat_back) <= 0.001:
			required.append(body_at)
	var texel_count := 0
	var over_bodies := 0
	var in_front := 0
	var hidden_with_old_nudge := 0
	var under_bystander := 0
	var behind_bystander := 0
	if not puff.is_empty() and walker != null:
		for frame in range(Art.frame_count(Art.Kind.IMPACT, side)):
			for texel in puff_texels(anchor, frame, side, lift, view_basis):
				texel_count += 1
				var depth := texel.dot(view_basis.z)
				var front := -INF
				for body_at in required:
					front = maxf(front, capsule_front(texel, body_at, walker.radius, walker.height, view_basis))
				if front > -INF:
					over_bodies += 1
					if depth > front + 0.001:
						in_front += 1
					if depth - lift + Fx.IMPACT_NUDGE <= front:
						hidden_with_old_nudge += 1
				var third := capsule_front(texel, bystander, walker.radius, walker.height, view_basis)
				if third > -INF:
					under_bystander += 1
					if depth < third:
						behind_bystander += 1
	print("info: impact depth lift=%.3f m texels=%d required bodies=%d (toward-camera offsets source %.3f target %.3f) over them=%d in front=%d (fixed %.2f m nudge: %d hidden) bystander 1.2 m in front covers %d, hides %d"
		% [lift, texel_count, required.size(), (source_at - at).dot(flat_back), (target_at - at).dot(flat_back), over_bodies,
		in_front, Fx.IMPACT_NUDGE, hidden_with_old_nudge, under_bystander, behind_bystander])
	check(camera.projection == Camera3D.PROJECTION_ORTHOGONAL and lift > Fx.IMPACT_NUDGE and lift <= Fx.IMPACT_MAX_LIFT
		and camera.unproject_position(anchor).distance_to(camera.unproject_position(anchor + view_basis.z * lift)) < 0.01,
		"the puff's bounded camera-depth lift (%.3f m) keeps its projected floor anchor (orthographic back vector)" % lift)
	check(texel_count > 0 and over_bodies > 0 and in_front == over_bodies,
		"every puff texel over the two touching bodies reads in front of them (%d / %d; the fixed nudge hid %d)"
		% [in_front, over_bodies, hidden_with_old_nudge])
	var depth_code := shader_code_without_comments((Art.upright_material().shader as Shader).code)
	check(under_bystander > 0 and behind_bystander == under_bystander and not depth_code.contains("depth_test_disabled")
		and not depth_code.contains("depth_draw_never"),
		"depth testing stays on: a third walker 1.2 m in front of the contact still hides every puff texel it covers (%d / %d)"
		% [behind_bystander, under_bystander])
	player.shot_requested.disconnect(capture)
	# Budget: five pairs, at most three procs = three puffs.
	arena.combat.clear_transient_actors(null)
	await physics(2)
	for index in range(5):
		var ray := Vector3.RIGHT.rotated(Vector3.UP, deg_to_rad(-25.0 + 12.5 * float(index)))
		spawn(arena, WALKER, ray * 4.5, 50.0)
		spawn(arena, WALKER, ray * 5.5, 50.0)
	await physics(3)
	player.shot_requested.connect(capture)
	captured.clear()
	puffs_before = spawned(fx, Art.Kind.IMPACT)
	fire(arena, Vector3.RIGHT)
	player.shot_requested.disconnect(capture)
	var budget: ImpactContext = (captured[0][0] as AttackPayload).impact
	await physics(steps(1.0))
	check(budget.procs == 3 and budget.collisions_noted == 3 and spawned(fx, Art.Kind.IMPACT) - puffs_before == 3,
		"MAX_PROCS 3 per trigger: three collisions, three puffs (procs %d, puffs %d)" % [budget.procs,
		spawned(fx, Art.Kind.IMPACT) - puffs_before])
	# Shared target: the second claim is refused and draws nothing.
	arena.combat.clear_transient_actors(null)
	var left := spawn(arena, WALKER, Vector3(3.0, 0.0, -1.4), 50.0)
	var right := spawn(arena, WALKER, Vector3(3.0, 0.0, 1.4), 50.0)
	var shared := spawn(arena, TANK, Vector3(4.4, 0.0, 0.0), 50.0)
	await physics(3)
	var styled := ImpactContext.new(1.0, Art.STYLE_ID)
	var payload := AttackPayload.from_stats(player.get_stats())
	payload.impact = styled
	payload.shot_style = Art.STYLE_ID
	puffs_before = spawned(fx, Art.Kind.IMPACT)
	for actor: Node3D in [left, right]:
		var toward := shared.global_position - actor.global_position
		toward.y = 0.0
		toward = toward.normalized()
		arena.combat.spawn_bullet(actor.global_position - toward * 2.0 + Vector3.UP * 0.9, toward, payload, false)
	await physics(steps(1.0))
	check(styled.procs == 1 and styled.collisions_noted == 1 and spawned(fx, Art.Kind.IMPACT) - puffs_before == 1
		and near(health_lost(shared), 1.0, 0.001), "a refused (target-used) claim draws no second puff")
	# A legacy one-argument context: the impact lands, nothing is drawn.
	arena.combat.clear_transient_actors(null)
	var legacy_pair := _impact_pair(arena)
	await physics(3)
	var legacy := ImpactContext.new(1.0)
	var legacy_payload := AttackPayload.from_stats(player.get_stats())
	legacy_payload.impact = legacy
	puffs_before = spawned(fx, Art.Kind.IMPACT)
	arena.combat.spawn_bullet(player.global_position + Vector3.UP * 0.9, Vector3.RIGHT, legacy_payload, false)
	await physics(steps(0.8))
	check(legacy.procs == 1 and legacy.collisions_noted == 1 and not legacy.observer.is_valid()
		and spawned(fx, Art.Kind.IMPACT) == puffs_before and near(health_lost(legacy_pair[1]), 1.0, 0.001),
		"an unstyled context deals its impact exactly as before and draws nothing")
	# Wall: the source slams into a wall, no collision is noted.
	arena.combat.clear_transient_actors(null)
	var walled := spawn(arena, WALKER, Vector3(2.5, 0.0, 0.0), 50.0)
	var wall := add_wall(arena, player.global_position + Vector3(3.6, 1.0, 0.0), Vector3(0.4, 2.0, 3.0))
	await physics(3)
	player.shot_requested.connect(capture)
	captured.clear()
	puffs_before = spawned(fx, Art.Kind.IMPACT)
	fire(arena, Vector3.RIGHT)
	player.shot_requested.disconnect(capture)
	var wall_context: ImpactContext = (captured[0][0] as AttackPayload).impact
	await physics(steps(0.8))
	check(int(walled.get("impact_arms")) == 1 and wall_context.collisions_noted == 0 and spawned(fx, Art.Kind.IMPACT) == puffs_before,
		"a wall stop is no body collision: no puff")
	wall.queue_free()
	# Dragon Breath: the impact lands (unchanged), unstyled, no puff.
	arena.combat.clear_transient_actors(null)
	await physics(2)
	var flame_pair := _impact_pair(arena)
	await physics(3)
	player.call("set_ultimate_shot_style", &"ultimate_dragon_shot", true)
	player.shot_requested.connect(capture)
	captured.clear()
	puffs_before = spawned(fx, Art.Kind.IMPACT)
	fire(arena, Vector3.RIGHT)
	player.shot_requested.disconnect(capture)
	player.call("set_ultimate_shot_style", &"", false)
	var flame_context: ImpactContext = (captured[0][0] as AttackPayload).impact
	await physics(steps(0.8))
	check(flame_context.procs == 1 and flame_context.style == &"" and spawned(fx, Art.Kind.IMPACT) == puffs_before
		and near(health_lost(flame_pair[1]), flame_context.damage, 0.0005), "an incendiary trigger's impact lands but stays unstyled")
	# A killing impact: the ordinary pipeline runs first, the puff after it.
	arena.combat.clear_transient_actors(null)
	var killer := spawn(arena, WALKER, Vector3(2.5, 0.0, 0.0), 50.0)
	var victim := spawn(arena, WALKER, Vector3(3.5, 0.0, 0.0), 1.0)
	await physics(3)
	puffs_before = spawned(fx, Art.Kind.IMPACT)
	fire(arena, Vector3.RIGHT)
	var cause := -1
	var puffs_at_death := -1
	for index in range(steps(0.8)):
		await physics_frame
		if is_instance_valid(victim) and bool(victim.get("is_dead")) and cause < 0:
			cause = int(victim.get("death_cause"))
			puffs_at_death = spawned(fx, Art.Kind.IMPACT) - puffs_before
	check(cause == DamageSource.IMPACT and puffs_at_death == 1 and int(killer.get("impact_procs_dealt")) == 1,
		"a killing impact still draws its one puff (cause %d)" % cause)
	check(int(arena.combat.impact_collisions_shown) == spawned(fx, Art.Kind.IMPACT), "every puff came from a confirmed collision")
	check(routed(arena, "events", Art.IMPACT_CUE) == int(arena.combat.impact_collisions_shown),
		"one cue event per shown collision (the router bundles per frame)")


# --------------------------------------------------------------- shrapnel --

func _test_shrapnel() -> void:
	begin("shrapnel")
	var arena: Node = await new_arena(SCATTERGUNNER)
	var player: Node3D = arena.player
	var fx := fx_of(arena)
	var field: ShrapnelField = arena.combat.shrapnel
	var drops_before: int = arena.shards.model.dropped_total
	give(arena, &"shrapnel_charge", 1)
	fire(arena, Vector3.RIGHT)
	await physics(steps(0.45))
	fx.refresh()
	check(field.live_count() == 2 and fx.drawn_shards == 2, "range end: two real shards, two sprites (%d)" % fx.drawn_shards)
	var names := {}
	var shadows_ok := field.visual_nodes().size() == 2
	for node in field.visual_nodes():
		shadows_ok = shadows_ok and node.mesh == ShrapnelField.shared_shard_mesh() and not names.has(String(node.name)) \
			and String(node.name).begins_with("Shrapnel_") and StringName(node.get_meta(ShrapnelField.VISUAL_META, &"")) == ShrapnelField.VISUAL_KIND
		names[String(node.name)] = true
	check(shadows_ok, "each shard owns ONE uniquely named shadow node with the shared plane")
	var serials := {}
	for index in range(field.live_count()):
		serials[field.shard_serial(index)] = true
	check(serials.size() == 2 and field.shard_age(0) > 0.0 and field.shard_age(0) < ShrapnelField.LIFETIME,
		"every shard has its own serial and an active age")
	# Strike.
	var spot := field.shard_point(0)
	var stings_before := spawned(fx, Art.Kind.STING)
	spawn(arena, WALKER, spot - player.global_position + Vector3(0.1, 0.0, 0.0), 10.0)
	await physics(4)
	fx.refresh()
	check(field.hits == 1 and field.live_count() == 1 and fx.drawn_shards == 1 and field.visual_nodes().size() == 1,
		"a real strike removes its sprite and shadow at once")
	var sting := {}
	for entry: Dictionary in fx.bursts():
		if int(entry["kind"]) == Art.Kind.STING:
			sting = entry
	check(spawned(fx, Art.Kind.STING) == stings_before + 1 and not sting.is_empty()
		and (sting["point"] as Vector3).distance_to(spot) < 0.01, "ONE strike accent at the struck shard's floor point")
	# Pause freezes shard ages and sprites.
	var ages := field.remaining_lifetimes()
	arena.toggle_pause()
	await frames(10)
	fx.refresh()
	check(field.remaining_lifetimes() == ages and fx.drawn_shards == field.live_count(), "pause freezes the shards and their sprites")
	arena.toggle_pause()
	# Expiry.
	await physics(steps(ShrapnelField.LIFETIME + 0.2))
	fx.refresh()
	check(field.live_count() == 0 and fx.drawn_shards == 0 and spawned(fx, Art.Kind.STING) == stings_before + 1,
		"expiry: sprites gone, no strike accent")
	# Wall stop: no shard, no sprite.
	arena.combat.clear_transient_actors(null)
	var wall := add_wall(arena, player.global_position + Vector3(2.0, 1.0, 0.0), Vector3(0.4, 2.0, 8.0))
	await physics(2)
	var dropped_before := field.dropped
	fire(arena, Vector3.RIGHT)
	await physics(steps(0.45))
	fx.refresh()
	check(field.dropped == dropped_before and fx.drawn_shards == 0, "a wall stop drops nothing and draws nothing")
	wall.queue_free()
	await physics(2)
	# Replacement cap.
	# 14 triggers x 4 selected pellets = 56 candidate drops (some may stop at a
	# cactus and drop nothing): far more than the 32-shard cap.
	give(arena, &"shrapnel_charge", 2)
	for shot in range(14):
		fire(arena, Vector3.RIGHT.rotated(Vector3.UP, 0.2 * float(shot - 7)))
		await physics(2)
	await physics(steps(0.45))
	fx.refresh()
	check(field.live_count() == ShrapnelField.MAX_SHARDS and field.replaced > 0, "the field keeps its 32-shard cap (%d replaced)" % field.replaced)
	check(fx.drawn_shards == field.live_count() and field.visual_nodes().size() == field.live_count(),
		"replacement: exactly one sprite and one shadow per live shard")
	check(fx.drawn_instances <= Fx.MAX_PROJECTILES + Fx.MAX_SHARDS + Fx.MAX_TRANSIENT, "the renderer buffer bound holds")
	# Secured cancellation clears.
	arena.combat.cancel_pending_effects()
	fx.refresh()
	check(field.live_count() == 0 and fx.drawn_shards == 0, "the secured-finale cancellation clears shards and sprites")
	check(int(arena.shards.model.dropped_total) == drops_before, "shard visuals never create a drop or pickup")


# -------------------------------------------------------------- backpedal --

func _test_backpedal() -> void:
	begin("backpedal")
	var arena: Node = await new_arena(SCATTERGUNNER)
	var player: Node3D = arena.player
	var fx := fx_of(arena)
	give(arena, &"backpedal", 1)
	Input.action_press(&"move_left")
	await physics(3)
	quiet_audio()
	var procs_before: int = player.backpedal_procs
	var dust_before := spawned(fx, Art.Kind.DUST)
	fire(arena, Vector3.RIGHT)
	await physics(1)
	check(int(player.backpedal_procs) == procs_before + 1 and spawned(fx, Art.Kind.DUST) == dust_before + 1,
		"ONE dust accent for the real activation")
	var dust := {}
	for entry: Dictionary in fx.bursts():
		if int(entry["kind"]) == Art.Kind.DUST:
			dust = entry
	check(not dust.is_empty() and Vector2((dust["point"] as Vector3).x - player.global_position.x,
		(dust["point"] as Vector3).z - player.global_position.z).length() < 0.6, "at the player's feet")
	fire(arena, Vector3.RIGHT)
	await physics(2)
	check(int(player.backpedal_procs) == procs_before + 1 and spawned(fx, Art.Kind.DUST) == dust_before + 1,
		"no accent inside the lock, never per step")
	check(played(&"shotgun_blast") == 2 and int(ga.stats["played"]) <= 3, "no new Backpedal sound")
	Input.action_release(&"move_left")
	await physics(2)


# -------------------------------------------------------------- lifecycle --

func _test_lifecycle() -> void:
	begin("lifecycle")
	var arena: Node = await new_arena(SCATTERGUNNER)
	var fx := fx_of(arena)
	fire(arena, Vector3.RIGHT)
	var clock := fx.clock()
	var ages := str(fx.bursts())
	arena.toggle_pause()
	await frames(12)
	check(near(fx.clock(), clock) and str(fx.bursts()) == ages and fx.live_count(Art.Kind.MUZZLE) == 1, "pause freezes the bursts")
	arena.toggle_pause()
	await physics(steps(0.3))
	check(fx.live_count(Art.Kind.MUZZLE) == 0 and fx.clock() > clock, "after resume they finish on the gameplay clock")
	fire(arena, Vector3.RIGHT)
	quiet_audio()
	fx.advance(30.0)
	check(fx.live_count() == 0 and int(ga.stats["played"]) == 0, "a huge step ends bursts silently")
	fire(arena, Vector3.RIGHT)
	var clears := fx.clears
	arena.travel.debug_enabled = true
	var travelled := bool(arena.travel.debug_travel_now(true))
	await frames(8)
	check(travelled and fx.clears > clears and fx.live_count() == 0 and fx.projectile_count() == 0, "area travel leaves no accent or pellet")
	for index in range(240):
		if arena.flow.is_playing():
			break
		await process_frame
	await physics(4)
	fire(arena, Vector3.RIGHT)
	arena.combat.cancel_pending_effects()
	check(fx.live_count() == 0, "the secured-finale cancellation clears the accents")
	fire(arena, Vector3.RIGHT)
	arena.finish_run(false, &"hit")
	await frames(10)
	check(int(arena.flow_state) == FLOW_RESULT and fx.live_count() == 0, "the run result clears them")
	var restarted: Node = await new_arena(SCATTERGUNNER)
	check(not is_instance_valid(fx) and fx_of(restarted) != null and fx_of(restarted).live_count() == 0, "Restart: a fresh, empty renderer")


# ------------------------------------------------------------- saturation --

func _test_saturation() -> void:
	begin("saturation")
	var arena: Node = await new_arena(SCATTERGUNNER)
	var player: Node = arena.player
	var fx := fx_of(arena)
	var applied := PackedStringArray()
	for entry: Array in [[&"extra_pellets", 3], [&"fast_pump", 2], [&"double_blast", 3], [&"breach_shot", 2],
			[&"shrapnel_charge", 3], [&"stopping_power", 3], [&"buckshot", 1], [&"tight_choke", 1], [&"long_shells", 1]]:
		if give(arena, entry[0], entry[1]):
			applied.append(String(entry[0]))
	print("info: saturation build %s" % ", ".join(applied))
	for index in range(30):
		var angle := -0.5 + float(index % 10) * 0.11
		spawn(arena, WALKER, Vector3(cos(angle), 0.0, sin(angle)) * (3.5 + 0.9 * float(index / 10.0)), 400.0)
	await physics(3)
	var requested := [0]
	var count_request := func(_origin: Vector3, _direction: Vector3, _payload: AttackPayload, _critical: bool) -> void:
		requested[0] = int(requested[0]) + 1
	player.shot_requested.connect(count_request)
	var spawned_before: int = arena.combat.bullets_spawned
	var direct_before: int = arena.combat.direct_hits
	var hit_before := spawned(fx, Art.Kind.HIT) + fx.throttled_hits
	var primary_before := muzzles(fx, Art.MUZZLE_PRIMARY)
	var follow_before := muzzles(fx, Art.MUZZLE_FOLLOW)
	var triggers_before: int = player.projectile_triggers
	var blasts_before: int = player.double_blast_count
	var kinds_ok := true
	var shards_ok := true
	for index in range(steps(2.5)):
		if float(player.shot_cooldown) <= 0.0:
			player._perform_attack(Vector3.RIGHT.rotated(Vector3.UP, 0.2 * sin(float(index) * 0.1)))
		await physics_frame
		for kind: int in Fx.BURST_KINDS:
			kinds_ok = kinds_ok and fx.live_count(kind) <= Fx.budget_for(kind)
		fx.refresh()
		shards_ok = shards_ok and fx.drawn_shards == arena.combat.shrapnel.live_count() and arena.combat.shrapnel.live_count() <= 32
	player.shot_requested.disconnect(count_request)
	await physics(steps(0.4))
	var triggers := int(player.projectile_triggers) - triggers_before
	var follow_ups := int(player.double_blast_count) - blasts_before
	print("info: saturation triggers=%d follow_ups=%d pellets=%d contacts=%d shown=%s throttled=%d overflow=%s peak=%d"
		% [triggers, follow_ups, int(requested[0]), int(arena.combat.direct_hits) - direct_before, str(fx.spawned),
		fx.throttled_hits, str(fx.overflowed), fx.peak_transient])
	check(triggers >= 3 and int(arena.combat.bullets_spawned) - spawned_before == int(requested[0]),
		"every requested pellet entered the world (%d triggers, %d pellets)" % [triggers, int(requested[0])])
	check(int(arena.combat.direct_hits) - direct_before == spawned(fx, Art.Kind.HIT) + fx.throttled_hits - hit_before,
		"every real contact was accepted and reported once")
	check(kinds_ok and fx.peak_transient <= Fx.MAX_TRANSIENT, "every burst kind stayed inside its budget (peak %d)" % fx.peak_transient)
	check(fx.peak_projectiles <= Fx.MAX_PROJECTILES and fx.untracked_projectiles == 0, "pellet records bounded, none lost")
	check(muzzles(fx, Art.MUZZLE_PRIMARY) - primary_before == triggers and muzzles(fx, Art.MUZZLE_FOLLOW) - follow_before == follow_ups,
		"exactly one muzzle per real volley (%d primary, %d follow-up)" % [triggers, follow_ups])
	check(shards_ok, "one sprite per live shard throughout, within the 32 cap")
	check(int(arena.combat.impact_collisions_shown) == spawned(fx, Art.Kind.IMPACT)
		and routed(arena, "requested", Art.IMPACT_CUE) <= routed(arena, "events", Art.IMPACT_CUE),
		"impact puffs and cue requests only from confirmed collisions")
	check(fx.throttled_hits > 0 or int(fx.overflowed.get(Art.Kind.HIT, 0)) > 0,
		"the combined build saturated the decoration (throttled or evicted), never a hit")
	check(bullet_cap(arena) == 256 and arena.bullets.get_child_count() <= 256 and int(arena.director.live_enemy_count()) <= 240,
		"bullet and enemy caps unchanged")


# ------------------------------------------------------------- gunslinger --

func _test_gunslinger() -> void:
	begin("gunslinger")
	var arena: Node = await new_arena(GUNSLINGER)
	var fx := fx_of(arena)
	quiet_audio()
	fire(arena, Vector3.RIGHT)
	check(int(arena.combat.pixel_fx.spawned.get(GunArt.Kind.MUZZLE, 0)) == 1 and spawned(fx, Art.Kind.MUZZLE) == 0
		and fx.projectile_count() == 0, "a Gunslinger trigger feeds only its own C1 renderer")
	var owned: bool = arena.bullets.get_child_count() > 0
	for bullet: Node in arena.bullets.get_children():
		owned = owned and bool(bullet.get("pixel_style")) and not bool(bullet.get("scatter_style"))
	check(owned, "Gunslinger bullets stay Gunslinger-styled only")
	check(played(&"gun_shot") == 1 and played(&"shotgun_blast") == 0, "the Gunslinger report is untouched")
	var reaper: Node = await new_arena(REAPER)
	fire(reaper, Vector3.RIGHT)
	await physics(2)
	check(fx_of(reaper).live_count() == 0 and spawned(fx_of(reaper), Art.Kind.MUZZLE) == 0, "a Reaper swing never feeds the renderer")
