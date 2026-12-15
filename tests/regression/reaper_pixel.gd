extends SceneTree

# ---------------------------------------------------------------------------
# REAPER PIXEL regression (Reaper pixel-art pass: Desert Reaper attack VFX + cue routing).
# It exercises the PRODUCTION art module (CPU atlas copy, shader sources,
# shared materials), the run's Reaper renderer (CombatController.reaper_fx),
# real arenas, real Player swings / dashes in real physics steps, the real
# BleedSpread queue and the real BloodTrail. Balance and skill rules stay
# covered by character_balance / character_skill_expansion /
# character_skill_audio (unchanged, independent contracts); here only the
# presentation boundary and that it changes no gameplay fact.
#
#   art         one shared atlas: every cell alpha 0/1, <= 6 colours, closed
#               tinted outline; 2-3 separate drops, a hollow crescent charge,
#               mirrored dust, foot pivots, dark-red blood (no toxic green, no
#               lava body); no shader TIME; shared sector shader / plane and
#               three shared Blood Path stage materials; pure timelines
#   ownership   only the scythe resource (data/weapons/saber.tres) is styled;
#               from_stats is not; Gun / SG never own the stamp; a real swing
#               is stamped and never emits trigger_fired
#   swings      base / Long Reach / Wide Sweep / Whirlwind real swings: the
#               slot holds EXACTLY the swing's centre, reach, half arc, aim;
#               every target's hit == MeleeArc.contains; the slot's node AABB
#               encloses the reach; ONE base sound; frames 0..3 then gone with
#               no extra damage while lingering; an unstyled replay of the
#               identical payload deals identical damage
#   harvest     a TRUE stored charge shows the glyph (none for 2 targets); the
#               consuming swing draws HARVEST + an INSET afterimage, plays
#               harvest_swing INSTEAD of scythe_swing, no second charge cue,
#               identical damage to an unstyled replay
#   bleed       drops only for ACCEPTED primary applications (refused stack and
#               an out-of-reach-height target draw none), one bleed_rend per
#               swing, silent ticks, per-frame drop quota
#   transfer    one bead record per ACCEPTED transfer from the real source to
#               the real recipient, no streak node, conserved schedule, ONE
#               inherited cue, inherited bleed never spreads again
#   dash        start dust at the first real step, path marks ON the actual
#               segments at exact spacing, end dust at the real end (wall
#               included), one sand_step, protection unchanged; Last Harvest's
#               ultimate_dash_step and another weapon's dash feed nothing
#   bloodpath   strips keep the shared mesh and wear the shared stage material
#               of their real remaining time; unchanged caps / lifetime / width;
#               a bend draws one strip per real segment (no chord); damage once
#   soul        ONE pale accent per REAL Soul Harvest activation, only the
#               existing quiet cue, none for an ordinary kill
#   lifecycle   pause freezes, a huge step ends everything silently, travel /
#               secured cancellation / result clear, Restart frees
#   saturation  a crowded Bleeding Edge Whirlwind: identical hits, bleeds and
#               damage with and without the renderer; decoration bounded and
#               throttled; no node per hit; one swing sound and one rend cue
#   boundaries  Gunslinger / Scattergunner renderers untouched; Titan Scythe
#               keeps its enlarged violet MeleeSlash; RNG use unchanged
#
#   HEADLESS-SAFE (no GPU readbacks here; rendered pixels, real quad corners
#   and far-origin coverage live in tests/visual/reaper_pixel_visual.gd):
#   <godot_console.exe> --headless --path . --audio-driver Dummy --fixed-fps 60 \
#       --script res://tests/regression/reaper_pixel.gd
# Prints "SECTION <name>", "FAIL: ..." lines, "SECTION <name> checks=N" and
# "REAPER PIXEL CHECKS=N FAILURES=M sections=K/K"; exits 1 on any failure. All
# four persistence leases are held; the real settings/profile files are
# compared byte-for-byte (SHA-256) at the end.
# ---------------------------------------------------------------------------

const Art := preload("res://scripts/presentation/reaper_pixel_art.gd")
const Fx := preload("res://scripts/presentation/reaper_pixel_fx.gd")
const GunArt := preload("res://scripts/presentation/gunslinger_pixel_art.gd")
const ScatterArt := preload("res://scripts/presentation/scattergunner_pixel_art.gd")
const BloodTrail := preload("res://scripts/combat/blood_trail.gd")
const BleedSpread := preload("res://scripts/combat/bleed_spread.gd")
const EffectQueries := preload("res://scripts/combat/effect_queries.gd")
const ARENA_SCENE := "res://scenes/run/arena.tscn"
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const PISTOL := "res://data/weapons/pistol.tres"
const SHOTGUN := "res://data/weapons/shotgun.tres"
const SABER := "res://data/weapons/saber.tres"
const WALKER := "res://data/enemies/walker.tres"
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
const GUNSLINGER := 0
const REAPER := 1
const SCATTERGUNNER := 2
const FLOW_RESULT := 3
const LAVA_BODY := Color(0.95, 0.38, 0.12)
# Swing probe offsets [distance, degrees from the aim]: inside / near the arc
# edge / outside the arc / beyond the reach for the base 3 m, 120 degrees.
const PROBES := [[2.6, 0.0], [2.0, 52.0], [2.0, 68.0], [3.3, 0.0], [3.9, 0.0], [2.2, 95.0], [1.6, 180.0]]
# Floors = the checks each section makes unconditionally (counted from the
# source below; no padding, no early-return branch skips a counted check).
#   art 2 + 7 kinds + 16; swings 1 + 5 cases x 8 + 5; dash 2 cases x 6 + 2.
const SECTION_MINIMUMS := {"art": 25, "ownership": 7, "swings": 46, "harvest": 10, "bleed": 8, "transfer": 9, "dash": 14,
	"bloodpath": 9, "soul": 5, "lifecycle": 7, "saturation": 9, "boundaries": 8}

var checks := 0
var failures := 0
var section := ""
var section_counts := {}
var captured: Array = []
var trigger_notices: int = 0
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
	await _test_swings()
	await _test_harvest()
	await _test_bleed()
	await _test_transfer()
	await _test_dash()
	await _test_blood_path()
	await _test_soul()
	await _test_lifecycle()
	await _test_saturation()
	await _test_boundaries()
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
	# Stop every voice and the title music, then let streams release.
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
	print("REAPER PIXEL CHECKS=%d FAILURES=%d sections=%d/%d" % [checks, failures, complete, SECTION_MINIMUMS.size()])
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
		arena.set(property, 5151)
	change_scene_to_node(arena)
	await frames(5)
	arena.director.spawning_enabled = false
	arena.run_state.immunity_remaining = 1.0e6
	arena.combat.clear_transient_actors(null)
	await physics(2)
	trigger_notices = 0
	captured.clear()
	arena.player.melee_requested.connect(capture)
	arena.player.trigger_fired.connect(_count_trigger)
	return arena


func capture(origin: Vector3, direction: Vector3, payload: AttackPayload, critical: bool) -> void:
	# Connected AFTER CombatController: the swing is already resolved here.
	captured.append([payload, critical, origin, direction])


func _count_trigger(_origin: Vector3, _direction: Vector3, _payload: AttackPayload) -> void:
	trigger_notices += 1


func fx_of(arena: Node) -> Fx:
	return arena.combat.reaper_fx as Fx


func spawn(arena: Node, offset: Vector3, health_multiplier: float) -> Node3D:
	var hero: Node3D = arena.player
	var enemy: Node3D = arena.director.spawn_definition(load(WALKER), {"health_multiplier": health_multiplier, "xp_reward": 0},
		hero.global_position + offset)
	if enemy != null:
		enemy.set("movement_speed", 0.0)
	return enemy


func give(arena: Node, id: StringName, ranks: int) -> bool:
	var ok := true
	for index in range(ranks):
		ok = bool(arena.player.apply_upgrade(id)) and ok
	return ok


func swing(arena: Node, direction: Vector3) -> Array:
	# One REAL swing through Player._perform_attack (cooldown reset first).
	captured.clear()
	arena.player.shot_cooldown = 0.0
	arena.player._perform_attack(direction)
	return captured[0] if not captured.is_empty() else []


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


func flat(point: Vector3) -> Vector2:
	return Vector2(point.x, point.z)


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


func probe_layout(arena: Node, direction: Vector3, reach_scale: float) -> Array[Node3D]:
	var result: Array[Node3D] = []
	for probe: Array in PROBES:
		var offset := direction.rotated(Vector3.UP, deg_to_rad(float(probe[1]))) * float(probe[0]) * reach_scale
		result.append(spawn(arena, offset, 80.0))
	return result


func unstyled_copy(arena: Node, payload: AttackPayload) -> AttackPayload:
	# The identical snapshot WITHOUT the Reaper stamp (the original MeleeSlash
	# path). harvest_bonus is per swing (never copied by the payload itself).
	var copy := payload.make_boosted(arena.player.get_stats(), false, 0.0)
	copy.shot_style = &""
	copy.harvest_bonus = payload.harvest_bonus
	return copy


func losses(targets: Array[Node3D]) -> PackedFloat64Array:
	var result := PackedFloat64Array()
	for target in targets:
		result.append(health_lost(target) if is_instance_valid(target) else -1.0)
	return result


func same_losses(a: PackedFloat64Array, b: PackedFloat64Array) -> bool:
	if a.size() != b.size():
		return false
	for index in range(a.size()):
		if absf(a[index] - b[index]) > 0.0001:
			return false
	return true


func sector_of(fx: Fx, attack_id: int, variant: int) -> Dictionary:
	for entry: Dictionary in fx.sectors():
		if int(entry["attack_id"]) == attack_id and int(entry["variant"]) == variant:
			return entry
	return {}


func sector_problem(entry: Dictionary, center: Vector3, direction: Vector3, reach: float, arc: float) -> String:
	# "" when the live slot holds EXACTLY the resolved swing's shape.
	if entry.is_empty():
		return "no live slot"
	var aim := Vector3(direction.x, 0.0, direction.z).normalized()
	var u_aim: Vector2 = entry["u_aim"]
	var whirl := arc >= 360.0
	if flat(entry["center"] as Vector3).distance_to(flat(center)) > 0.0001:
		return "centre %s vs %s" % [str(entry["center"]), str(center)]
	if not near(float(entry["u_reach"]), reach) or not near(float(entry["reach"]), reach):
		return "reach %.4f vs %.4f" % [float(entry["u_reach"]), reach]
	if not near(float(entry["u_half_angle"]), deg_to_rad((360.0 if whirl else arc) * 0.5)):
		return "half angle %.5f vs arc %.2f" % [float(entry["u_half_angle"]), arc]
	if u_aim.distance_to(Vector2(aim.x, aim.z)) > 0.0001:
		return "aim %s vs %s" % [str(u_aim), str(aim)]
	if bool(entry["u_whirl"]) != whirl:
		return "whirl flag"
	if not near(float(entry["u_inner"]), Art.inner_radius(reach)) or float(entry["u_extent"]) < reach + 0.1:
		return "inner %.3f / extent %.3f" % [float(entry["u_inner"]), float(entry["u_extent"])]
	var node: MeshInstance3D = entry["node"]
	var box := node.global_transform * node.get_aabb()
	for degrees in [0.0, 90.0, 180.0, 270.0]:
		var point := center + Vector3.RIGHT.rotated(Vector3.UP, deg_to_rad(float(degrees))) * (reach + 0.07)
		if not box.grow(0.001).has_point(Vector3(point.x, box.get_center().y, point.z)):
			return "node bounds %s miss %s" % [str(box), str(point)]
	if not node.visible or absf(node.global_position.y - center.y - Art.SECTOR_LIFT) > 0.0001:
		return "node hidden or not on the floor"
	return ""


func opaque_count(image: Image) -> int:
	var count := 0
	for y in range(image.get_height()):
		for x in range(image.get_width()):
			if image.get_pixel(x, y).a > 0.5:
				count += 1
	return count


func same_color(a: Color, b: Color) -> bool:
	return absf(a.r - b.r) < 0.006 and absf(a.g - b.g) < 0.006 and absf(a.b - b.b) < 0.006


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


func blobs(image: Image, outline: Color) -> int:
	# 4-connected components of the NON-outline opaque texels (drawn shapes).
	var seen := {}
	var count := 0
	for y in range(image.get_height()):
		for x in range(image.get_width()):
			var pixel := image.get_pixel(x, y)
			if pixel.a < 0.5 or same_color(pixel, outline) or seen.has(Vector2i(x, y)):
				continue
			count += 1
			var stack: Array[Vector2i] = [Vector2i(x, y)]
			seen[Vector2i(x, y)] = true
			while not stack.is_empty():
				var at: Vector2i = stack.pop_back()
				for offset: Vector2i in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
					var next := at + offset
					if next.x < 0 or next.y < 0 or next.x >= image.get_width() or next.y >= image.get_height():
						continue
					var other := image.get_pixel(next.x, next.y)
					if other.a < 0.5 or same_color(other, outline) or seen.has(next):
						continue
					seen[next] = true
					stack.append(next)
	return count


func shader_code_without_comments(code: String) -> String:
	var without_blocks := RegEx.create_from_string("(?s)/\\*.*?\\*/").sub(code, " ", true)
	return RegEx.create_from_string("//[^\\n]*").sub(without_blocks, "", true)


func new_records(fx: Fx, seen: Dictionary) -> void:
	# Remember every record by its order id while it is LIVE (short-lived
	# accents are read on the frame they exist, never after they expired).
	for entry: Dictionary in fx.records():
		var order := int(entry["order"])
		if not seen.has(order):
			seen[order] = entry


func by_effect(seen: Dictionary, effect: int) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	var orders := seen.keys()
	orders.sort()
	for order: Variant in orders:
		var entry: Dictionary = seen[order]
		if int(entry["effect"]) == effect:
			result.append(entry)
	return result


# -------------------------------------------------------------------- art --

func _test_art() -> void:
	begin("art")
	var texture := Art.atlas_texture()
	var builds := int(Art.atlas_builds)
	check(Art.atlas_texture() == texture and int(Art.atlas_builds) == builds and builds == 1, "one atlas, built once and shared")
	var image := Art.atlas_image()
	check(image != null and image.get_width() == Art.ATLAS_WIDTH and image.get_height() <= 64,
		"a small atlas (%s)" % (str(image.get_size()) if image != null else "none"))
	for kind: int in [Art.Kind.DROPS, Art.Kind.BEAD, Art.Kind.SPLASH, Art.Kind.DUST, Art.Kind.MOTE, Art.Kind.SOUL, Art.Kind.CHARGE]:
		var problems := PackedStringArray()
		var cells := 0
		var outline: Color = Art.colors_for(kind)[Art.K_OUTLINE]
		for variant in range(Art.variant_count(kind)):
			for frame in range(Art.frame_count(kind)):
				if not Art.has_cell(kind, variant, frame):
					problems.append("missing %d/%d" % [variant, frame])
					continue
				cells += 1
				var problem := cell_problem(Art.cell_image(kind, variant, frame), outline)
				if not problem.is_empty():
					problems.append("%d/%d %s" % [variant, frame, problem])
		check(problems.is_empty() and cells > 0, "kind %d: %d cells are alpha 0/1, <= 6 colours, closed by a tinted outline %s"
			% [kind, cells, str(problems.slice(0, 3))])
	var blood_outline: Color = Art.BLOOD_COLORS[Art.K_OUTLINE]
	var drop_counts := [blobs(Art.cell_image(Art.Kind.DROPS, 0, 1), blood_outline),
		blobs(Art.cell_image(Art.Kind.DROPS, 0, 2), blood_outline)]
	check(int(drop_counts[0]) >= 2 and int(drop_counts[0]) <= 3 and int(drop_counts[1]) >= 2 and int(drop_counts[1]) <= 3,
		"the bleed accent is 2-3 SEPARATE small drops (shapes per frame %s)" % str(drop_counts))
	var drops_box := Art.cell_image(Art.Kind.DROPS, 0, 0).get_used_rect()
	check(drops_box.size.x <= Art.DROPS_SIZE.x and drops_box.size.y <= Art.DROPS_SIZE.y
		and opaque_count(Art.cell_image(Art.Kind.DROPS, 0, 0)) < 40, "the drops are a small sprite, never a blood shower")
	var green := false
	var lava := false
	for color: Color in Art.BLOOD_COLORS:
		green = green or (color.a > 0.0 and color.g > color.r)
		lava = lava or same_color(color, LAVA_BODY)
	check(not green and not lava and Art.BLOOD_COLORS[Art.K_BODY].r > 0.4,
		"Reaper blood is dark red: no toxic green, never the lava body colour")
	var right_image := Art.cell_image(Art.Kind.DUST, Art.SIDE_RIGHT, 1)
	var left_image := Art.cell_image(Art.Kind.DUST, Art.SIDE_LEFT, 1)
	var mirrored := right_image.get_width() == left_image.get_width()
	if mirrored:
		for y in range(right_image.get_height()):
			for x in range(right_image.get_width()):
				if right_image.get_pixel(x, y) != left_image.get_pixel(right_image.get_width() - 1 - x, y):
					mirrored = false
	check(mirrored, "Sand Step dust SIDE_LEFT is the exact mirror of SIDE_RIGHT")
	var dust_entry := Art.cell(Art.Kind.DUST, 0, 0)
	var drops_entry := Art.cell(Art.Kind.DROPS, 0, 0)
	check(dust_entry.size() == 3 and near((dust_entry[1] as Vector2).y, float((dust_entry[0] as Rect2i).size.y))
		and drops_entry.size() == 3 and near((drops_entry[1] as Vector2).y, float((drops_entry[0] as Rect2i).size.y) * 0.5),
		"dust / marks / soul stand on a foot pivot, drops float at the body (centre pivot)")
	var charge := Art.cell_image(Art.Kind.CHARGE, 0, Art.CHARGE_REST)
	check(charge.get_pixel(5, 5).a < 0.5 and charge.get_pixel(2, 5).a > 0.5 and opaque_count(charge) >= 20,
		"the charge glyph is a hollow crescent (bitten centre, solid outer arc)")
	var glint := Art.cell_image(Art.Kind.CHARGE, 0, Art.CHARGE_GLINT)
	check(glint.get_pixel(2, 5) != charge.get_pixel(2, 5) and Art.charge_frame(0.0) == Art.CHARGE_GLINT
		and Art.charge_frame(0.3) == Art.CHARGE_REST and Art.charge_frame(0.75) == Art.charge_frame(0.0),
		"the charge glint is a deterministic function of the fx clock")
	var codes := [shader_code_without_comments(Art.SECTOR_SHADER_CODE), shader_code_without_comments(Art.BAND_SHADER_CODE),
		shader_code_without_comments((Art.upright_material().shader as Shader).code)]
	var timed := false
	for code: String in codes:
		timed = timed or code.contains("TIME")
	check(not timed, "no Reaper shader reads TIME (frames come from the gameplay clock)")
	check(Art.SECTOR_SHADER_CODE.contains("depth_draw_never") and not Art.SECTOR_SHADER_CODE.contains("depth_test_disabled")
		and not Art.BAND_SHADER_CODE.contains("depth_test_disabled"), "ground art keeps the depth test (no global no_depth_test)")
	var made := int(Art.sector_materials_made)
	var first := Art.new_sector_material()
	var second := Art.new_sector_material()
	check(first != second and first.shader == second.shader and first.shader == Art.sector_shader()
		and int(Art.sector_materials_made) == made + 2 and Art.sector_plane() == Art.sector_plane(),
		"slot materials share ONE sector shader and ONE plane")
	var stages := {}
	for stage in range(Art.BAND_STAGES):
		stages[Art.band_material(stage)] = true
	var band_shaders := {}
	for material: Variant in stages:
		band_shaders[(material as ShaderMaterial).shader] = true
	check(stages.size() == 3 and band_shaders.size() == 1 and int(Art.band_builds) == 1
		and BloodTrail.shared_segment_mesh().material == Art.band_material(Art.BAND_ACTIVE),
		"Blood Path: three shared stage materials over one band shader; the shared strip mesh wears ACTIVE")
	check(Art.band_stage(BloodTrail.TRAIL_SECONDS, BloodTrail.TRAIL_SECONDS) == Art.BAND_FRESH
		and Art.band_stage(1.0, BloodTrail.TRAIL_SECONDS) == Art.BAND_ACTIVE and Art.band_stage(0.4, BloodTrail.TRAIL_SECONDS) == Art.BAND_FADING,
		"band stages are a pure function of the segment's remaining active time")
	check(near(Art.sector_seconds(Art.SWING_NORMAL, false), 0.2) and near(Art.sector_seconds(Art.SWING_NORMAL, true), 0.26)
		and near(Art.sector_seconds(Art.SWING_AFTER, false), 0.15) and Art.sector_seconds(Art.SWING_AFTER, false) < Art.sector_seconds(Art.SWING_NORMAL, false),
		"swing 0.2 s, Whirlwind 0.26 s (the old slash fades), the afterimage is very short")
	check(Art.frame_at(Art.sector_timeline(Art.SWING_NORMAL, false), 0.0) == 0
		and Art.frame_at(Art.sector_timeline(Art.SWING_NORMAL, false), 0.21) == -1
		and Art.frame_at(Art.effect_timeline(Art.Effect.TRANSFER), Art.effect_seconds(Art.Effect.TRANSFER) + 0.001) == -1,
		"frame 0 shows the full sector the moment it resolves; every timeline ends")
	check(Art.after_reach(3.0) < 3.0 and Art.after_reach(3.0) > Art.inner_radius(3.0) and Art.after_reach(4.6) < 4.6,
		"the Harvest afterimage is an INSET copy, never outside the real sector")
	var sector_lava := false
	for color: Color in Art.SECTOR_COLORS:
		sector_lava = sector_lava or same_color(color, LAVA_BODY) or color.g > color.r + 0.25
	check(not sector_lava and Art.SECTOR_COLORS[4].r > 0.9 and Art.SECTOR_COLORS[0].r < 0.2,
		"the scythe sector: pale rim, dark tinted outline, no lava / poison tone")


# -------------------------------------------------------------- ownership --

func _test_ownership() -> void:
	begin("ownership")
	check(Art.style_for_weapon(load(SABER)) == Art.STYLE_ID and Art.style_for_weapon(load(PISTOL)) == &""
		and Art.style_for_weapon(load(SHOTGUN)) == &"" and Art.style_for_weapon(null) == &"",
		"only the scythe resource (data/weapons/saber.tres) is Reaper-styled")
	var plain := AttackPayload.from_stats(WeaponStats.new())
	check(plain.shot_style == &"" and not Art.owns(plain), "a payload built without a Player swing keeps the old slash")
	plain.shot_style = Art.STYLE_ID
	check(Art.owns(plain) and not GunArt.owns(plain) and not ScatterArt.owns(plain),
		"the Reaper stamp never feeds the Gunslinger or Scattergunner looks")
	var arena: Node = await new_arena(REAPER)
	var fx := fx_of(arena)
	check(fx != null and fx.get_parent() == arena.combat and fx.sector_nodes().size() == Fx.SECTOR_SLOTS,
		"the run owns ONE Reaper renderer with %d prewarmed slots" % Fx.SECTOR_SLOTS)
	var entry := swing(arena, Vector3.RIGHT)
	var payload: AttackPayload = entry[0] if not entry.is_empty() else null
	check(payload != null and Art.owns(payload) and int(arena.combat.reaper_swings_shown) == 1
		and int(arena.combat.legacy_slashes) == 0, "a real scythe swing is stamped and drawn by the pixel renderer")
	check(trigger_notices == 0, "a swing never emits trigger_fired (primary projectile triggers only)")
	var materials := {}
	for node: MeshInstance3D in fx.sector_nodes():
		materials[node.material_override] = true
	check(materials.size() == Fx.SECTOR_SLOTS and int(Art.atlas_builds) == 1,
		"slot materials were made once at setup; the atlas is not rebuilt per run")


# ----------------------------------------------------------------- swings --

func _swing_case(arena: Node, label: String, direction: Vector3, whirl: bool) -> void:
	# One real swing against the probe layout (scaled to the current reach).
	var hero: Node3D = arena.player
	var fx := fx_of(arena)
	var stats: WeaponStats = hero.get_stats()
	arena.combat.clear_transient_actors(null)
	var scale_value := stats.melee_reach / 3.0
	var targets := probe_layout(arena, direction, scale_value)
	await physics(2)
	if whirl:
		hero.set("swing_counter", stats.whirlwind_every - 1)
	quiet_audio()
	var effects_before: int = arena.effects.get_child_count()
	var entry := swing(arena, direction)
	var payload: AttackPayload = entry[0] if not entry.is_empty() else null
	var center := hero.global_position
	check(payload != null and payload.is_whirlwind == whirl, "%s: the real swing resolved (whirlwind %s)" % [label, str(whirl)])
	if payload == null:
		return
	var arc := 360.0 if payload.is_whirlwind else payload.arc_degrees
	var slot := sector_of(fx, payload.attack_id, Art.SWING_NORMAL)
	var problem := sector_problem(slot, center, direction, payload.reach, arc)
	check(problem.is_empty(), "%s: the slot holds exactly the swing's centre / reach %.2f / arc %.1f / aim (%s)"
		% [label, payload.reach, arc, problem])
	var agree := 0
	var hits := 0
	for target in targets:
		var inside := MeleeArc.contains(center, direction, target.global_position, payload.reach, arc,
			float(target.call("get_hit_radius_bonus")))
		var hit := health_lost(target) > 0.0
		if inside == hit:
			agree += 1
		if hit:
			hits += 1
	check(agree == targets.size() and hits >= 1, "%s: every probe's hit equals MeleeArc.contains (%d/%d agree, %d hit)"
		% [label, agree, targets.size(), hits])
	var cue := &"whirlwind" if whirl else &"scythe_swing"
	check(played(cue) == 1 and played(&"whirlwind" if not whirl else &"scythe_swing") == 0 and played(&"harvest_swing") == 0,
		"%s: ONE %s report for the swing" % [label, cue])
	check(int(arena.effects.get_child_count()) == effects_before and int(slot.get("u_frame", -1)) == 0,
		"%s: no node created for the swing; the full frame 0 is live the moment damage resolves" % label)
	var frames_seen := {}
	var right_after := losses(targets)
	for index in range(steps(0.4)):
		await physics_frame
		var live := sector_of(fx, payload.attack_id, Art.SWING_NORMAL)
		if not live.is_empty():
			frames_seen[int(live["u_frame"])] = true
	check(frames_seen.has(1) and frames_seen.has(2) and frames_seen.has(3) and sector_of(fx, payload.attack_id, Art.SWING_NORMAL).is_empty(),
		"%s: frames 1..3 on the gameplay clock, then the slot is free (%s)" % [label, str(frames_seen.keys())])
	check(same_losses(right_after, losses(targets)), "%s: lingering in the drawn sector adds no hit" % label)
	# A/B: the identical snapshot without the stamp, against identical targets.
	arena.combat.clear_transient_actors(null)
	var replay_targets := probe_layout(arena, direction, scale_value)
	await physics(2)
	var legacy_before: int = arena.combat.legacy_slashes
	arena.combat.perform_melee(entry[2], direction, unstyled_copy(arena, payload), bool(entry[1]))
	check(same_losses(right_after, losses(replay_targets)) and int(arena.combat.legacy_slashes) == legacy_before + 1,
		"%s: an unstyled replay of the identical payload deals identical damage (%s)" % [label, str(right_after)])


func _test_swings() -> void:
	begin("swings")
	var arena: Node = await new_arena(REAPER)
	var stats: WeaponStats = arena.player.get_stats()
	check(near(stats.melee_reach, 3.0) and near(stats.arc_degrees, 120.0), "base scythe 3 m / 120 degrees (live data)")
	await _swing_case(arena, "base", Vector3.RIGHT, false)
	await _swing_case(arena, "base-diagonal", Vector3(1.0, 0.0, 0.37).normalized(), false)
	check(give(arena, &"long_reach", 3), "Long Reach applies")
	stats = arena.player.get_stats()
	check(stats.melee_reach > 3.0 and stats.melee_reach <= 4.6, "Long Reach grows the real reach (%.2f, cap 4.6)" % stats.melee_reach)
	await _swing_case(arena, "long-reach", Vector3(-0.6, 0.0, 0.8).normalized(), false)
	check(give(arena, &"wide_sweep", 3), "Wide Sweep applies")
	stats = arena.player.get_stats()
	check(stats.arc_degrees > 120.0 and stats.arc_degrees <= 200.0, "Wide Sweep widens the real arc (%.1f, cap 200)" % stats.arc_degrees)
	await _swing_case(arena, "wide-sweep", Vector3.BACK, false)
	check(give(arena, &"whirlwind", 1), "Whirlwind applies")
	await _swing_case(arena, "whirlwind", Vector3.LEFT, true)


# ---------------------------------------------------------------- harvest --

func _test_harvest() -> void:
	begin("harvest")
	var arena: Node = await new_arena(REAPER)
	var hero: Node3D = arena.player
	var fx := fx_of(arena)
	check(give(arena, &"harvest_swing", 1), "Harvest Swing applies")
	# Two targets: no charge, no glyph.
	for offset in [Vector3(2.0, 0.0, 0.3), Vector3(2.2, 0.0, -0.4)]:
		spawn(arena, offset, 80.0)
	await physics(2)
	quiet_audio()
	swing(arena, Vector3.RIGHT)
	await physics(2)
	check(not bool(hero.get("harvest_ready")) and not fx.charge_shown() and played(&"harvest_charge") == 0,
		"a 2-target swing stores nothing and shows no charge glyph")
	arena.combat.clear_transient_actors(null)
	for offset in [Vector3(2.0, 0.0, 0.3), Vector3(2.2, 0.0, -0.4), Vector3(2.4, 0.0, 0.9)]:
		spawn(arena, offset, 80.0)
	await physics(steps(0.7))
	quiet_audio()
	swing(arena, Vector3.RIGHT)
	await physics(2)
	check(bool(hero.get("harvest_ready")) and fx.charge_shown() and played(&"harvest_charge") == 1,
		"a 3-target swing stores ONE true charge: one harvest_charge cue and the glyph")
	await physics(steps(0.7))
	arena.combat.clear_transient_actors(null)
	var targets: Array[Node3D] = []
	for offset in [Vector3(2.0, 0.0, 0.3), Vector3(2.2, 0.0, -0.4), Vector3(2.4, 0.0, 0.9)]:
		targets.append(spawn(arena, offset, 80.0))
	await physics(2)
	quiet_audio()
	var empowered_before := int(hero.get("harvest_swings_empowered"))
	var entry := swing(arena, Vector3.RIGHT)
	var payload: AttackPayload = entry[0] if not entry.is_empty() else null
	check(payload != null and payload.harvest_bonus > 0.0 and int(hero.get("harvest_swings_empowered")) == empowered_before + 1,
		"the next real swing CONSUMES the charge")
	if payload == null:
		return
	var main := sector_of(fx, payload.attack_id, Art.SWING_HARVEST)
	var after := sector_of(fx, payload.attack_id, Art.SWING_AFTER)
	check(sector_problem(main, hero.global_position, Vector3.RIGHT, payload.reach, payload.arc_degrees).is_empty(),
		"the consumed swing draws its exact sector with the stronger HARVEST edge")
	check(not after.is_empty() and float(after["u_reach"]) < payload.reach and float(after["u_reach"]) > float(after["u_inner"])
		and near(float(after["u_half_angle"]), float(main.get("u_half_angle", -1.0)))
		and flat(after["center"] as Vector3).distance_to(flat(main.get("center", Vector3.INF) as Vector3)) < 0.0001,
		"plus ONE short INSET afterimage inside the real sector (reach %.2f < %.2f)" % [float(after.get("u_reach", -1.0)), payload.reach])
	check(played(&"harvest_swing") == 1 and played(&"scythe_swing") == 0 and played(&"harvest_charge") == 0,
		"harvest_swing REPLACES the ordinary report (one swing report, no second charge cue)")
	var right_after := losses(targets)
	await physics(steps(0.25))
	check(sector_of(fx, payload.attack_id, Art.SWING_AFTER).is_empty() and not fx.charge_shown(),
		"the afterimage is gone within 0.25 s and the glyph left with the charge")
	check(same_losses(right_after, losses(targets)), "the afterimage adds no hit")
	arena.combat.clear_transient_actors(null)
	var replay: Array[Node3D] = []
	for offset in [Vector3(2.0, 0.0, 0.3), Vector3(2.2, 0.0, -0.4), Vector3(2.4, 0.0, 0.9)]:
		replay.append(spawn(arena, offset, 80.0))
	await physics(2)
	arena.combat.perform_melee(entry[2], Vector3.RIGHT, unstyled_copy(arena, payload), bool(entry[1]))
	check(same_losses(right_after, losses(replay)), "an unstyled replay of the consumed swing deals identical damage %s" % str(right_after))


# ------------------------------------------------------------------ bleed --

func _test_bleed() -> void:
	begin("bleed")
	var arena: Node = await new_arena(REAPER)
	var fx := fx_of(arena)
	check(give(arena, &"sharpened_edge", 1) and give(arena, &"bleeding_edge", 1), "Sharpened Edge 1 and Bleeding Edge 1 apply")
	var targets: Array[Node3D] = [spawn(arena, Vector3(2.0, 0.0, 0.0), 80.0), spawn(arena, Vector3(1.8, 0.0, 1.0), 80.0),
		spawn(arena, Vector3(1.8, 0.0, -1.0), 80.0)]
	var raised := spawn(arena, Vector3(2.4, 0.0, 0.5), 80.0)
	await physics(2)
	raised.global_position += Vector3.UP * 1.5
	quiet_audio()
	var accepted_before: int = arena.combat.bleed_applications_accepted
	var drops_before := int(fx.spawned.get(Art.Effect.DROPS, 0)) + fx.throttled_bleeds
	var seen := {}
	swing(arena, Vector3.RIGHT)
	new_records(fx, seen)
	var accepted: int = int(arena.combat.bleed_applications_accepted) - accepted_before
	var drops := by_effect(seen, Art.Effect.DROPS)
	check(accepted == 3 and int(fx.spawned.get(Art.Effect.DROPS, 0)) + fx.throttled_bleeds - drops_before == accepted,
		"one drop accent per ACCEPTED primary application (%d accepted)" % accepted)
	var at_targets := 0
	for drop in drops:
		for target in targets:
			if flat(drop["point"] as Vector3).distance_to(flat(target.global_position)) < 0.05:
				at_targets += 1
	var at_raised := 0
	for drop in drops:
		if flat(drop["point"] as Vector3).distance_to(flat(raised.global_position)) < 0.3:
			at_raised += 1
	check(at_targets == drops.size() and at_raised == 0 and near(health_lost(raised), 0.0),
		"drops stand on the accepted targets; the out-of-height target takes nothing and shows nothing")
	check(routed(arena, "requested", &"bleed_rend") == 1 and routed(arena, "events", &"bleed_rend") == 1,
		"ONE bleed_rend for the swing (never one per target)")
	var drops_after := int(fx.spawned.get(Art.Effect.DROPS, 0))
	var ticked_before := float(targets[0].get("bleed_damage_taken"))
	await physics(steps(1.2))
	check(float(targets[0].get("bleed_damage_taken")) > ticked_before and played(&"bleed_tick") == 0
		and routed(arena, "requested", &"bleed_rend") == 1 and int(fx.spawned.get(Art.Effect.DROPS, 0)) == drops_after,
		"bleed ticks deal damage silently and draw nothing (ticks stay proc / sound free)")
	# A refused application at the stack cap draws nothing.
	var entry := swing(arena, Vector3.RIGHT)
	var payload: AttackPayload = entry[0] if not entry.is_empty() else null
	var silent_before: int = arena.combat.bleed_applications_silent
	accepted_before = arena.combat.bleed_applications_accepted
	drops_before = int(fx.spawned.get(Art.Effect.DROPS, 0)) + fx.throttled_bleeds
	if payload != null:
		for index in range(payload.bleed_stacks + 1):
			arena.combat.perform_melee(entry[2], Vector3.RIGHT, payload, false)
	var silent: int = int(arena.combat.bleed_applications_silent) - silent_before
	accepted = int(arena.combat.bleed_applications_accepted) - accepted_before
	check(payload != null and silent >= 1 and int(fx.spawned.get(Art.Effect.DROPS, 0)) + fx.throttled_bleeds - drops_before == accepted,
		"refused applications at the stack cap draw no drops (%d refused, %d accepted)" % [silent, accepted])
	check(fx.live_count(Art.Effect.DROPS) <= Fx.DROP_BUDGET and fx.throttled_bleeds >= 0,
		"live drop records stay inside their budget (%d)" % fx.live_count(Art.Effect.DROPS))
	# Renderer quota (direct notices in one fresh physics frame).
	await physics(1)
	var before := int(fx.spawned.get(Art.Effect.DROPS, 0))
	var throttled := fx.throttled_bleeds
	for index in range(8):
		fx.spawn_bleed(Vector3(0.0, 0.0, float(index)))
	check(int(fx.spawned.get(Art.Effect.DROPS, 0)) - before == Fx.BLEEDS_PER_FRAME and fx.throttled_bleeds - throttled == 8 - Fx.BLEEDS_PER_FRAME,
		"exactly %d new drop accents per physics frame; the rest are counted, never queued" % Fx.BLEEDS_PER_FRAME)


# --------------------------------------------------------------- transfer --

func _test_transfer() -> void:
	begin("transfer")
	var arena: Node = await new_arena(REAPER)
	var fx := fx_of(arena)
	var spread: BleedSpread = arena.combat.bleed_spread
	give(arena, &"sharpened_edge", 1)
	check(give(arena, &"bleeding_edge", 1), "Bleeding Edge 1 (one spread target) applies")
	check(BleedSpread.MAX_PENDING == 32 and BleedSpread.MAX_TRANSFERS_PER_STEP == 6 and BleedSpread.MAX_TARGETS == 3,
		"the spread queue limits are unchanged (32 pending, 6 transfers per step, 3 targets)")
	# The source stands in the swing (+Z); the recipient 2.6 m away, outside the arc.
	var source := spawn(arena, Vector3(0.0, 0.0, 2.0), 80.0)
	var recipient := spawn(arena, Vector3(2.5, 0.0, 2.7), 80.0)
	await physics(2)
	swing(arena, Vector3.BACK)
	check(bool(source.call("has_primary_bleed")) and near(health_lost(recipient), 0.0), "the source bleeds, the recipient is untouched")
	# Fixture staging: the source's next primary tick kills it.
	source.set("health", 0.001)
	var death_at: Array[Vector3] = []
	source.connect(&"defeated", func(enemy: Node3D) -> void: death_at.append(enemy.global_position))
	var transfers_before := spread.transfers
	var noted_before: int = arena.combat.reaper_transfers_noted
	quiet_audio()
	var seen := {}
	for index in range(steps(1.0)):
		await physics_frame
		new_records(fx, seen)
		if spread.transfers > transfers_before:
			break
	var transfers := spread.transfers - transfers_before
	var beads := by_effect(seen, Art.Effect.TRANSFER)
	check(transfers == 1 and beads.size() == 1 and int(arena.combat.reaper_transfers_noted) - noted_before == 1,
		"ONE accepted transfer -> ONE bead record (%d transfers, %d records)" % [transfers, beads.size()])
	var bead: Dictionary = beads[0] if not beads.is_empty() else {}
	check(not bead.is_empty() and death_at.size() == 1 and flat(bead["point"] as Vector3).distance_to(flat(death_at[0])) < 0.05
		and flat(bead["target"] as Vector3).distance_to(flat(recipient.global_position)) < 0.05,
		"the beads run from the real source death position to the real recipient")
	var streaks := 0
	for child in arena.effects.get_children():
		if String(child.name).begins_with("BleedTransfer"):
			streaks += 1
	check(streaks == 0, "the observer replaces the old streak node (no node per transfer)")
	var inherited_total := 0.0
	for item: Dictionary in recipient.get("inherited_bleed"):
		for value in (item["schedule"] as PackedFloat64Array):
			inherited_total += value
	check(near(spread.damage_transferred, inherited_total, 0.0001)
		and near(spread.damage_queued, spread.damage_transferred + spread.damage_aged_out, 0.0001),
		"conservation: the recipient holds exactly the transferred schedule (%.4f), queued = transferred + aged out" % inherited_total)
	check(routed(arena, "requested", &"bleed_rend_inherited") == 1, "ONE quiet inherited cue for the step")
	# Inherited bleed never spreads again.
	var requested_before := spread.requested
	recipient.set("health", 0.001)
	for index in range(steps(1.2)):
		await physics_frame
		if bool(recipient.get("is_dead")):
			break
	await physics(3)
	check(bool(recipient.get("is_dead")) and spread.requested == requested_before and spread.transfers == transfers_before + 1,
		"an inherited-bleed death enqueues nothing and transfers nothing")


# ------------------------------------------------------------------- dash --

var dash_steps: Array = []


func record_dash_step(_dash_id: int, from: Vector3, to: Vector3) -> void:
	dash_steps.append([from, to])


func path_length(path: Array) -> float:
	var total := 0.0
	for leg: Array in path:
		total += flat(leg[0] as Vector3).distance_to(flat(leg[1] as Vector3))
	return total


func along_path(path: Array, point: Vector3) -> float:
	# Distance along the ACTUAL dash steps to `point`, or -1 when it lies on none.
	var travelled := 0.0
	for leg: Array in path:
		var a: Vector3 = leg[0]
		var b: Vector3 = leg[1]
		if EffectQueries.flat_distance_to_segment(point, a, b) < 0.0005:
			return travelled + flat(a).distance_to(flat(point))
		travelled += flat(a).distance_to(flat(b))
	return -1.0


func _dash_case(arena: Node, label: String, wall: bool) -> void:
	var hero: Node3D = arena.player
	var fx := fx_of(arena)
	dash_steps.clear()
	var start := hero.global_position
	var blocker: StaticBody3D = null
	if wall:
		blocker = add_wall(arena, start + Vector3(3.3, 1.0, 0.0), Vector3(0.4, 2.0, 6.0))
		await physics(2)
	hero.set("dash_cooldown_remaining", 0.0)
	quiet_audio()
	var seen := {}
	var protected_seen := false
	check(bool(hero.call("request_dash", Vector3.RIGHT)), "%s: Sand Step starts" % label)
	for index in range(steps(0.45)):
		await physics_frame
		new_records(fx, seen)
		protected_seen = protected_seen or bool(hero.call("is_contact_protected"))
	var dust := by_effect(seen, Art.Effect.DUST)
	var marks := by_effect(seen, Art.Effect.MOTE)
	var travel := path_length(dash_steps)
	var first: Array = dash_steps[0] if not dash_steps.is_empty() else [Vector3.INF, Vector3.INF]
	var last: Array = dash_steps[dash_steps.size() - 1] if not dash_steps.is_empty() else [Vector3.INF, Vector3.INF]
	print("info: %s steps=%d travel=%.3f dust=%d marks=%d" % [label, dash_steps.size(), travel, dust.size(), marks.size()])
	check(dust.size() == 2 and flat(dust[0]["point"] as Vector3).distance_to(flat(first[0] as Vector3)) < 0.0001
		and flat(dust[1]["point"] as Vector3).distance_to(flat(last[1] as Vector3)) < 0.0001,
		"%s: ONE start puff at the first real step and ONE end puff at the real end" % label)
	var expected_marks := mini(Fx.MOTES_PER_DASH, floori(travel / Fx.MOTE_SPACING + 0.0001))
	var spaced := marks.size() == expected_marks
	for index in range(marks.size()):
		spaced = spaced and near(along_path(dash_steps, marks[index]["point"] as Vector3), Fx.MOTE_SPACING * float(index + 1), 0.001)
	check(spaced, "%s: %d path marks ON the actual segments every %.1f m (%d expected)" % [label, marks.size(), Fx.MOTE_SPACING,
		expected_marks])
	check(played(&"sand_step") == 1 and dash_steps.size() >= 3, "%s: ONE sand_step for %d dash steps (never per step)" % [label,
		dash_steps.size()])
	check(protected_seen and not fx.dash_open(), "%s: contact protection unchanged; the dash closed" % label)
	if wall:
		check(travel < 3.2 and (last[1] as Vector3).x < start.x + 3.1, "%s: the wall stopped the dash (%.2f m); the end puff is in front of it"
			% [label, travel])
	else:
		check(travel > 3.0 and travel <= (hero.get_stats() as WeaponStats).dash_distance + 0.01,
			"%s: the dash travelled freely (%.2f of %.2f m)" % [label, travel, (hero.get_stats() as WeaponStats).dash_distance])
	if blocker != null:
		blocker.queue_free()
	await physics(steps(0.3))


func _test_dash() -> void:
	begin("dash")
	var arena: Node = await new_arena(REAPER)
	var hero: Node3D = arena.player
	var fx := fx_of(arena)
	hero.connect(&"dash_step", record_dash_step)
	await _dash_case(arena, "open", false)
	hero.global_position = hero.global_position + Vector3(-4.5, 0.0, 4.0)
	await physics(4)
	await _dash_case(arena, "wall", true)
	var seen_before := fx.dash_steps_seen
	var records_before := fx.live_count()
	hero.emit_signal(&"ultimate_dash_step", hero.global_position, hero.global_position + Vector3.RIGHT)
	check(fx.dash_steps_seen == seen_before and fx.live_count() == records_before,
		"Last Harvest's ultimate_dash_step feeds no Sand Step dust")
	var scatter: Node = await new_arena(SCATTERGUNNER)
	var other := fx_of(scatter)
	other.note_dash_step(7, Vector3.ZERO, Vector3.RIGHT)
	check(other.live_count() == 0 and other.dash_steps_seen == 0, "another character's dash notice draws nothing")


# -------------------------------------------------------------- bloodpath --

func _strips_follow(trail: BloodTrail) -> bool:
	var strips := trail.visual_nodes()
	var segments := trail.all_segments()
	if strips.size() != segments.size():
		return false
	for index in range(strips.size()):
		var a: Vector3 = segments[index][0]
		var b: Vector3 = segments[index][1]
		var span := Vector3(b.x - a.x, 0.0, b.z - a.z)
		var strip := strips[index]
		if flat(strip.global_position).distance_to(flat((a + b) * 0.5)) > 0.02:
			return false
		if absf(strip.global_transform.basis.z.length() - maxf(span.length(), BloodTrail.MIN_VISUAL_LENGTH)) > 0.01:
			return false
	return true


func _stages_match(trail: BloodTrail) -> bool:
	# Every strip wears the shared stage material of its segment's REAL
	# remaining time (visual_nodes and remaining_lifetimes walk the same order).
	var strips := trail.visual_nodes()
	var remaining := trail.remaining_lifetimes()
	if strips.size() != remaining.size() or strips.is_empty():
		return false
	for index in range(strips.size()):
		if strips[index].mesh != BloodTrail.shared_segment_mesh():
			return false
		if strips[index].material_override != Art.band_material(Art.band_stage(remaining[index], BloodTrail.TRAIL_SECONDS)):
			return false
	return true


func _test_blood_path() -> void:
	begin("bloodpath")
	check(BloodTrail.MAX_SEGMENTS == 24 and BloodTrail.MAX_SEGMENTS_PER_DASH == 12 and near(BloodTrail.TRAIL_SECONDS, 2.0)
		and near(BloodTrail.TRAIL_WIDTH, 0.9) and BloodTrail.MAX_HITS_PER_DASH == 64,
		"Blood Path model constants unchanged (24 / 12 segments, 2 s, 0.9 m, 64 hits)")
	var arena: Node = await new_arena(REAPER)
	var hero: Node3D = arena.player
	var trail: BloodTrail = arena.combat.blood_trail
	check(give(arena, &"sharpened_edge", 1) and give(arena, &"bleeding_edge", 1) and give(arena, &"blood_path", 1),
		"Sharpened Edge 1, Bleeding Edge 1, Blood Path 1 apply")
	var bleeder := spawn(arena, Vector3(2.0, 0.0, 0.0), 80.0)
	var beside := spawn(arena, Vector3(3.6, 0.0, 0.55), 80.0)
	await physics(2)
	swing(arena, Vector3(1.0, 0.0, -0.6).normalized())
	await physics(2)
	check(bool(bleeder.call("has_active_bleed")) and near(health_lost(beside), 0.0), "the bleeder bleeds, the bystander is untouched")
	hero.set("dash_cooldown_remaining", 0.0)
	var dash_ok := bool(hero.call("request_dash", Vector3.RIGHT))
	var dash_id := int(hero.get("current_dash_id"))
	var staged := true
	for index in range(steps(0.3)):
		await physics_frame
		if trail.segment_count() > 0:
			staged = staged and _stages_match(trail)
	check(dash_ok and trail.activations == 1 and trail.is_active(dash_id) and _strips_follow(trail),
		"the dash through the bleeder activates the trail; every strip lies along its real segment")
	check(staged, "every live strip wore the shared stage material of its real remaining time")
	var stats: WeaponStats = hero.get_stats()
	var per_dash := stats.blood_path_fraction * stats.reference_volley()
	var hit_once := health_lost(beside)
	await physics(steps(0.6))
	check(per_dash > 0.0 and near(hit_once, per_dash) and near(health_lost(beside), hit_once),
		"the bystander in the band takes the dash's trail damage exactly once (%.3f of %.3f), still inside 0.6 s later"
		% [health_lost(beside), per_dash])
	var fading := false
	var gone_at := -1
	for index in range(steps(2.2)):
		await physics_frame
		if trail.segment_count() > 0 and _stages_match(trail):
			var lifetimes := trail.remaining_lifetimes()
			fading = fading or (lifetimes.size() > 0 and lifetimes[0] <= Art.BAND_FADING_SECONDS)
		if trail.segment_count() == 0 and gone_at < 0:
			gone_at = index
	check(fading and gone_at >= 0 and trail.visual_nodes().is_empty(), "the band fades in its last 0.5 s and is gone with its segments")
	# A bend (model level, steps fed through CombatController.on_dash_step as
	# the Player does): two segments, one strip each, never a chord.
	# The bleeder sits on the FIRST leg (the trail starts at it), the bend
	# 1 m further on: the chord from the trail start to the end is 1.80 m.
	swing(arena, (bleeder.global_position - hero.global_position).normalized())
	await physics(2)
	var on_leg := Vector3(bleeder.global_position.x, hero.global_position.y, bleeder.global_position.z)
	var a := on_leg + Vector3(-1.0, 0.0, 0.0)
	var corner := on_leg + Vector3(1.0, 0.0, 0.0)
	var c := corner + Vector3(0.0, 0.0, 1.5)
	arena.combat.on_dash_step(9001, a, corner)
	arena.combat.on_dash_step(9001, corner, c)
	var bent: Array = trail.segments_of(9001)
	var longest := 0.0
	for strip in trail.visual_nodes():
		longest = maxf(longest, strip.global_transform.basis.z.length())
	check(bool(bleeder.call("has_active_bleed")) and bent.size() == 2 and _strips_follow(trail) and longest <= 1.51
		and _stages_match(trail), "a bend draws one strip per real segment (%d; longest %.2f m, never the 1.80 m chord)"
		% [bent.size(), longest])
	trail.clear()
	check(trail.visual_nodes().is_empty() and trail.segment_count() == 0, "clear() leaves no strip")


# ------------------------------------------------------------------- soul --

func _test_soul() -> void:
	begin("soul")
	var arena: Node = await new_arena(REAPER)
	var hero: Node3D = arena.player
	var fx := fx_of(arena)
	check(give(arena, &"heavy_slash", 1), "Soul Harvest (heavy_slash) applies")
	var every := int((hero.get_stats() as WeaponStats).soul_harvest_every)
	spawn(arena, Vector3(2.0, 0.0, 0.0), 0.01)
	await physics(2)
	quiet_audio()
	var seen := {}
	var procs_before := int(hero.get("soul_procs"))
	swing(arena, Vector3.RIGHT)
	for index in range(steps(0.2)):
		await physics_frame
		new_records(fx, seen)
	check(int(hero.get("soul_procs")) == procs_before and by_effect(seen, Art.Effect.SOUL).is_empty(),
		"an ordinary scythe kill (1 of %d) shows no Soul accent" % every)
	hero.set("soul_kill_counter", every - 1)
	spawn(arena, Vector3(2.0, 0.0, 0.4), 0.01)
	await physics(steps(0.7))
	quiet_audio()
	swing(arena, Vector3.RIGHT)
	for index in range(steps(0.2)):
		await physics_frame
		new_records(fx, seen)
	var souls := by_effect(seen, Art.Effect.SOUL)
	check(int(hero.get("soul_procs")) == procs_before + 1 and souls.size() == 1,
		"ONE pale accent for ONE real Soul Harvest activation (%d)" % souls.size())
	check(souls.size() == 1 and flat(souls[0]["point"] as Vector3).distance_to(flat(hero.global_position)) < 0.3,
		"it stands at the player's feet")
	check(played(&"sand_step_ready") == 1 and played(&"harvest_charge") == 0 and played(&"bleed_rend") == 0,
		"only the existing quiet Soul feedback plays (no new proc sound)")


# -------------------------------------------------------------- lifecycle --

func _test_lifecycle() -> void:
	begin("lifecycle")
	var arena: Node = await new_arena(REAPER)
	var fx := fx_of(arena)
	give(arena, &"sharpened_edge", 1)
	give(arena, &"bleeding_edge", 1)
	spawn(arena, Vector3(2.0, 0.0, 0.0), 80.0)
	await physics(2)
	swing(arena, Vector3.RIGHT)
	var clock := fx.clock()
	var state := str(fx.sectors().map(func(entry: Dictionary) -> Array: return [entry["age"], entry["u_frame"]])) + str(fx.records())
	arena.toggle_pause()
	await frames(12)
	var frozen := str(fx.sectors().map(func(entry: Dictionary) -> Array: return [entry["age"], entry["u_frame"]])) + str(fx.records())
	check(near(fx.clock(), clock) and frozen == state and fx.live_sectors() == 1, "pause freezes the sector and the accents")
	arena.toggle_pause()
	await physics(steps(0.35))
	check(fx.live_sectors() == 0 and fx.clock() > clock, "after resume they finish on the gameplay clock")
	swing(arena, Vector3.RIGHT)
	quiet_audio()
	fx.advance(30.0)
	check(fx.live_sectors() == 0 and fx.live_count() == 0 and int(ga.stats["played"]) == 0, "a huge step ends everything silently")
	swing(arena, Vector3.RIGHT)
	var clears := fx.clears
	arena.travel.debug_enabled = true
	var travelled := bool(arena.travel.debug_travel_now(true))
	await frames(8)
	check(travelled and fx.clears > clears and fx.live_sectors() == 0 and fx.live_count() == 0 and not fx.charge_shown(),
		"area travel leaves no sector, accent or glyph")
	for index in range(240):
		if arena.flow.is_playing():
			break
		await process_frame
	await physics(4)
	swing(arena, Vector3.RIGHT)
	arena.combat.cancel_pending_effects()
	check(fx.live_sectors() == 0 and fx.live_count() == 0, "the secured-finale cancellation clears the Reaper accents")
	swing(arena, Vector3.RIGHT)
	arena.finish_run(false, &"hit")
	await frames(10)
	check(int(arena.flow_state) == FLOW_RESULT and fx.live_sectors() == 0 and fx.live_count() == 0, "the run result clears them")
	var restarted: Node = await new_arena(REAPER)
	check(not is_instance_valid(fx) and fx_of(restarted) != null and fx_of(restarted).live_sectors() == 0,
		"Restart: a fresh, empty renderer")


# ------------------------------------------------------------- saturation --

func _crowd(arena: Node, radius: float) -> Array[Node3D]:
	# A 1 m grid ring inside the real reach (no two bodies overlap).
	var result: Array[Node3D] = []
	for gx in range(-5, 6):
		for gz in range(-5, 6):
			var offset := Vector3(float(gx), 0.0, float(gz))
			if offset.length() < 1.2 or offset.length() > radius:
				continue
			result.append(spawn(arena, offset, 80.0))
	return result


func _whirl_once(arena: Node) -> Dictionary:
	var hero: Node3D = arena.player
	var stats: WeaponStats = hero.get_stats()
	arena.combat.clear_transient_actors(null)
	var crowd := _crowd(arena, stats.melee_reach - 0.3)
	await physics(2)
	hero.set("swing_counter", stats.whirlwind_every - 1)
	(hero.get("combat_rng") as RandomNumberGenerator).seed = 77
	quiet_audio()
	var direct_before: int = arena.combat.direct_hits
	var accepted_before: int = arena.combat.bleed_applications_accepted
	var effects_before: int = arena.effects.get_child_count()
	var rend_before := routed(arena, "requested", &"bleed_rend")
	var entry := swing(arena, Vector3.RIGHT)
	var result := {"crowd": crowd.size(), "losses": losses(crowd), "direct": int(arena.combat.direct_hits) - direct_before,
		"accepted": int(arena.combat.bleed_applications_accepted) - accepted_before,
		"nodes": int(arena.effects.get_child_count()) - effects_before, "whirl": not entry.is_empty() and (entry[0] as AttackPayload).is_whirlwind,
		"whirl_sound": played(&"whirlwind"), "rend": routed(arena, "requested", &"bleed_rend") - rend_before,
		"rng": (hero.get("combat_rng") as RandomNumberGenerator).state}
	await physics(steps(0.35))
	return result


func _test_saturation() -> void:
	begin("saturation")
	var arena: Node = await new_arena(REAPER)
	var fx := fx_of(arena)
	# A LEGAL five-skill build in prerequisite order (whirlwind.tres requires
	# Wide Sweep 1, bleeding_edge.tres requires Sharpened Edge 1); every grant
	# is asserted so a refused card can never silently turn the Whirlwind
	# into an ordinary arc swing.
	var granted := give(arena, &"sharpened_edge", 1) and give(arena, &"bleeding_edge", 3) \
		and give(arena, &"wide_sweep", 1) and give(arena, &"whirlwind", 1) and give(arena, &"long_reach", 3)
	var build: UpgradeState = arena.player.upgrades
	check(granted and build.get_selected_count() == UpgradeState.MAX_SELECTED_SKILLS and build.get_rank(&"whirlwind") == 1
		and build.get_rank(&"bleeding_edge") == 3 and build.get_rank(&"long_reach") == 3,
		"the legal five-skill Whirlwind build is accepted (%s)" % str(build.get_selected_skills()))
	var styled := await _whirl_once(arena)
	var rend_styled := int(styled["rend"])
	print("info: saturation crowd=%d direct=%d accepted=%d spawned=%s throttled=%d overflow=%s" % [int(styled["crowd"]),
		int(styled["direct"]), int(styled["accepted"]), str(fx.spawned), fx.throttled_bleeds, str(fx.overflowed)])
	check(bool(styled["whirl"]) and int(styled["crowd"]) >= 24 and int(styled["direct"]) == int(styled["crowd"]),
		"a real Whirlwind hits the whole crowd once each (%d of %d)" % [int(styled["direct"]), int(styled["crowd"])])
	check(int(styled["accepted"]) >= 24 and fx.throttled_bleeds >= int(styled["accepted"]) - Fx.BLEEDS_PER_FRAME,
		"%d accepted bleeds: at most %d drop accents, the rest counted as throttled (%d)" % [int(styled["accepted"]),
		Fx.BLEEDS_PER_FRAME, fx.throttled_bleeds])
	check(int(styled["nodes"]) == 0 and fx.peak_records <= Fx.MAX_RECORDS and fx.peak_sectors <= Fx.SECTOR_SLOTS,
		"no node per hit; records and slots stay inside their budgets (%d / %d)" % [fx.peak_records, fx.peak_sectors])
	check(int(styled["whirl_sound"]) == 1 and rend_styled == 1, "ONE whirlwind report and ONE bleed_rend for the whole crowd")
	# A/B: the same crowd and swing with the renderer detached.
	var saved: Fx = arena.combat.reaper_fx
	arena.combat.reaper_fx = null
	var legacy := await _whirl_once(arena)
	arena.combat.reaper_fx = saved
	check(same_losses(styled["losses"] as PackedFloat64Array, legacy["losses"] as PackedFloat64Array),
		"identical per-target damage with and without the renderer")
	check(int(styled["direct"]) == int(legacy["direct"]) and int(styled["accepted"]) == int(legacy["accepted"])
		and int(styled["crowd"]) == int(legacy["crowd"]), "identical hit and bleed counts with and without the renderer")
	check(int(styled["rng"]) == int(legacy["rng"]), "identical combat RNG use (no cosmetic draw)")
	check(int(legacy["whirl_sound"]) == 1 and int(legacy["rend"]) == 1, "the cue routing is the same without the renderer")
	check(int(arena.director.live_enemy_count()) <= 240 and BleedSpread.MAX_PENDING == 32, "enemy and spread caps unchanged")


# ------------------------------------------------------------- boundaries --

func _test_boundaries() -> void:
	begin("boundaries")
	var arena: Node = await new_arena(REAPER)
	var hero: Node3D = arena.player
	var fx := fx_of(arena)
	hero.call("set_ultimate_melee_modifier", {"reach_mult": 1.5, "arc_mult": 1.4, "damage_mult": 1.5})
	var shown_before: int = arena.combat.reaper_swings_shown
	var entry := swing(arena, Vector3.RIGHT)
	var payload: AttackPayload = entry[0] if not entry.is_empty() else null
	var titan_nodes := 0
	var titan_reach := 0.0
	for child in arena.effects.get_children():
		if child.get("titan_drawn") == true:
			titan_nodes += 1
			titan_reach = float(child.get("reach_drawn"))
	check(payload != null and payload.titan_reach > payload.reach and titan_nodes == 1 and near(titan_reach, payload.titan_reach)
		and int(arena.combat.reaper_swings_shown) == shown_before and fx.live_sectors() == 0,
		"a Titan Scythe swing keeps its enlarged violet MeleeSlash (%.2f m), no Reaper sector" % titan_reach)
	hero.call("set_ultimate_melee_modifier", {})
	await physics(steps(0.7))
	swing(arena, Vector3.RIGHT)
	check(int(arena.combat.reaper_swings_shown) == shown_before + 1 and fx.live_sectors() == 1,
		"removing the modifier restores the Reaper sector for the next swing")
	var gun: Node = await new_arena(GUNSLINGER)
	gun.player.shot_cooldown = 0.0
	gun.player._perform_attack(Vector3.RIGHT)
	await physics(2)
	check(int(gun.combat.pixel_fx.spawned.get(GunArt.Kind.MUZZLE, 0)) == 1 and fx_of(gun).live_count() == 0
		and fx_of(gun).live_sectors() == 0 and int(gun.combat.reaper_swings_shown) == 0,
		"a Gunslinger trigger feeds only its own C1 renderer")
	check(int(GunArt.atlas_builds) <= 1 and int(ScatterArt.atlas_builds) <= 1, "the Gun / SG atlases are built at most once per process")
	var scatter: Node = await new_arena(SCATTERGUNNER)
	scatter.player.shot_cooldown = 0.0
	scatter.player._perform_attack(Vector3.RIGHT)
	await physics(2)
	check(int(scatter.combat.scatter_fx.muzzles_by_variant.get(ScatterArt.MUZZLE_PRIMARY, 0)) == 1 and fx_of(scatter).live_count() == 0
		and fx_of(scatter).live_sectors() == 0, "a Scattergunner trigger feeds only its own C2 renderer")
	check(trigger_notices == 1, "trigger_fired stays one per primary projectile trigger")
	var reaper: Node = await new_arena(REAPER)
	var rng := reaper.player.get("combat_rng") as RandomNumberGenerator
	rng.seed = 4242
	swing(reaper, Vector3.RIGHT)
	var styled_state := rng.state
	await physics(steps(0.7))
	var saved: Fx = reaper.combat.reaper_fx
	reaper.combat.reaper_fx = null
	rng.seed = 4242
	swing(reaper, Vector3.RIGHT)
	reaper.combat.reaper_fx = saved
	check(rng.state == styled_state, "a styled swing consumes exactly the RNG of an unstyled one")
	check(reaper.player.melee_requested.get_connections().size() == 2,
		"melee_requested: CombatController (+ this fixture's capture) only")
