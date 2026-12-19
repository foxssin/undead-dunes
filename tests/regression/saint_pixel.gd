extends SceneTree

# ---------------------------------------------------------------------------
# SAINT PIXEL (Saint pixel-art pass) regression: the Thirsting Saint's REFLECTIONS, MIRROR
# LUNGE lane / afterimages / skid, WEEPING POOL views and BURROW / EMERGE
# accents, driven by the REAL arena (scenes/run/arena.tscn), the real optional
# summon, BossDirector, real physics ticks and the real HazardField.
# HEADLESS-SAFE: only CPU-side state is read (uniforms the materials really
# hold, renderer records / counters, node visibility); no GPU read-back.
#
# STAGING (documented, fixture only): the arena is built with
# debug_fixture = true so its DebugHooks exist; the Saint is summoned through
# the accepted debug entries (&"insight" 3, &"saint_summon": the real Mirrored
# Oasis offer + claim), spawned by the real BossDirector after its arrival
# warning, and a pattern is preferred at the NEXT legal attack through
# &"saint_attack" (debug_next_pattern; every range / cooldown / visibility gate
# still applies). The screen gate is forced on, the cooldown zeroed and the
# on-screen clock aligned to its threshold; the player is immune and placed at
# a range where the wanted move fits. Nothing in production is changed.
#
#   art        atlas built once (41 cells), alpha 0/1, <= 6 colours, tinted
#              outline on every painted edge, no TIME / depth_test_disabled;
#              disc COVER RULE contains the exact disc and exceeds it by <= one
#              cell diagonal; lane cover (mirrors the Abomination lane rule); mirrored facings; rising
#              / standing / cracked frames distinct; pointed teardrops
#   identity   a real summoned Saint opts in (its anchors ARE the reflections,
#              body / halo unchanged); a Saint with foreign data, a disguised
#              Abomination, the real Abomination and the Pursuer do not; only
#              exact saint_pool circles get a pool view; specialist pixel art untouched
#   lunge      REFLECTION harmless with the exact spot at the lane end; STRIKE
#              lane exact from its first tick, full windup, real fill, no
#              homing; ATTACK lit; afterimages ON the actual polyline; one skid
#              at RECOVERY; wall stop; bounds clip; death in STRIKE shows nothing
#   pools      reflections at the committed points with reach = radius +
#              margin, the away-from-boss half free, no hazard before STRIKE;
#              one pool per point at STRIKE; looks follow the FIELD clock
#              (1.2 / 0.6 / 0.4), positive contact only while ACTIVE; rejected
#              requests build nothing; eviction hides at once; a long step
#              skips the eruption
#   relocate   real leash: sinking sand once at BURROW, cleared at HIDDEN, the
#              director's emerge_at shows one rising ripple; no lane / mark
#   lifecycle  pause / real pause menu freeze, long step, a long physics step
#              across REFLECTION keeps the full strike, clear_attack_
#              presentation, death, disabled, result, Title frees everything
#   ab         two identical seeded fights, the second with every renderer
#              DETACHED: per-tick state / position / RNG / field query, attack /
#              request / field / contact / hit / kill facts identical
#   stress     fixed budgets, overflow drops decoration only, no global RNG,
#              per-instance materials, far-origin local bounds, kind caps
#
#   <godot_console.exe> --headless --path . --audio-driver Dummy --max-fps 60 \
#       --script res://tests/regression/saint_pixel.gd
# (--max-fps 60 ONLY: keeps GameAudio's wall-clock min_interval in step with
# the physics ticks. Do NOT add --fixed-fps.)
# Prints "SECTION ...", "info:" and "SAINT PIXEL checks=N failures=M
# sections=K/K"; exits 1 on any failure or incomplete section. All four
# persistence leases; the real settings / profile files are compared by
# SHA-256. The runner must also treat engine ERROR / SCRIPT ERROR lines as
# failures (a script cannot observe them).
# ---------------------------------------------------------------------------

const Art := preload("res://scripts/presentation/saint_pixel_art.gd")
const Fx := preload("res://scripts/presentation/saint_pixel_fx.gd")
const PoolView := preload("res://scripts/presentation/saint_pool_view.gd")
const AbomFx := preload("res://scripts/presentation/abomination_pixel_fx.gd")
const SpecialistFx := preload("res://scripts/presentation/enemy_specialist_pixel_fx.gd")
const GunArt := preload("res://scripts/presentation/gunslinger_pixel_art.gd")
const DamageSource := preload("res://scripts/combat/damage_source.gd")
const Fixture := preload("res://tests/support/saint_fixture.gd")
const ARENA_SCENE := "res://scenes/run/arena.tscn"
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const SAINT_BOSS := "res://data/bosses/thirsting_saint.tres"
const ABOMINATION_BOSS := "res://data/bosses/dune_abomination.tres"
const PURSUER_BOSS := "res://data/bosses/gravebound_pursuer.tres"
const SAINT_POOL := "res://data/hazards/saint_pool.tres"
const BLOATED := "res://data/enemies/bloated.tres"
const JACKAL := "res://data/enemies/jackal.tres"
const SAINT_SCRIPT := "res://scripts/enemies/thirsting_saint.gd"
const POOL_ID := &"saint_pool"
const LUNGE := &"saint_lunge"
const POOLS := &"saint_pools"
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
# BossState of dune_abomination.gd and Tell of thirsting_saint.gd.
const S_EMERGE := 0
const S_APPROACH := 1
const S_WINDUP := 2
const S_ATTACK := 3
const S_RECOVERY := 4
const S_BURROW := 5
const S_HIDDEN := 6
const S_DEATH := 7
const T_REFLECTION := 1
const T_STRIKE := 2
# HazardField puddle phases.
const H_WARNING := 0
const H_ACTIVE := 1
const H_FADING := 2
const ON_LINE := 0.001
# Minimum checks per section = the checks a passing run executes there
# (counted from the source; no padding). A section that returns early is
# reported INCOMPLETE.
const SECTION_MINIMUMS := {"art": 12, "identity": 9, "lunge": 17, "pools": 16, "relocate": 5, "lifecycle": 10, "ab": 4,
	"stress": 8}

var checks := 0
var failures := 0
var section := ""
var section_counts := {}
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


func physics(count: int) -> void:
	for index in range(maxi(count, 0)):
		await physics_frame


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
	var saved_mode: int = session.selected_mode
	gi.begin_debug_lease()
	gl.begin_debug_lease()
	ga.debug_persistence_leases += 1
	gp.begin_debug_lease()
	gl.set_locale_now("en")
	_test_art()
	await _test_identity()
	await _test_lunge()
	await _test_pools()
	await _test_relocate()
	await _test_lifecycle()
	await _test_ab()
	await _test_stress()
	Fx.detach_new = false
	PoolView.detach_new = false
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(6)
	session.selected_character = saved_character
	session.selected_mode = saved_mode
	session.selected_map_id = &"desert_dunes"
	ga.stop_all_sfx()
	ga.stop_music(0.0)
	gp.end_debug_lease()
	ga.debug_persistence_leases = maxi(0, int(ga.debug_persistence_leases) - 1)
	gl.end_debug_lease()
	gi.end_debug_lease()
	await create_timer(0.3, true, false, true).timeout
	for drain_step in range(5):
		OS.delay_msec(60)
		await process_frame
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
	print("SAINT PIXEL checks=%d failures=%d sections=%d/%d" % [checks, failures, complete, SECTION_MINIMUMS.size()])
	quit(0 if failures == 0 and complete == SECTION_MINIMUMS.size() else 1)


func _file_stamps() -> Dictionary:
	var result := {}
	for path: String in PERSISTED:
		result[path] = FileAccess.get_sha256(path) if FileAccess.file_exists(path) else "missing"
	return result


# ---------------------------------------------------------------- helpers --

func make_arena(seed_value: int, fixture: bool = true) -> Node:
	paused = false
	gp.end_debug_lease()
	gp.begin_debug_lease()
	session.selected_character = 0
	session.selected_mode = 0
	session.selected_map_id = &"desert_dunes"
	var arena: Node = (load(ARENA_SCENE) as PackedScene).instantiate()
	arena.set("travel_fade_seconds", 0.0)
	# Fixture staging: DebugHooks for the accepted summon entries.
	arena.set("debug_fixture", fixture)
	for property: String in ["upgrade_seed", "loot_seed", "spawn_seed", "boss_seed", "oasis_seed", "area_seed", "mutation_seed"]:
		arena.set(property, seed_value)
	change_scene_to_node(arena)
	await frames(6)
	arena.director.spawning_enabled = false
	arena.run_state.immunity_remaining = 1.0e6
	arena.combat.clear_transient_actors(null)
	await physics(2)
	return arena


# Shared STAGING (tests/support/saint_fixture.gd; see its header).
func summon(arena: Node) -> Node3D:
	return await Fixture.summon(self, arena)


func wait_state(boss: Node3D, wanted: int, max_ticks: int) -> bool:
	return await Fixture.wait_state(self, boss, wanted, max_ticks)


func wait_tell(boss: Node3D, wanted: int, max_ticks: int) -> bool:
	return await Fixture.wait_tell(self, boss, wanted, max_ticks)


func place_player(arena: Node, boss: Node3D, distance: float, bearing_degrees: float) -> void:
	Fixture.place_player(arena, boss, distance, bearing_degrees)


func force(arena: Node, boss: Node3D, pattern_id: StringName, distance: float, bearing_degrees: float) -> bool:
	return await Fixture.force(self, arena, boss, pattern_id, distance, bearing_degrees)


func pools_of(arena: Node) -> Array[Node3D]:
	return Fixture.pools_of(arena)


func fx_of(boss: Node) -> Fx:
	return boss.get("saint_fx") as Fx if is_instance_valid(boss) else null


func pool_view(hazard: Node) -> PoolView:
	return hazard.call("get_saint_pool_view") as PoolView if is_instance_valid(hazard) else null


func kill(boss: Node3D) -> void:
	if is_instance_valid(boss):
		boss.call("take_attributed_hit", float(boss.get("health")) + 1.0, DamageSource.PROJECTILE)


func flat(point: Vector3) -> Vector2:
	return Vector2(point.x, point.z)


func lane_matches(boss: Node3D, fx: Fx) -> bool:
	# The renderer's lane IS the boss's committed rectangle (Abomination lane rule).
	var entry := fx.lane_state()
	var half_width: float = boss.call("get_lane_half_width")
	var length: float = boss.call("get_lane_length")
	var origin: Vector3 = boss.get("aim_origin")
	var direction: Vector3 = boss.get("aim_direction")
	var center := origin - direction * half_width + direction * (length * 0.5)
	var placed: Transform3D = entry["transform"]
	return bool(entry["visible"]) and is_equal_approx(float(entry["half_width"]), half_width) \
		and is_equal_approx(float(entry["length"]), length) and flat(placed.origin).distance_to(flat(center)) < 0.001 \
		and (-placed.basis.z.normalized()).distance_to(direction) < 0.0005


func distance_to_polyline(point: Vector3, line: Array[Vector3]) -> float:
	var best := INF
	var at := flat(point)
	for index in range(line.size() - 1):
		var a := flat(line[index])
		var b := flat(line[index + 1])
		var ab := b - a
		var share := 0.0 if ab.length_squared() < 1.0e-12 else clampf((at - a).dot(ab) / ab.length_squared(), 0.0, 1.0)
		best = minf(best, at.distance_to(a + ab * share))
	if line.size() == 1:
		best = at.distance_to(flat(line[0]))
	return best


func effect_points(fx: Fx, effect: int) -> Array[Vector3]:
	var result: Array[Vector3] = []
	for record: Dictionary in fx.records():
		if int(record["effect"]) == effect:
			result.append(record["point"] as Vector3)
	return result


func quantized_rgba8(colour: Color) -> Color:
	var probe := Image.create(1, 1, false, Image.FORMAT_RGBA8)
	probe.set_pixel(0, 0, colour)
	return probe.get_pixel(0, 0)


func opaque_rows(image: Image) -> int:
	var rows := 0
	for y in range(image.get_height()):
		for x in range(image.get_width()):
			if image.get_pixel(x, y).a > 0.5:
				rows += 1
				break
	return rows


func opaque_count(image: Image) -> int:
	var count := 0
	for y in range(image.get_height()):
		for x in range(image.get_width()):
			if image.get_pixel(x, y).a > 0.5:
				count += 1
	return count


# -------------------------------------------------------------------- art --

func _test_art() -> void:
	begin("art")
	Art.prewarm()
	var builds := Art.atlas_builds
	Art.atlas_texture()
	Art.upright_quad()
	check(builds == 1 and Art.atlas_builds == 1 and Art.cell_count() == 41,
		"the atlas is built once and holds 41 cells (pilgrim 2x8, afterimage 2x3, skid 3, sink 4, rise 4, splash 5, tear 3)")
	var binary := true
	var small := true
	var outlined := true
	var tinted := true
	for kind: int in [Art.Kind.PILGRIM, Art.Kind.AFTERIMAGE, Art.Kind.SKID, Art.Kind.SINK, Art.Kind.RISE, Art.Kind.SPLASH, Art.Kind.TEAR]:
		var outline: Color = (Art.colors_for(kind) as Array)[Art.K_OUTLINE]
		if outline.get_luminance() > 0.25 or (outline.r < 0.01 and outline.g < 0.01 and outline.b < 0.01):
			tinted = false
		var outline_texel := quantized_rgba8(outline)
		for variant in range(Art.variant_count(kind)):
			for frame_index in range(Art.frame_count(kind)):
				var image := Art.cell_image(kind, variant, frame_index)
				if image == null or image.get_format() != Image.FORMAT_RGBA8:
					binary = false
					continue
				var colours := {}
				for y in range(image.get_height()):
					for x in range(image.get_width()):
						var texel := image.get_pixel(x, y)
						if texel.a != 0.0 and texel.a != 1.0:
							binary = false
						if texel.a == 0.0:
							continue
						colours[texel.to_html(false)] = true
						var edge := x == 0 or y == 0 or x == image.get_width() - 1 or y == image.get_height() - 1
						for offset: Vector2i in GunArt.NEIGHBOURS:
							var nx := x + offset.x
							var ny := y + offset.y
							if nx >= 0 and ny >= 0 and nx < image.get_width() and ny < image.get_height() and image.get_pixel(nx, ny).a == 0.0:
								edge = true
						if edge and (texel.r != outline_texel.r or texel.g != outline_texel.g or texel.b != outline_texel.b):
							outlined = false
				if colours.size() > 6:
					small = false
	check(binary, "every cell is RGBA8 and every atlas texel is alpha 0 or 1 (alpha scissor, no soft edge)")
	check(small, "every cell uses at most 6 colours")
	check(outlined and tinted, "every painted edge texel is the family's dark TINTED outline (never pure black)")
	var no_time := true
	var no_global_depth := true
	for code: String in [Art.GROUND_SHADER_CODE, GunArt.SHADER_CODE]:
		var stripped := RegEx.create_from_string("(?s)/\\*.*?\\*/").sub(code, "", true)
		stripped = RegEx.create_from_string("//[^\\n]*").sub(stripped, "", true)
		if RegEx.create_from_string("\\bTIME\\b").search(stripped) != null:
			no_time = false
		if stripped.contains("depth_test_disabled"):
			no_global_depth = false
	check(no_time and no_global_depth and (Art.upright_material().shader.code as String).contains("ALPHA_SCISSOR_THRESHOLD"),
		"no shader reads TIME or disables the depth test; the upright atlas uses alpha scissor")
	# Disc COVER RULE: every point of the exact disc lies on a drawn cell...
	var contains := true
	var bounded := true
	var inside_plane := true
	for reach: float in [2.0, 1.6, 1.33, 0.97]:
		for ring in range(26):
			var radius := reach * float(ring) / 25.0
			for step_index in range(72):
				var angle := TAU * float(step_index) / 72.0 + 0.013
				if not Art.disc_point_covered(Vector2(cos(angle), sin(angle)) * radius, reach):
					contains = false
		# ...and no drawn cell reaches beyond one cell diagonal or the plane.
		var span := ceili(reach / Art.CELL_SIZE) + 3
		var half := Art.disc_half_extent(reach)
		for cy in range(-span, span):
			for cx in range(-span, span):
				if not Art.disc_cell_covered(Vector2i(cx, cy), reach):
					continue
				var low := Vector2(float(cx), float(cy)) * Art.CELL_SIZE
				var far := 0.0
				for corner: Vector2 in [low, low + Vector2(Art.CELL_SIZE, 0.0), low + Vector2(0.0, Art.CELL_SIZE), low + Vector2.ONE * Art.CELL_SIZE]:
					far = maxf(far, corner.length())
					if absf(corner.x) > half + 0.00001 or absf(corner.y) > half + 0.00001:
						inside_plane = false
				if far > reach + Art.DISC_ALLOWANCE + 0.0001:
					bounded = false
	check(contains, "the disc cells CONTAIN every point of the exact danger disc (never rounded inward)")
	check(bounded and inside_plane, "no drawn disc cell exceeds the reach by more than one cell diagonal (%.4f m) or leaves its plane"
		% Art.DISC_ALLOWANCE)
	var lane_ok := true
	for half_width: float in [1.6, 1.33]:
		for length: float in [14.2, 7.73]:
			for step_index in range(31):
				for side in range(11):
					var across := -half_width + 2.0 * half_width * float(side) / 10.0
					if not Art.lane_point_covered(across, length * float(step_index) / 30.0, half_width, length):
						lane_ok = false
	check(lane_ok, "the lane cells contain every point of the exact committed rectangle (shipped E2 cover rule)")
	# Facings are exact mirrors; the reflection RISES, then stands; the STRIKE
	# frames lose the halo glint and break apart.
	var mirrored := true
	for kind: int in [Art.Kind.PILGRIM, Art.Kind.AFTERIMAGE]:
		for frame_index in range(Art.frame_count(kind)):
			var right := Art.cell_image(kind, 0, frame_index)
			var left := Art.cell_image(kind, 1, frame_index)
			right.flip_x()
			if right.get_data() != left.get_data():
				mirrored = false
	check(mirrored, "the second facing of every pilgrim / afterimage cell is its exact mirror")
	var rise_rows: Array[int] = []
	for frame_index: int in [Art.PILGRIM_RISE, Art.PILGRIM_RISE + 1, Art.PILGRIM_RISE + 2, Art.PILGRIM_STAND]:
		rise_rows.append(opaque_rows(Art.cell_image(Art.Kind.PILGRIM, 0, frame_index)))
	check(rise_rows[0] < rise_rows[1] and rise_rows[1] < rise_rows[2] and rise_rows[2] < rise_rows[3],
		"the early reflection rises in whole-texel steps (opaque rows %s)" % str(rise_rows))
	var glint := quantized_rgba8(Art.MIRROR_COLORS[Art.K_CORE] as Color)
	var has_glint := func(image: Image) -> bool:
		for y in range(image.get_height()):
			for x in range(image.get_width()):
				var texel := image.get_pixel(x, y)
				if texel.a > 0.5 and texel.r == glint.r and texel.g == glint.g and texel.b == glint.b:
					return true
		return false
	var stand := Art.cell_image(Art.Kind.PILGRIM, 0, Art.PILGRIM_STAND)
	var cracked := Art.cell_image(Art.Kind.PILGRIM, 0, Art.PILGRIM_CRACKED)
	var shatter := Art.cell_image(Art.Kind.PILGRIM, 0, Art.PILGRIM_SHATTER)
	var shards := Art.cell_image(Art.Kind.PILGRIM, 0, Art.PILGRIM_SHARDS)
	check(bool(has_glint.call(stand)) and not bool(has_glint.call(cracked)) and opaque_count(stand) > opaque_count(shatter)
		and opaque_count(shatter) > opaque_count(shards), "STRIKE frames lose the early glints and break apart (harmless early look is distinct)")
	# A teardrop is POINTED (one texel at its top), never a round bubble; the
	# splash jet stands taller than its crown.
	var tear := Art.cell_image(Art.Kind.TEAR, 0, 0)
	var outline_colour := quantized_rgba8(Art.MIRROR_COLORS[Art.K_OUTLINE] as Color)
	var top_row := -1
	var top_width := 0
	for y in range(tear.get_height()):
		var width := 0
		for x in range(tear.get_width()):
			var texel := tear.get_pixel(x, y)
			if texel.a > 0.5 and texel != outline_colour:
				width += 1
		if width > 0:
			top_row = y
			top_width = width
			break
	check(top_row >= 0 and top_width == 1 and opaque_rows(Art.cell_image(Art.Kind.SPLASH, 0, 1)) > opaque_rows(Art.cell_image(Art.Kind.SPLASH, 0, 0)),
		"teardrops are pointed (top width %d) and the splash jet is taller than its crown" % top_width)


# --------------------------------------------------------------- identity --

func _test_identity() -> void:
	begin("identity")
	var arena: Node = await make_arena(5151)
	var saint: Node3D = await summon(arena)
	var fx := fx_of(saint)
	check(saint != null and String((saint.get_script() as Script).resource_path) == SAINT_SCRIPT and bool(saint.call("saint_pixel_identity_ok"))
		and fx != null and saint.get("pixel_fx") == null, "a real summoned Thirsting Saint opts in (and never gets the Abomination renderer)")
	if saint == null or fx == null:
		return
	var anchors := fx.reflection_anchors()
	var nodes: Array = saint.get("reflection_nodes")
	var same := nodes.size() == Fx.MAX_REFLECTIONS and anchors.size() == Fx.MAX_REFLECTIONS
	for index in range(mini(nodes.size(), anchors.size())):
		same = same and nodes[index] == anchors[index]
	check(same and saint.get("reflection_material") == null and saint.get("lane") == fx.lane_node() and saint.get("lane_fill") == null
		and saint.find_children("Reflection*", "", false, false).is_empty(),
		"its reflection nodes ARE the renderer's anchors (no smooth mesh, no hidden legacy node); its lane is the pixel slot")
	# The body is supplied by the appearance. Only the configured Saint
	# receives the special renderer for the ground and mirror effects.
	var legacy: Node3D = arena.director.spawn_definition((load(SAINT_BOSS) as BossDefinition).enemy, {},
		arena.player.global_position + Vector3(-14.0, 0.0, 6.0))
	var body_a: Node3D = saint.get("body_root")
	var body_b: Node3D = legacy.get("body_root") if legacy != null else null
	check(legacy != null and legacy.get("saint_fx") == null and (legacy.get("lane") as MeshInstance3D).mesh is BoxMesh
		and legacy.get("reflection_material") != null, "a Saint without the Saint's data keeps the original box lane and smooth reflections")
	check(body_a != null and body_b != null and body_a != body_b
		and body_a.find_children("*", "MeshInstance3D", true, false).is_empty()
		and body_a.find_children("*", "Sprite3D", true, false).size() == 1
		and saint.get("_sheet") != null and legacy.get("_sheet") != null and saint.get("halo_material") == null,
		"the body and halo share one directional sprite independent of the ground effects")
	# Foreign identities.
	var abomination := load(ABOMINATION_BOSS) as BossDefinition
	var saint_definition := load(SAINT_BOSS) as BossDefinition
	var pursuer := load(PURSUER_BOSS) as BossDefinition
	var foreign_saint: Node3D = arena.director.spawn_definition(saint_definition.enemy,
		{"setup": func(node: Node) -> void: node.call("configure_boss", abomination, 1)}, arena.player.global_position + Vector3(14.0, 0.0, 6.0))
	var disguised: Node3D = arena.director.spawn_definition(abomination.enemy,
		{"setup": func(node: Node) -> void: node.call("configure_boss", saint_definition, 1)}, arena.player.global_position + Vector3(14.0, 0.0, -6.0))
	var hunter: Node3D = arena.director.spawn_definition(pursuer.enemy,
		{"setup": func(node: Node) -> void: node.call("configure_boss", pursuer, 3)}, arena.player.global_position + Vector3(-14.0, 0.0, -6.0))
	check(foreign_saint != null and foreign_saint.get("saint_fx") == null and disguised != null and disguised.get("saint_fx") == null
		and disguised.get("pixel_fx") == null and hunter != null and hunter.get("saint_fx") == null and hunter.get("pixel_fx") == null,
		"a Saint with Abomination data, an Abomination with Saint data and the Pursuer never get a Saint renderer")
	check(get_nodes_in_group(Fx.GROUP).size() == 1 and get_nodes_in_group(Fx.GROUP)[0] == fx,
		"exactly the opted-in Saint's renderer is in the Saint group")
	for node: Node3D in [legacy, foreign_saint, disguised, hunter]:
		if is_instance_valid(node):
			node.queue_free()
	# Pools: ONLY exact saint_pool circles.
	var field: Node3D = arena.hazards
	var pool := load(SAINT_POOL) as HazardDefinition
	var puddle := (load(BLOATED) as EnemyDefinition).death_hazard
	var shaped := HazardShape.arc(Vector2(40.0, 40.0), 3.0, 4.0, 0.3, 2.0)
	field.request_hazard(pool, Vector3(30.0, 0.0, 30.0))
	field.request_hazard(puddle, Vector3(36.0, 0.0, 30.0))
	field.request_hazard(pool, shaped.anchor3(), 0, shaped)
	field.call("flush_now")
	var children := field.get_children()
	check(children.size() == 3 and pool_view(children[0]) != null and pool_view(children[1]) == null
		and children[1].call("get_pixel_view") != null and pool_view(children[2]) == null and children[2].get_node_or_null("ShapeFill") != null,
		"a saint_pool circle gets the pool view; poison keeps its own view; a SHAPED saint_pool keeps HazardShape meshes")
	field.call("clear_all")
	var jackal: Node3D = arena.director.spawn_definition(load(JACKAL) as EnemyDefinition, {}, arena.player.global_position + Vector3(6.0, 0.0, 0.0))
	check(jackal != null and jackal.get("pixel_fx") is SpecialistFx and not (jackal.get("pixel_fx") as Node).is_in_group(Fx.GROUP),
		"an E1 Jackal keeps its own specialist renderer (not in the Saint group)")
	if is_instance_valid(jackal):
		jackal.queue_free()
	# The real regular Abomination keeps ITS renderer (identity boundary).
	var regular: Node = await make_arena(5152, false)
	var bosses: Node3D = regular.bosses
	var schedule: BossSchedule = bosses.schedule
	paused = true
	schedule.stage = 0
	schedule.next_event_time = 300.0
	regular.elapsed_time = 299.95
	regular.advance_frame(0.1)
	bosses.advance(10.0, regular.elapsed_time)
	await frames(1)
	paused = false
	var brute: Node3D = bosses.get_boss()
	check(brute != null and brute.get("pixel_fx") is AbomFx and brute.get("saint_fx") == null and get_nodes_in_group(Fx.GROUP).is_empty(),
		"a real regular stage-1 Abomination keeps its own E2 renderer and builds no Saint renderer")
	await physics(2)


# ------------------------------------------------------------------ lunge --

func _lunge_into(arena: Node, saint: Node3D, bearing: float, label: String) -> Dictionary:
	# Drives one real lunge from WINDUP through RECOVERY and returns facts.
	var fx := fx_of(saint)
	var result := {"started": false}
	var started := await force(arena, saint, LUNGE, 9.0, bearing)
	if not started:
		return result
	result["started"] = true
	var origin: Vector3 = saint.get("aim_origin")
	await wait_state(saint, S_ATTACK, 200)
	var polyline: Array[Vector3] = [origin, saint.global_position]
	for tick in range(240):
		if int(saint.get("state")) != S_ATTACK:
			break
		await physics_frame
		polyline.append(saint.global_position)
	var travelled := 0.0
	for index in range(polyline.size() - 1):
		travelled += flat(polyline[index + 1]).distance_to(flat(polyline[index]))
	result["polyline"] = polyline
	result["travelled"] = travelled
	result["end"] = saint.global_position
	result["state"] = int(saint.get("state"))
	print("info: %s lunge travelled=%.2f m (snapshot %.2f) marks=%d" % [label, travelled, float(saint.call("get_charge_distance")),
		fx.travel_marks()])
	return result


func _test_lunge() -> void:
	begin("lunge")
	var arena: Node = await make_arena(6262)
	var saint: Node3D = await summon(arena)
	var fx := fx_of(saint)
	check(saint != null and fx != null, "a real summoned Saint is ready")
	if saint == null or fx == null:
		return
	var hero: Node3D = arena.player
	var hits_before := int(arena.run_state.hits_taken)
	var bearings: Array[float] = [37.0, 47.0, 27.0, 57.0, 17.0]
	var chosen := Fixture.clear_bearing(arena, saint, bearings)
	print("info: lunge bearing %.1f deg corridor_clear=%s" % [float(chosen[0]), str(chosen[1])])
	var started := await force(arena, saint, LUNGE, 9.0, float(chosen[0]))
	var pattern := saint.get("active_pattern") as BossAttackPattern
	check(started and int(saint.get("tell")) == T_REFLECTION, "the real lunge WINDUP opens with the harmless REFLECTION stage")
	if not started:
		return
	var origin: Vector3 = saint.get("aim_origin")
	var direction: Vector3 = saint.get("aim_direction")
	var lane_end := origin + direction * float(saint.call("get_charge_distance"))
	var half_width: float = saint.call("get_lane_half_width")
	var spot := fx.spot_state()
	var points: Array = spot["points"]
	check(int(saint.call("get_reflection_count")) == 1 and fx.visible_reflections() == 1 and points.size() == 1
		and flat(points[0] as Vector3).distance_to(flat(lane_end)) < 0.0001 and is_equal_approx(float(spot["reach"]), half_width)
		and int(spot["phase"]) == Art.PHASE_REFLECTION and fx.pilgrims_drawn == 1,
		"ONE reflection kneels at the exact lane end with a spot of the lane half width (%.2f m), drawn (count == drawn)" % half_width)
	check(fx.lane_phase() == Art.PHASE_HIDDEN and pools_of(arena).is_empty() and arena.hazards.find_touching(lane_end) == null,
		"REFLECTION is harmless: no lane, no hazard, nothing touchable at the spot")
	# STRIKE: the real lane from its FIRST tick with the full windup.
	var reached := await wait_tell(saint, T_STRIKE, 120)
	var span := float(saint.get("windup_seconds")) - float(saint.get("strike_started_at"))
	var expected_fill := clampf((float(saint.get("state_time")) - float(saint.get("strike_started_at"))) / span, 0.0, 1.0)
	check(reached and lane_matches(saint, fx) and fx.lane_phase() == Art.PHASE_WARNING
		and absf(float(fx.lane_state()["progress"]) - expected_fill) < 0.0001,
		"the exact committed lane is drawn from the FIRST STRIKE tick with the real fill (%.3f)" % expected_fill)
	check(absf(span - pattern.get_windup_seconds()) < 0.0001 and float(saint.get("strike_started_at")) >= pattern.reflection_seconds - 0.0001,
		"the STRIKE keeps its FULL authored windup (%.3f s) after the %.2f s reflection" % [span, pattern.reflection_seconds])
	check(int(fx.spot_state()["phase"]) == Art.PHASE_HANDOVER and int(saint.call("get_reflection_count")) == 1,
		"the early footprint stays (HANDOVER) under the real lane instead of disappearing")
	await physics(20)
	expected_fill = clampf((float(saint.get("state_time")) - float(saint.get("strike_started_at"))) / span, 0.0, 1.0)
	check(int(saint.get("state")) == S_WINDUP and expected_fill > 0.2 and absf(float(fx.lane_state()["progress"]) - expected_fill) < 0.0001,
		"the fill progresses with the boss clock (%.3f)" % expected_fill)
	hero.global_position += direction.cross(Vector3.UP) * 3.0
	await physics(2)
	check(lane_matches(saint, fx) and (saint.get("aim_origin") as Vector3) == origin and (saint.get("aim_direction") as Vector3) == direction,
		"no homing: the player moving never moves the snapshot or the lane")
	var skids_before := int(fx.spawned[Fx.Effect.SKID])
	await wait_state(saint, S_ATTACK, 120)
	check(fx.lane_phase() == Art.PHASE_LIVE and fx.travel_open() and int(saint.call("get_reflection_count")) == 0
		and fx.pilgrims_drawn == 0 and int(fx.spawned[Fx.Effect.SKID]) == skids_before,
		"the REAL ATTACK lights the full lane; reflections are gone; no end accent yet")
	var polyline: Array[Vector3] = [origin, saint.global_position]
	for tick in range(240):
		if int(saint.get("state")) != S_ATTACK:
			break
		await physics_frame
		polyline.append(saint.global_position)
	var travelled := 0.0
	for index in range(polyline.size() - 1):
		travelled += flat(polyline[index + 1]).distance_to(flat(polyline[index]))
	var ghosts := effect_points(fx, Fx.Effect.AFTERIMAGE)
	var on_line := true
	for point in ghosts:
		on_line = on_line and distance_to_polyline(point, polyline) <= ON_LINE
	var expected_marks := mini(Fx.MARKS_PER_TRAVEL, floori(travelled / Fx.AFTERIMAGE_SPACING + 0.5))
	check(int(saint.get("state")) == S_RECOVERY and fx.lane_phase() == Art.PHASE_HIDDEN and not fx.travel_open(),
		"RECOVERY hides the lane and closes the travel")
	check(on_line and fx.travel_marks() == expected_marks and ghosts.size() <= fx.travel_marks() and expected_marks >= 3,
		"every afterimage lies ON the actual travelled polyline (%d marks over %.2f m)" % [fx.travel_marks(), travelled])
	var skids := effect_points(fx, Fx.Effect.SKID)
	check(int(fx.spawned[Fx.Effect.SKID]) == skids_before + 1 and skids.size() == 1 and flat(skids[0]).distance_to(flat(saint.global_position)) < 0.001,
		"exactly ONE sand skid at the real RECOVERY position")
	var after := int(fx.spawned[Fx.Effect.AFTERIMAGE])
	await physics(30)
	check(int(fx.spawned[Fx.Effect.AFTERIMAGE]) == after and int(arena.run_state.hits_taken) == hits_before,
		"no mark after RECOVERY; the immune player took no hit from any presentation")
	# Wall stop: a real static wall across the next lane.
	var bearing := 128.0
	var wall_direction := Vector3(cos(deg_to_rad(bearing)), 0.0, sin(deg_to_rad(bearing)))
	await wait_state(saint, S_APPROACH, 300)
	var wall := StaticBody3D.new()
	var shape_node := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(0.6, 4.0, 8.0)
	shape_node.shape = box
	wall.add_child(shape_node)
	wall.collision_layer = 1
	arena.add_child(wall)
	var wall_at := saint.global_position + wall_direction * 4.5
	wall.global_transform = Transform3D(Basis(Vector3.UP, atan2(-wall_direction.z, wall_direction.x)), wall_at + Vector3.UP * 2.0)
	var facts: Dictionary = await _lunge_into(arena, saint, bearing, "wall")
	var stopped := bool(facts.get("started", false))
	if stopped:
		var wall_line: Array[Vector3] = facts["polyline"]
		var wall_ghosts := effect_points(fx, Fx.Effect.AFTERIMAGE)
		var near_side := true
		for point in wall_ghosts:
			near_side = near_side and distance_to_polyline(point, wall_line) <= ON_LINE \
				and (point - wall_at).dot(wall_direction) < 0.0
		var wall_skid := effect_points(fx, Fx.Effect.SKID)
		check(int(facts["state"]) == S_RECOVERY and float(facts["travelled"]) < float(saint.call("get_charge_distance")) - 0.5 and near_side
			and wall_skid.size() == 1 and flat(wall_skid[0]).distance_to(flat(facts["end"] as Vector3)) < 0.001,
			"a wall stop: RECOVERY early, afterimages only on the real path before the wall, the skid where the body stopped")
	else:
		check(false, "the Saint commits a lunge into the wall")
	wall.queue_free()
	# Bounds clip: the director's room rect shortens the snapshot and the lane.
	await wait_state(saint, S_APPROACH, 300)
	var bounds := Rect2(Vector2(saint.global_position.x - 6.0, saint.global_position.z - 6.0), Vector2(12.0, 12.0))
	saint.call("set_arena_bounds", bounds)
	started = await force(arena, saint, LUNGE, 6.0, 0.0)
	await wait_tell(saint, T_STRIKE, 120)
	var clipped := float(saint.call("get_charge_distance"))
	var strike_points: Array = saint.get("strike_points")
	check(started and clipped < pattern.charge_distance - 0.5 and lane_matches(saint, fx)
		and flat(strike_points[0] as Vector3).distance_to(flat((saint.get("aim_origin") as Vector3) + (saint.get("aim_direction") as Vector3) * clipped)) < 0.0001,
		"a bounded room clips the sprint: lane and reflection use the real snapshot (%.2f m)" % clipped)
	await wait_state(saint, S_APPROACH, 300)
	saint.call("set_arena_bounds", Rect2())
	# Cancellation: death during the STRIKE shows no strike result.
	started = await force(arena, saint, LUNGE, 9.0, -61.0)
	await wait_tell(saint, T_STRIKE, 120)
	await physics(5)
	var attacks: Dictionary = (saint.get("attacks_by_id") as Dictionary).duplicate()
	var ghosts_before := int(fx.spawned[Fx.Effect.AFTERIMAGE])
	var skids_now := int(fx.spawned[Fx.Effect.SKID])
	kill(saint)
	await physics(3)
	check(started and int(saint.get("state")) == S_DEATH and saint.get("attacks_by_id") == attacks and fx.lane_phase() == Art.PHASE_HIDDEN
		and fx.live_count() == 0 and int(fx.spawned[Fx.Effect.AFTERIMAGE]) == ghosts_before and int(fx.spawned[Fx.Effect.SKID]) == skids_now
		and fx.visible_reflections() == 0 and fx.drawn_instances == 0,
		"a death in the STRIKE: no ATTACK, no afterimage, no skid, lane / reflections / records cleared")
	await physics(10)


# ------------------------------------------------------------------ pools --

func _test_pools() -> void:
	begin("pools")
	var arena: Node = await make_arena(7373)
	var saint: Node3D = await summon(arena)
	var fx := fx_of(saint)
	check(saint != null and fx != null, "a real summoned Saint is ready")
	if saint == null or fx == null:
		return
	var field: Node3D = arena.hazards
	var data := load(SAINT_POOL) as HazardDefinition
	var reach := data.radius + data.contact_margin
	var started := await force(arena, saint, POOLS, 4.0, 211.0)
	check(started and int(saint.get("tell")) == T_REFLECTION, "the real pools WINDUP opens with the REFLECTION stage")
	if not started:
		return
	var committed: Array[Vector3] = []
	committed.assign(saint.get("strike_points"))
	var target := committed[0]
	var away := flat(arena.player.global_position) - flat(saint.global_position)
	away = away.normalized()
	var free_half := true
	for point in committed:
		free_half = free_half and (flat(point) - flat(target)).dot(away) <= 0.0001
	var spot := fx.spot_state()
	var spot_points: Array = spot["points"]
	var at_points := spot_points.size() == committed.size()
	for index in range(mini(spot_points.size(), committed.size())):
		at_points = at_points and flat(spot_points[index] as Vector3).distance_to(flat(committed[index])) < 0.0001
	check(committed.size() == 3 and at_points and is_equal_approx(float(spot["reach"]), reach)
		and int(saint.call("get_reflection_count")) == 3 and fx.pilgrims_drawn == 3,
		"one reflection per committed point with the FULL danger reach (%.2f m = radius + margin)" % reach)
	check(free_half, "every committed point lies on the boss side: the away-from-boss half stays free")
	var touchable := false
	for point in committed:
		touchable = touchable or field.find_touching(point) != null
	check(pools_of(arena).is_empty() and int(field.pending_count()) == 0 and not touchable,
		"REFLECTION is harmless: no pool requested, nothing touchable at any spot")
	await wait_tell(saint, T_STRIKE, 120)
	await physics_frame
	var pools := pools_of(arena)
	var matched := pools.size() == committed.size()
	for hazard in pools:
		var nearest := INF
		for point in committed:
			nearest = minf(nearest, flat(point).distance_to(flat(hazard.global_position)))
		var view := pool_view(hazard)
		matched = matched and nearest < 0.0001 and view != null and view.ground_phase == Art.PHASE_WARNING and view.ground_node().visible \
			and is_equal_approx(float(view.ground_state()["reach"]), reach) and view.drawn_instances == 0
	check(matched and int(saint.get("volley_requests")) == committed.size(),
		"STRIKE requests ONE pool per committed point; each view shows the exact reach in WARNING with no upright art")
	check(int(fx.spot_state()["phase"]) == Art.PHASE_HANDOVER and int(saint.call("get_reflection_count")) == 3,
		"the early footprints stay under the pool warnings")
	# The FIELD is the sole authority over every pool look.
	var agree := true
	var differs := false
	var active_seen := false
	var uprights_active := false
	var uprights_warning := false
	var contact_active := false
	var contact_other := false
	var ages := {}
	var tracked: Array = pools.duplicate()
	for tick in range(200):
		var live := 0
		for item: Variant in tracked:
			if not is_instance_valid(item) or (item as Node).is_queued_for_deletion():
				continue
			var hazard := item as Node3D
			live += 1
			var view := pool_view(hazard)
			var phase := int(hazard.get("phase"))
			var want := {H_WARNING: Art.PHASE_WARNING, H_ACTIVE: Art.PHASE_LIVE, H_FADING: Art.PHASE_FADING}
			agree = agree and view.ground_phase == int(want.get(phase, Art.PHASE_HIDDEN))
			var touching: bool = field.find_touching(hazard.global_position) == hazard
			if phase == H_ACTIVE:
				active_seen = true
				uprights_active = uprights_active or view.drawn_instances > 0
				contact_active = contact_active or touching
				if not ages.has(hazard):
					ages[hazard] = float(hazard.get("age"))
			else:
				contact_other = contact_other or touching
				uprights_warning = uprights_warning or (phase == H_WARNING and view.drawn_instances > 0)
				if phase == H_FADING and view.danger_visible():
					agree = false
			var boss_state := int(saint.get("state"))
			if (phase == H_FADING and boss_state == S_ATTACK) or (phase == H_ACTIVE and boss_state == S_RECOVERY):
				differs = true
		if live == 0:
			break
		await physics_frame
	var first_active := INF
	for value: Variant in ages.values():
		first_active = minf(first_active, float(value))
	print("info: pools first ACTIVE at field age %.3f s (warning %.2f s)" % [first_active, data.warning_seconds])
	check(agree, "every tick: each view's phase IS its hazard's field phase (WARNING / LIVE / harmless FADING)")
	# The field advances on the process clock; one late process frame may
	# be observed after the boundary (bounded tolerance, never earlier).
	check(active_seen and uprights_active and not uprights_warning and first_active >= data.warning_seconds - 0.0001
		and first_active < data.warning_seconds + 0.15, "splashes / teardrops appear only at the field's real ACTIVE (after %.2f s)" % data.warning_seconds)
	check(contact_active and not contact_other, "the pool is touchable only while ACTIVE (positive control), never in WARNING / FADING")
	check(differs, "the boss's ATTACK / RECOVERY and the pool phases differ (the field, not the boss, drives the pools)")
	check(pools_of(arena).is_empty(), "after the natural fade every pool node is freed with its view")
	# Rejected requests build nothing; the reflections still show.
	var rejected_before := int(field.get("requests_rejected"))
	field.set("accepting", false)
	started = await force(arena, saint, POOLS, 4.0, 95.0)
	await wait_tell(saint, T_STRIKE, 120)
	await physics_frame
	check(started and pools_of(arena).is_empty() and int(field.get("requests_rejected")) - rejected_before == 3
		and int(saint.call("get_reflection_count")) == 3, "rejected requests build no pool or view; the footprints still show")
	field.set("accepting", true)
	await wait_state(saint, S_APPROACH, 300)
	# Eviction: the per-kind cap of 4 evicts the oldest pool; its view hides.
	started = await force(arena, saint, POOLS, 4.0, 300.0)
	await wait_tell(saint, T_STRIKE, 120)
	await physics_frame
	var first := pools_of(arena)
	field.request_hazard(data, arena.player.global_position + Vector3(9.0, 0.0, 9.0))
	field.request_hazard(data, arena.player.global_position + Vector3(-9.0, 0.0, 9.0))
	field.call("flush_now")
	var hidden := true
	var evicted := 0
	for hazard in first:
		if bool(hazard.get("evicted")):
			evicted += 1
			var view := pool_view(hazard)
			hidden = hidden and view.hidden_by_eviction and not view.ground_node().visible and view.drawn_instances == 0 and not view.danger_visible()
	var live_pools := 0
	for hazard in pools_of(arena):
		live_pools += 1 if bool(hazard.call("is_live")) else 0
	check(started and evicted == 1 and hidden and live_pools == data.max_concurrent and field.get_child_count() <= 12,
		"the 4-pool kind cap evicts the oldest; its view is hidden at once; caps unchanged (%d live)" % live_pools)
	# A long field step crossing the whole ACTIVE phase shows no eruption.
	field.call("clear_all")
	await physics_frame
	var stale_before := int(field.get("stale_activation_skips"))
	var lone: Node3D = null
	field.request_hazard(data, arena.player.global_position + Vector3(0.0, 0.0, 12.0))
	field.call("flush_now")
	for hazard in pools_of(arena):
		lone = hazard
	field.call("advance", data.warning_seconds + data.active_seconds + 0.1)
	var lone_view := pool_view(lone)
	check(lone != null and int(lone.get("phase")) == H_FADING and int(field.get("stale_activation_skips")) == stale_before + 1
		and lone_view.ground_phase == Art.PHASE_FADING and lone_view.splash_step < 0,
		"a long step from WARNING into FADING skips the eruption art and the stale cue")
	kill(saint)
	await physics(4)
	check(get_nodes_in_group(Fx.GROUP).size() == 1 and fx.drawn_instances == 0, "the Saint's death leaves no pilgrim or accent drawn")
	await physics(10)


# --------------------------------------------------------------- relocate --

func _test_relocate() -> void:
	begin("relocate")
	var arena: Node = await make_arena(8484)
	var saint: Node3D = await summon(arena)
	var fx := fx_of(saint)
	check(saint != null and fx != null, "a real summoned Saint is ready")
	if saint == null or fx == null:
		return
	var definition := saint.get("boss") as BossDefinition
	var rises := int(fx.spawned[Fx.Effect.RISE])
	var ghosts := int(fx.spawned[Fx.Effect.AFTERIMAGE])
	var attacks: Dictionary = (saint.get("attacks_by_id") as Dictionary).duplicate()
	var burrowed := false
	for tick in range(roundi(definition.relocate_seconds * 60.0) + 120):
		place_player(arena, saint, definition.relocate_distance + 6.0, 90.0)
		if int(saint.get("state")) == S_BURROW:
			burrowed = true
			break
		await physics_frame
	check(burrowed and fx.live_count(Fx.Effect.SINK) == 1 and int(fx.spawned[Fx.Effect.SINK]) == 1 and not bool(saint.call("can_take_damage"))
		and fx.lane_phase() == Art.PHASE_HIDDEN, "the real leash BURROW shows ONE sinking sand ring; intangible as before")
	var hidden := await wait_state(saint, S_HIDDEN, 120)
	check(hidden and fx.live_count() == 0 and fx.drawn_instances == 0, "HIDDEN clears every relocation accent")
	var emerged := await wait_state(saint, S_EMERGE, 400)
	check(emerged and int(fx.spawned[Fx.Effect.RISE]) == rises + 1 and fx.live_count(Fx.Effect.RISE) == 1,
		"the director's emerge_at shows ONE rising ripple")
	check(int(fx.spawned[Fx.Effect.AFTERIMAGE]) == ghosts and saint.get("attacks_by_id") == attacks and fx.lane_shows == 0,
		"a relocation is not a tunnelling lunge: no lane, no afterimage, no attack")
	await physics(4)


# -------------------------------------------------------------- lifecycle --

func _test_lifecycle() -> void:
	begin("lifecycle")
	var arena: Node = await make_arena(9595)
	var saint: Node3D = await summon(arena)
	var fx := fx_of(saint)
	check(saint != null and fx != null, "a real summoned Saint is ready")
	if saint == null or fx == null:
		return
	var bearings: Array[float] = [151.0, 161.0, 141.0, 171.0, 131.0]
	var started := await force(arena, saint, LUNGE, 9.0, float(Fixture.clear_bearing(arena, saint, bearings)[0]))
	await wait_state(saint, S_ATTACK, 160)
	await physics(10)
	var ages := fx.records()
	var clock_before := fx.clock()
	paused = true
	await frames(20)
	check(started and not ages.is_empty() and fx.records() == ages and fx.clock() == clock_before,
		"a paused tree freezes every record and the renderer clock")
	paused = false
	arena.toggle_pause()
	await frames(10)
	check(fx.records() == ages and fx.clock() == clock_before, "the real pause menu (RunFlow PAUSED) freezes them too")
	arena.toggle_pause()
	await frames(2)
	var spawned_before: Dictionary = fx.spawned.duplicate()
	fx.advance(5.0)
	check(fx.live_count() == 0 and fx.spawned == spawned_before, "a long step ends stale records without catch-up or new marks")
	# A long PHYSICS step across the whole REFLECTION keeps the full strike.
	await wait_state(saint, S_APPROACH, 300)
	started = await force(arena, saint, POOLS, 4.0, 15.0)
	var pattern := saint.get("active_pattern") as BossAttackPattern
	saint.set_physics_process(false)
	saint.call("_physics_process", pattern.reflection_seconds + 0.5)
	var span := float(saint.get("windup_seconds")) - float(saint.get("strike_started_at"))
	check(started and int(saint.get("tell")) == T_STRIKE and absf(span - pattern.get_windup_seconds()) < 0.0001
		and int(fx.spot_state()["pilgrim_frame"]) == Art.PILGRIM_CRACKED and int(fx.spot_state()["phase"]) == Art.PHASE_HANDOVER,
		"a long step across REFLECTION starts the STRIKE with its full %.2f s and the first STRIKE frames (no stale early look)" % span)
	saint.set_physics_process(true)
	await physics(3)
	arena.combat.clear_attack_presentation()
	check(fx.lane_phase() == Art.PHASE_HIDDEN and fx.live_count() == 0 and fx.visible_reflections() == 0 and fx.drawn_instances == 0,
		"clear_attack_presentation (result / travel / finale) clears lane, reflections and records")
	await wait_state(saint, S_APPROACH, 300)
	started = await force(arena, saint, LUNGE, 9.0, 151.0)
	await physics(3)
	saint.process_mode = Node.PROCESS_MODE_DISABLED
	check(started and fx.lane_phase() == Art.PHASE_HIDDEN and fx.visible_reflections() == 0 and fx.live_count() == 0,
		"PROCESS_MODE_DISABLED (secured finale) clears the renderer")
	saint.process_mode = Node.PROCESS_MODE_INHERIT
	await wait_state(saint, S_APPROACH, 300)
	started = await force(arena, saint, POOLS, 4.0, 15.0)
	await wait_tell(saint, T_STRIKE, 120)
	await physics(2)
	var views: Array[PoolView] = []
	for hazard in pools_of(arena):
		views.append(pool_view(hazard))
	arena.finish_run(false, &"hit")
	await frames(6)
	check(started and not views.is_empty() and fx.visible_reflections() == 0 and fx.live_count() == 0 and fx.lane_phase() == Art.PHASE_HIDDEN,
		"the run result clears the Saint renderer")
	paused = false
	var fresh: Node = await make_arena(9596)
	var second: Node3D = await summon(fresh)
	var second_fx := fx_of(second)
	started = await force(fresh, second, LUNGE, 9.0, 33.0)
	await wait_state(second, S_ATTACK, 160)
	await physics(4)
	kill(second)
	check(started and second_fx.lane_phase() == Art.PHASE_HIDDEN and second_fx.live_count() == 0 and int(second.get("state")) == S_DEATH,
		"a death mid-sprint clears everything at once")
	change_scene_to_file(TITLE_SCENE)
	await frames(8)
	check(get_nodes_in_group(Fx.GROUP).is_empty() and get_nodes_in_group(PoolView.GROUP).is_empty(),
		"Title frees every Saint renderer and pool view with the arena")


# --------------------------------------------------------------------- ab --

func _scenario(detach: bool) -> Dictionary:
	# One seeded scripted fight: a lunge, then the pools, recorded per tick.
	Fx.detach_new = detach
	PoolView.detach_new = detach
	seed(424242)
	var arena: Node = await make_arena(1313)
	var saint: Node3D = await summon(arena)
	var trace: Array = []
	if saint == null:
		Fx.detach_new = false
		PoolView.detach_new = false
		return {"trace": trace, "counters": [], "drew": false}
	var rng: RandomNumberGenerator = saint.get("behavior_rng")
	var field: Node3D = arena.hazards
	await force(arena, saint, LUNGE, 9.0, 33.0)
	for tick in range(150):
		trace.append([int(saint.get("state")), int(saint.get("tell")), saint.global_position.snapped(Vector3.ONE * 0.0001), rng.state])
		await physics_frame
	await force(arena, saint, POOLS, 4.0, 33.0)
	for tick in range(170):
		trace.append([int(saint.get("state")), int(saint.get("tell")), saint.global_position.snapped(Vector3.ONE * 0.0001), rng.state,
			bool(field.call("has_unresolved_kind", POOL_ID)), field.find_touching(arena.player.global_position) != null])
		await physics_frame
	var counters := [saint.get("attacks_by_id"), int(saint.get("reflections_shown")), int(saint.get("strike_tells")),
		int(saint.get("volley_requests")), int(saint.get("windups_started")), int(field.get("requests_received")),
		int(field.get("hazards_created")), int(field.get("hazards_evicted")), int(field.get("activation_cues")),
		int(arena.combat.immune_contacts), int(arena.combat.hazard_hits), int(arena.run_state.hits_taken),
		int(arena.run_state.hits_ignored)]
	var defeated := [0]
	saint.connect(&"defeated", func(_enemy: Node) -> void: defeated[0] = int(defeated[0]) + 1)
	kill(saint)
	await physics(4)
	counters.append(int(defeated[0]))
	counters.append(int(saint.get("state")))
	counters.append(int(arena.optional_boss.kills))
	counters.append(int(arena.optional_boss.rewards_granted))
	var fx := fx_of(saint)
	var drew := fx != null and fx.lane_shows > 0 and fx.reflection_shows > 0
	Fx.detach_new = false
	PoolView.detach_new = false
	return {"trace": trace, "counters": counters, "drew": drew}


func _test_ab() -> void:
	begin("ab")
	var drawn: Dictionary = await _scenario(false)
	var detached: Dictionary = await _scenario(true)
	var trace_a: Array = drawn["trace"]
	var trace_b: Array = detached["trace"]
	check(trace_a.size() == 320 and trace_a.size() == trace_b.size(), "both runs recorded the same number of ticks (%d)" % trace_a.size())
	var first_diff := -1
	for index in range(mini(trace_a.size(), trace_b.size())):
		if trace_a[index] != trace_b[index]:
			first_diff = index
			break
	check(first_diff < 0, "per-tick state, tell, position, boss RNG state and field queries are identical (first diff %d)" % first_diff)
	check(drawn["counters"] == detached["counters"], "attack / reflection / request / field / contact / hit / kill facts are identical %s vs %s"
		% [str(drawn["counters"]), str(detached["counters"])])
	check(bool(drawn["drew"]) and not bool(detached["drew"]), "the first run really drew, the second really was detached")


# ----------------------------------------------------------------- stress --

func _test_stress() -> void:
	begin("stress")
	var made_before := Art.ground_materials_made
	var arena: Node = await make_arena(2727)
	var saint: Node3D = await summon(arena)
	var fx := fx_of(saint)
	check(fx != null and fx.view_node().multimesh.instance_count == Fx.MAX_UPRIGHT and Fx.MAX_UPRIGHT == 13
		and fx.view_node().multimesh.mesh == Art.upright_quad() and Art.ground_materials_made == made_before + 2,
		"one shared-quad MultiMesh of exactly 13 slots and two ground materials (lane, spots) per Saint")
	if fx == null:
		return
	seed(5151)
	var probe := randi()
	seed(5151)
	fx.begin_travel(saint.global_position, Vector3.RIGHT)
	for index in range(400):
		fx.note_travel(saint.global_position + Vector3(0.25 * float(index), 0.0, 0.0), saint.global_position + Vector3(0.25 * float(index + 1), 0.0, 0.0))
	for index in range(20):
		fx.spawn_effect(Fx.Effect.SKID, saint.global_position)
		fx.spawn_effect(Fx.Effect.RISE, saint.global_position, Vector3.ZERO, true)
	var points: Array[Vector3] = [saint.global_position + Vector3(3.0, 0.0, 0.0), saint.global_position + Vector3(-3.0, 0.0, 0.0),
		saint.global_position + Vector3(0.0, 0.0, 3.0), saint.global_position + Vector3(0.0, 0.0, -3.0)]
	fx.show_reflections(points, 2.0, saint.global_position)
	fx.refresh()
	check(fx.travel_marks() == Fx.MARKS_PER_TRAVEL and fx.live_count(Fx.Effect.AFTERIMAGE) <= Fx.AFTERIMAGE_BUDGET
		and fx.live_count(Fx.Effect.SKID) == 1 and fx.live_count(Fx.Effect.RISE) == 1 and fx.drawn_instances <= Fx.MAX_UPRIGHT
		and fx.pilgrims_drawn == 4 and int(fx.overflowed[Fx.Effect.SKID]) > 0,
		"overflow drops only the oldest decoration; all four pilgrims stay drawn; every budget holds")
	check(randi() == probe, "renderer paths never draw from the global RNG")
	fx.clear()
	# Per-instance isolation: a second director-style Saint owns its materials.
	var definition := load(SAINT_BOSS) as BossDefinition
	var twin: Node3D = arena.director.spawn_definition(definition.enemy,
		{"setup": func(node: Node) -> void: node.call("configure_boss", definition, 1)}, arena.player.global_position + Vector3(-11.0, 0.0, 4.0))
	var twin_fx := fx_of(twin)
	check(twin_fx != null and twin_fx.lane_node().material_override != fx.lane_node().material_override
		and twin_fx.lane_node().mesh == fx.lane_node().mesh and twin_fx.spot_nodes()[0].material_override != fx.spot_nodes()[0].material_override,
		"each Saint owns its lane / spot materials on the one shared plane")
	if twin_fx != null:
		fx.show_lane(saint.global_position, Vector3(0.3, 0.0, 0.9), 1.6, 14.2, 0.07)
		fx.set_lane_progress(0.4)
		fx.show_reflections(points, 2.0, saint.global_position)
		check(twin_fx.lane_phase() == Art.PHASE_HIDDEN and twin_fx.visible_reflections() == 0 and int(twin_fx.spot_state()["phase"]) == Art.PHASE_HIDDEN,
			"showing one Saint's lane and reflections never touches its twin")
		fx.clear()
		twin.queue_free()
	# Pools far from the origin: local bounds, private materials, kind cap.
	var field: Node3D = arena.hazards
	var data := load(SAINT_POOL) as HazardDefinition
	var pool_made := Art.ground_materials_made
	var far := Vector3(3000.0, 0.0, -3000.0)
	for index in range(6):
		field.request_hazard(data, far + Vector3(5.0 * float(index), 0.0, 0.0))
	field.call("flush_now")
	field.call("advance", data.warning_seconds + 0.05)
	var local_ok := true
	var live := 0
	for hazard in pools_of(arena):
		var view := pool_view(hazard)
		live += 1 if bool(hazard.call("is_live")) else 0
		var box := view.view_node().custom_aabb
		if view.drawn_instances > 0 and (box.position.length() > reach_bound(data) + 3.0 or box.size.length() > 2.0 * reach_bound(data) + 4.0):
			local_ok = false
		if view.ground_node().transform.origin.length() > 0.1 or view.view_node().multimesh.instance_count != PoolView.MAX_UPRIGHT:
			local_ok = false
	check(Art.ground_materials_made == pool_made + 6 and live == data.max_concurrent and field.get_child_count() <= 12,
		"one private material per pool node; the kind cap of %d live pools holds" % data.max_concurrent)
	check(local_ok, "at (+3000, -3000) every pool bound is LOCAL to its node (no origin-centred box)")
	var far_points: Array[Vector3] = [far, far + Vector3(4.0, 0.0, 0.0)]
	fx.show_reflections(far_points, 2.0, far + Vector3(0.0, 0.0, 6.0))
	fx.refresh()
	var fx_box := fx.view_node().custom_aabb
	check(fx.drawn_instances == 2 and fx_box.get_center().distance_to(far) < 4.0 and fx_box.size.length() < 10.0,
		"the Saint renderer's bounds follow its drawn quads far from the origin")
	fx.clear()
	await physics(2)


func reach_bound(data: HazardDefinition) -> float:
	return data.radius + data.contact_margin + Art.DISC_ALLOWANCE
