extends SceneTree

# ---------------------------------------------------------------------------
# ULTIMATE PIXEL (Ultimate pixel-art pass) regression: the six Ultimates' pixel presentation
# and the three user-authorised mechanic revisions (Sun Lance barrage,
# Crossfire hitscan, nine-dash Last Harvest) through the REAL arena
# (scenes/run/arena.tscn, Desert Dunes Endless), its real UltimateController,
# Player, CombatController, bullets, physics ticks, HazardField and kill
# pipeline. One Ultimate is equipped per arena through the real unlock gate.
# HEADLESS-SAFE: only CPU-side state is read (effect records, renderer
# records / counters, node state); no GPU read-back.
#
# STAGING (documented, fixture only; tests/support/ultimate_pixel_fixture.gd):
# spawning off, the player immune unless a section clears it, enemies spawned
# through the SpawnDirector and standing still, the pad aim pinned, the charge
# filled through its model and the activation pressed as the real input
# action. Long-range Crossfire proofs pick an aim bearing whose lines contain
# no cactus (independent world rays). Nothing in production changes.
#
#   art        one shared atlas built once (106 cells), alpha 0 / 1, stepped
#              family palettes (5..7 colours), tinted outline on painted edges,
#              distinct frames, one-texel hairlines, tiled Crossfire, the Titan eye motif, no
#              executable shader TIME, no tween / timer / RNG in the renderer
#              or the effects
#   sun        5 real lances per volley on the catalog fan, 60 shots per 60
#              physics steps, every shot sweeps speed x delta per step, every
#              live shot drawn on its head, the live aim steers NEW volleys,
#              the 40 D ledger, nothing outside the fan, Split 0 == Split max
#              (serial by serial), walls clip the real paths, a 1 s stall
#              emits at most 3 volleys and drops the rest
#   crossfire  a pellet hit 40 m away and a crossing hit 30 m to the side in
#              the firing call itself with the render camera 700 m away,
#              PROJECTILE vs ULTIMATE attribution, never doubled, 12 x 0.3 D
#              nearest-first, follow-up ignored, walls, the ordinary shotgun
#              after the window and in a run without an Ultimate. PATH: a real
#              legal trigger draws ONE straight leg per pellet (the shipped
#              shotgun cannot ricochet). SUPPLEMENTAL configured-payload probe
#              (NOT a legal build, labelled as such): a real bullet with a
#              ricochet budget through the real spawn_bullet sink records and
#              draws its ACTUAL legs (corner on the first body, a pillar on the
#              false muzzle -> end line, a wall stopping the redirected leg),
#              bounded by the per-trigger tracer cap, cleared on repeat / cancel
#   harvest    nine dashes of 8 m in 7..9 physics steps each (64 m/s), the
#              Ultimate protection in every sampled step against an enemy, a
#              boss and a ground hazard (all three judged in EVERY step; a
#              freed / inactive source counts as a failure. STAGING, this probe
#              only: the hazard is a duplicated Saint pool definition whose
#              active time covers the sequence, admitted and aged by the real
#              HazardField), 2 D per dash (18 D on one target), one
#              cue per dash, a thin wall is never tunnelled, a result mid-dash
#              releases only the Ultimate's own locks and nothing hits later
#   preserved  Gravity Core (pull, boss immunity, 28 ticks, NO per-target hit
#              flash or hit sound, scoped to its source), Dragon Breath (3
#              primaries, spread, burn total, report replacement), Titan Scythe
#              (x2.5 / x1.35 / x1.25, attached blade, restored at the end, the
#              deeper single swing report)
#   lifecycle  pause and a level-up modal freeze records and flipbooks, travel
#              / result / Restart / Title clear and free everything, nothing
#              hits and no callback resolves anything afterwards
#   ab         two identical seeded Sun Lance runs, one with every instance
#              kept out of the draw buffer: damage / hit / ledger facts
#              identical in EVERY tick; instance counts sampled DURING the
#              barrage (shown > 0, hidden == 0; CPU-submitted counts, no GPU
#              read-back). STAGING (A/B only): the Arena's _process is off and
#              a test node calls the real Arena.advance_frame(physics delta)
#              once per physics tick after the actors' physics; ticks, advances
#              and simulated time are audited equal for both runs
#   budgets    fixed instance / transient / ribbon / afterimage caps, overflow
#              drops decoration only (counted), shared mesh and material, local
#              bounds far from the origin, the global RNG untouched
#
#   <godot_console.exe> --headless --path . --audio-driver Dummy --max-fps 60 \
#       --script res://tests/regression/ultimate_pixel.gd
# Prints "SECTION ...", "info:" and "ULTIMATE PIXEL checks=N failures=M
# sections=K/K"; exits 1 on any failure or incomplete section. All four
# persistence leases; the real settings / profile files are compared by
# SHA-256. The runner must also treat engine ERROR / SCRIPT ERROR lines as
# failures (a script cannot observe them).
# ---------------------------------------------------------------------------

const Fixture := preload("res://tests/support/ultimate_pixel_fixture.gd")
const Catalog := preload("res://scripts/ultimates/ultimate_catalog.gd")
const PixelArt := preload("res://scripts/presentation/ultimate_pixel_art.gd")
const PixelFx := preload("res://scripts/presentation/ultimate_pixel_fx.gd")
const GunArt := preload("res://scripts/presentation/gunslinger_pixel_art.gd")
const DamageSource := preload("res://scripts/combat/damage_source.gd")
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const SAINT_POOL := "res://data/hazards/saint_pool.tres"
const ABOMINATION := "res://data/enemies/dune_abomination.tres"
# Explicit hostile profiles: the boss pattern data and the explicit-attack fixture of the Last
# Harvest protection probe (loaded at runtime; a Node fixture is never preloaded).
const ABOMINATION_BOSS := "res://data/bosses/dune_abomination.tres"
const EXPLICIT_SOURCE := "res://tests/fixtures/explicit_attack_source.gd"
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
const WALKER := Fixture.WALKER
const TANK := Fixture.TANK
const FLOW_PLAYING := 0
const FLOW_PAUSED := 1
const FLOW_UPGRADE := 2
const FLOW_RESULT := 3
# The Ultimate refinements add 11 cells (DRAGON_SHOT 2, FAN_SPARK 3, SWEEP 2 x 3) and
# the engulfing body fire's BLAZE 6 variants x 4 frames = 24.
# Three additional star frames on a direct Crossfire hit.
const EXPECTED_CELLS := 106
# Minimum checks per section = the checks a passing run executes there
# (counted from the source; no padding).
const SECTION_MINIMUMS := {"art": 10, "sun": 15, "crossfire": 24, "harvest": 15, "preserved": 16, "lifecycle": 13, "ab": 5,
	"budgets": 8}


# A/B ONLY (the same test-only pattern as tests/regression/pursuer_pixel.gd):
# drives the REAL Arena.advance_frame() once per physics tick with the physics
# delta, AFTER every default-priority _physics_process (player, enemies,
# Arena) of that tick. The Arena's own _process is switched off while it runs,
# so the run loop never also advances on the variable PROCESS delta
# (--max-fps 60 alone gives 0..2 physics ticks per process frame). It calls
# nothing else: the Ultimate, its shots and the presentation keep their one
# production clock (Arena._physics_process -> UltimateController.advance).
# Every other section runs the ordinary arena loop.
class ArenaPhysicsDriver extends Node:
	var arena: Node = null
	var advances: int = 0
	var advanced_seconds: float = 0.0

	func _ready() -> void:
		process_physics_priority = 100000

	func _physics_process(delta: float) -> void:
		if arena == null or not is_instance_valid(arena):
			return
		arena.call("advance_frame", delta)
		advances += 1
		advanced_seconds += delta

var checks := 0
var failures := 0
var section := ""
var section_counts := {}
var gi: Node
var gl: Node
var ga: Node
var gp: Node
var session: Node
var _dash_lengths: Array[float] = []
var _dash_steps: Array[int] = []
var _harvest: RefCounted = null
var _causes: Dictionary = {}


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


func played(id: StringName) -> int:
	return int((ga.sfx_counts as Dictionary).get(id, 0))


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
	var saved_mode: int = session.selected_mode
	var saved_ultimates: Dictionary = (session.selected_ultimates as Dictionary).duplicate()
	gi.begin_debug_lease()
	gl.begin_debug_lease()
	ga.debug_persistence_leases += 1
	gp.begin_debug_lease()
	gl.set_locale_now("en")
	_test_art()
	await _test_sun()
	await _test_crossfire()
	await _test_harvest()
	await _test_preserved()
	await _test_lifecycle()
	await _test_ab()
	await _test_budgets()
	PixelFx.suppress_drawing = false
	Fixture.unpin_aim(gi)
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(6)
	session.selected_character = saved_character
	session.selected_mode = saved_mode
	session.selected_ultimates = saved_ultimates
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
	check(Fixture.file_stamps(PERSISTED) == stamps, "the real input/locale/audio/progress files are byte-identical (SHA-256)")
	var complete := 0
	for section_name: String in SECTION_MINIMUMS:
		var count := int(section_counts.get(section_name, 0))
		print("SECTION %s checks=%d" % [section_name, count])
		if count < int(SECTION_MINIMUMS[section_name]):
			failures += 1
			print("FAIL: SECTION INCOMPLETE %s (%d < %d)" % [section_name, count, int(SECTION_MINIMUMS[section_name])])
		else:
			complete += 1
	print("ULTIMATE PIXEL checks=%d failures=%d sections=%d/%d" % [checks, failures, complete, SECTION_MINIMUMS.size()])
	quit(0 if failures == 0 and complete == SECTION_MINIMUMS.size() else 1)


# ---------------------------------------------------------------- helpers --

func arena_with(ultimate_id: StringName, seed_value: int, character: int = -1) -> Node:
	return await Fixture.build_arena(self, gp, session, ultimate_id, seed_value, character)


func code_only(source: String) -> String:
	# GDScript / shader source without its comment lines and trailing comments.
	var lines := PackedStringArray()
	for line in source.split("\n"):
		var cut := line.find("#")
		var shader_cut := line.find("//")
		if shader_cut >= 0 and (cut < 0 or shader_cut < cut):
			cut = shader_cut
		lines.append(line.substr(0, cut) if cut >= 0 else line)
	return "\n".join(lines)


func uses_token(source: String, token: String) -> bool:
	return RegEx.create_from_string("\\b" + token + "\\b").search(code_only(source)) != null


func same_color(a: Color, b: Color) -> bool:
	return absf(a.r - b.r) < 0.01 and absf(a.g - b.g) < 0.01 and absf(a.b - b.b) < 0.01


func stored(color: Color) -> Color:
	# A palette colour as an RGBA8 image stores it.
	var probe := Image.create(1, 1, false, Image.FORMAT_RGBA8)
	probe.set_pixel(0, 0, Color(color.r, color.g, color.b, 1.0))
	return probe.get_pixel(0, 0)


func palette_of(kind: int, variant: int) -> Array:
	return PixelArt.spark_colors(variant) if kind == PixelArt.Kind.SPARK else PixelArt.colors_for(kind)


func opaque_count(image: Image) -> int:
	var count := 0
	for y in range(image.get_height()):
		for x in range(image.get_width()):
			if image.get_pixel(x, y).a >= 0.5:
				count += 1
	return count


func angle_between(a: Vector3, b: Vector3) -> float:
	return rad_to_deg(acos(clampf(a.normalized().dot(b.normalized()), -1.0, 1.0)))


func active_hazard(arena: Node, at: Vector3) -> Node3D:
	# A REAL ground hazard advanced by its own field until it can infect.
	var field: Node = arena.hazards
	field.call("request_hazard", load(SAINT_POOL), at, 0)
	field.call("flush_now")
	for attempt in range(40):
		var live: Array = field.call("live_hazards")
		for hazard: Node3D in live:
			if bool(hazard.call("can_infect")):
				return hazard
		field.call("advance", 0.25)
	return null


func staged_hazard(arena: Node, at: Vector3, definition: HazardDefinition) -> Node3D:
	# FIXTURE STAGING (one caller: the Last Harvest contact-protection probe).
	# THIS request's own hazard, built from an explicit test-local
	# HazardDefinition: admitted by the real HazardField (request_hazard, its
	# own flush, sanitized() clamps), walked through its real WARNING by the
	# field's own advance() exactly like active_hazard() above, and from then
	# on aged only by the Arena's ordinary run loop. No phase is set, frozen or
	# forged; the shared .tres and production timing are never touched.
	var field: Node = arena.hazards
	var before: Array = field.call("live_hazards")
	if not bool(field.call("request_hazard", definition, at, 0)):
		return null
	field.call("flush_now")
	var staged: Node3D = null
	for hazard: Node3D in field.call("live_hazards"):
		if not before.has(hazard):
			staged = hazard
	for attempt in range(40):
		if staged == null or not is_instance_valid(staged):
			return null
		if bool(staged.call("can_infect")):
			return staged
		field.call("advance", 0.25)
	return null


func watch(enemy: Node3D) -> int:
	# Records the killing DamageSource kind of one enemy at its `defeated`
	# signal (the corpse is freed shortly afterwards and never read again).
	var id := enemy.get_instance_id()
	enemy.connect(&"defeated", func(dead: Node3D) -> void: _causes[dead.get_instance_id()] = int(dead.get("death_cause")))
	return id


func cause_of(id: int) -> int:
	return int(_causes.get(id, -1))


func ultimate_nodes(node: Node) -> int:
	var count := 0
	if node.has_meta(&"ultimate_effect") and not node.is_queued_for_deletion():
		count += 1
	for child in node.get_children():
		count += ultimate_nodes(child)
	return count


# -------------------------------------------------------------------- art --

func _test_art() -> void:
	begin("art")
	PixelArt.prewarm()
	var builds := PixelArt.atlas_builds
	PixelArt.atlas_texture()
	PixelArt.upright_quad()
	PixelArt.crescent_material()
	check(PixelArt.atlas_builds == builds and builds == 1 and PixelArt.cell_count() == EXPECTED_CELLS,
		"one shared atlas of %d cells, built once (%d cells, %d builds)" % [EXPECTED_CELLS, PixelArt.cell_count(), builds])
	var binary := true
	var in_palette := true
	var outlined := true
	var distinct := true
	var hairlines := true
	var tiled_crossfire := not PixelArt.is_hairline(PixelArt.Kind.TRACER)
	var tracer_pixels: Array[int] = [0, 0, 0]
	var palettes_ok := true
	for table: Array in [PixelArt.SUN_COLORS, PixelArt.GRAVITY_COLORS, PixelArt.CROSS_COLORS, PixelArt.DRAGON_COLORS,
			PixelArt.TITAN_COLORS, PixelArt.HARVEST_COLORS]:
		var outline: Color = table[PixelArt.K_OUTLINE]
		palettes_ok = palettes_ok and table.size() - 1 >= 5 and table.size() - 1 <= 9 and maxf(outline.r, maxf(outline.g, outline.b)) > 0.05
	var previous_images := {}
	for key: int in PixelArt.cell_keys():
		var id := PixelArt.decode_key(key)
		var image := PixelArt.cell_image(id.x, id.y, id.z)
		var table := palette_of(id.x, id.y)
		var known: Array[Color] = []
		for index in range(1, table.size()):
			known.append(stored(table[index] as Color))
		var outline_color := stored(table[PixelArt.K_OUTLINE] as Color)
		var opaque_rows := {}
		var painted_colors := {}
		for y in range(image.get_height()):
			for x in range(image.get_width()):
				var texel := image.get_pixel(x, y)
				if texel.a > 0.0 and texel.a < 1.0:
					binary = false
				if texel.a < 0.5:
					continue
				opaque_rows[y] = true
				painted_colors[texel] = true
				var found := false
				for color in known:
					found = found or same_color(color, texel)
				in_palette = in_palette and found
				if PixelArt.is_hairline(id.x):
					continue
				var edge := false
				for offset: Vector2i in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
					var at := Vector2i(x, y) + offset
					# Ribbons and tracers tile along x: left / right canvas borders are
					# seams, not painted edges.
					if id.x in [PixelArt.Kind.RIBBON, PixelArt.Kind.TRACER] and (at.x < 0 or at.x >= image.get_width()):
						continue
					if at.x < 0 or at.y < 0 or at.x >= image.get_width() or at.y >= image.get_height() or image.get_pixelv(at).a < 0.5:
						edge = true
				if edge and not same_color(texel, outline_color):
					outlined = false
		if PixelArt.is_hairline(id.x):
			hairlines = hairlines and opaque_rows.size() == 1 and image.get_height() == 3
		if id.x == PixelArt.Kind.TRACER:
			tiled_crossfire = tiled_crossfire and image.get_size() == Vector2i(72, 11) and opaque_rows.size() >= 7 \
				and painted_colors.size() >= 4 and image.get_pixel(0, 5).a == 1.0 and image.get_pixel(71, 5).a == 1.0
			tracer_pixels[id.z] = opaque_count(image)
		var family := Vector2i(id.x, id.y)
		if id.x != PixelArt.Kind.MOTE and id.x != PixelArt.Kind.RIM and id.x != PixelArt.Kind.GUARD and id.x != PixelArt.Kind.ECHO:
			if previous_images.has(family) and (previous_images[family] as Image).get_data() == image.get_data():
				distinct = false
			previous_images[family] = image
	check(binary, "every atlas texel is fully transparent or fully opaque (alpha 0 / 1)")
	check(in_palette and palettes_ok, "six stepped family palettes of 5..7 colours with a tinted (never black) outline; every texel is in its family table")
	check(outlined, "every painted edge texel of every non-hairline cell is the tinted dark outline")
	check(distinct, "consecutive frames of every animated cell differ (stepped drawings, no blending)")
	check(hairlines, "radius / guard cells are ONE solid texel row (hairlines)")
	check(tiled_crossfire and tracer_pixels[0] > tracer_pixels[1] and tracer_pixels[1] > tracer_pixels[2] and tracer_pixels[2] > 0,
		"Crossfire's three 72 x 11 tracer tiles have connected seams, multiple colours and progressively fewer painted texels")
	var blade := PixelArt.cell_image(PixelArt.Kind.CRESCENT, 0, 0)
	var eye := PixelArt.eye_centre()
	var pupil := blade.get_pixel(floori(eye.x), floori(eye.y))
	var ring := blade.get_pixel(floori(eye.x + 3.6), floori(eye.y))
	var cyan := 0
	for y in range(blade.get_height()):
		for x in range(blade.get_width()):
			if blade.get_pixel(x, y).a >= 0.5 and same_color(blade.get_pixel(x, y), stored(PixelArt.TITAN_COLORS[5] as Color)):
				cyan += 1
	var echo := PixelArt.cell_image(PixelArt.Kind.ECHO, 0, 0)
	print("info: art crescent %dx%d opaque=%d cyan_edge=%d echo_opaque=%d extent=%.2f m" % [blade.get_width(), blade.get_height(),
		opaque_count(blade), cyan, opaque_count(echo), PixelArt.crescent_extent()])
	check(same_color(pupil, stored(PixelArt.TITAN_COLORS[6] as Color)) and same_color(ring, stored(PixelArt.TITAN_COLORS[2] as Color))
		and cyan >= 40 and float(opaque_count(echo)) < float(opaque_count(blade)) * 0.6 and PixelArt.crescent_extent() >= 2.0,
		"the Titan crescent carries its violet EYE (dark pupil, violet ring), a jagged cyan edge, hollow echoes and is > 2 m long")
	var core: Rect2i = PixelArt.cell(PixelArt.Kind.CORE, 0, 0)[0]
	var flame: Rect2i = PixelArt.cell(PixelArt.Kind.FLAME, PixelArt.FLAME_PRIMARY, 0)[0]
	var small_flame: Rect2i = PixelArt.cell(PixelArt.Kind.FLAME, PixelArt.FLAME_INHERITED, 0)[0]
	check(core.size == Vector2i(24, 24) and flame.size == Vector2i(10, 14) and small_flame.size == Vector2i(8, 11)
		and is_equal_approx(PixelArt.PIXEL_SIZE, 0.055),
		"documented sizes at 0.055 m per texel: the ~20 x 20 core, the 8 x 12 body flame, the 6 x 9 inherited flame (+ outline)")
	var fx_source := FileAccess.get_file_as_string("res://scripts/presentation/ultimate_pixel_fx.gd")
	var clean := true
	for shader_source: String in [GunArt.SHADER_CODE, PixelArt.SHADER_CODE, PixelFx.ACCENT_SHADER_CODE]:
		clean = clean and not uses_token(shader_source, "TIME") and not uses_token(shader_source, "depth_test_disabled")
	for token: String in ["create_tween", "Timer", "randf", "randi", "randf_range", "RandomNumberGenerator"]:
		clean = clean and not uses_token(fx_source, token)
	for effect_name: String in ["sun_lance", "gravity_core", "crossfire", "dragon_breath", "titan_scythe", "last_harvest"]:
		var effect_source := FileAccess.get_file_as_string("res://scripts/ultimates/effects/%s_effect.gd" % effect_name)
		for token: String in ["create_tween", "Timer", "randf", "randi", "RandomNumberGenerator"]:
			clean = clean and not effect_source.is_empty() and not uses_token(effect_source, token)
	check(clean and uses_token("x = sin(TIME); // TIME", "TIME") and not uses_token("# TIME\n// TIME\nx = 1", "TIME"),
		"no executable shader TIME, no tween / timer / RNG in the renderer or the six effects (scanner positive + negative controls)")


# -------------------------------------------------------------------- sun --

func _collect_shots(lance: RefCounted, into: Dictionary) -> void:
	for record: Dictionary in lance.call("shot_records"):
		var direction: Vector3 = record["direction"]
		into[int(record["serial"])] = [int(record["volley"]), int(record["lance"]), snappedf(direction.x, 0.00001), snappedf(direction.z, 0.00001)]


func _test_sun() -> void:
	begin("sun")
	var arena: Node = await arena_with(Catalog.SUN_LANCE, 5101)
	var controller: Node = arena.ultimates
	Fixture.pin_aim(gi, arena, Vector3.RIGHT)
	var target := Fixture.spawn(arena, TANK, Vector3(6.0, 0.0, 0.0), 500.0)
	var outside := Fixture.spawn(arena, TANK, Vector3(12.0, 0.0, 9.0), 500.0)
	var d := float(controller.reference_damage())
	await physics(2)
	# x100 enemy-health unit (reference damage D): the reference
	# damage D is x100, old 1.0 -> new 100.0 (the pistol's whole trigger budget).
	# Every assertion below stays D-relative (shot_damage = 2/3 D = 66.67 now).
	check(await Fixture.activate(self, arena) and near(d, 100.0), "the real action activates Sun Lance (D = the pistol's whole trigger budget)")
	var lance: RefCounted = controller.effect
	var fx: Node = controller.pixel_fx
	check(near(float(lance.get("shot_damage")), d * 40.0 / 60.0) and near(float(lance.call("shots_per_second")), 60.0)
		and bool(arena.player.ultimate_attack_locked), "60 real shots per second at 2/3 D each; the normal trigger is locked")
	var first: Array = []
	for record: Dictionary in lance.call("shot_records"):
		if int(record["volley"]) == 0:
			first.append(record)
	var fan_ok := first.size() == 5
	for record: Dictionary in first:
		var want := Vector3.RIGHT.rotated(Vector3.UP, deg_to_rad(Catalog.sun_lance_angle(0, int(record["lance"]))))
		fan_ok = fan_ok and (record["direction"] as Vector3).is_equal_approx(want) and angle_between(record["direction"], Vector3.RIGHT) <= 20.001
	check(fan_ok, "the first volley is 5 real lances on the catalog fan, all inside +-20 degrees of the aim")
	# Swept motion: every surviving shot advances exactly speed x delta per step.
	var before := {}
	for record: Dictionary in lance.call("shot_records"):
		before[int(record["serial"])] = record
	await physics_frame
	var moved := 0
	var exact := true
	for record: Dictionary in lance.call("shot_records"):
		var serial := int(record["serial"])
		if not before.has(serial) or float(record["travelled"]) >= float(record["limit"]) - 0.001:
			continue
		moved += 1
		exact = exact and near(float(record["travelled"]) - float((before[serial] as Dictionary)["travelled"]), 90.0 / 60.0, 0.001)
	check(moved >= 5 and exact, "every live shot is a MOVING record: +1.5 m (90 m/s x 1/60 s) per physics step (%d shots)" % moved)
	fx.call("refresh")
	var heads: Array = []
	for record: Dictionary in lance.call("shot_records"):
		heads.append(record["head"])
	var drawn_on_head := 0
	for item: Dictionary in fx.call("live_items"):
		if int(item["kind"]) != PixelArt.Kind.LANCE:
			continue
		for head: Vector3 in heads:
			if (item["point"] as Vector3).distance_to(head) < 0.001:
				drawn_on_head += 1
				break
	check(heads.size() >= 5 and drawn_on_head == heads.size() and int(fx.call("live_count", PixelArt.Kind.LANCE)) == heads.size(),
		"EVERY live shot is drawn as its own lance with its tip on the real head (%d / %d)" % [drawn_on_head, heads.size()])
	var fired_before: int = lance.get("shots_fired")
	var peak_live := 0
	for step in range(60):
		await physics_frame
		peak_live = maxi(peak_live, int(lance.call("live_shot_count")))
	check(int(lance.get("shots_fired")) - fired_before == 60, "exactly 60 real shots in 60 physics steps (%d)" % (int(lance.get("shots_fired")) - fired_before))
	check(peak_live >= 10 and peak_live <= int(Catalog.tuning(Catalog.SUN_LANCE)["max_live_shots"]),
		"10..48 distinct live shots at once (peak %d): moving packets, never five static beams" % peak_live)
	# The live aim steers NEW volleys; shots in flight keep their line.
	Fixture.pin_aim(gi, arena, Vector3.FORWARD)
	await physics(12)
	var newest := -1
	for record: Dictionary in lance.call("shot_records"):
		newest = maxi(newest, int(record["volley"]))
	var steered := newest >= 0
	for record: Dictionary in lance.call("shot_records"):
		if int(record["volley"]) == newest:
			steered = steered and angle_between(record["direction"], Vector3.FORWARD) <= 20.001
	check(steered, "the newest volley follows the LIVE aim (all lances within 20 degrees of the new direction)")
	Fixture.pin_aim(gi, arena, Vector3.RIGHT)
	await physics(steps(4.2))
	check(not controller.is_busy() and not bool(arena.player.ultimate_attack_locked) and int(lance.get("volleys_emitted")) == 60
		and int(lance.get("shots_fired")) == 300, "the window ends after 5 s: 60 volleys, 300 shots, the lock released")
	check(near(Fixture.health_lost(target), 40.0 * d, 0.001) and int(lance.get("budget_capped")) > 0,
		"the per-target ledger caps the activation at exactly 40 D (%.3f); extra hits were refused" % Fixture.health_lost(target))
	check(near(Fixture.health_lost(outside), 0.0) and controller.owned_visuals().is_empty(),
		"a body outside the fan took nothing; the barrage's visuals are gone")
	# Split 0 == Split max: the same serials, volleys, lances and directions.
	var logs: Array = []
	var damages: Array = []
	for ranks: int in [0, 4]:
		var split: Node = await arena_with(Catalog.SUN_LANCE, 5102)
		Fixture.pin_aim(gi, split, Vector3.RIGHT)
		var applied := 0
		for index in range(ranks):
			if bool(split.player.apply_upgrade(&"split_shot")):
				applied += 1
		await physics(2)
		var split_d := float(split.ultimates.reference_damage())
		var activated: bool = await Fixture.activate(self, split)
		var split_lance: RefCounted = split.ultimates.effect
		var seen := {}
		for step in range(40):
			_collect_shots(split_lance, seen)
			await physics_frame
		var early := {}
		for serial: int in seen:
			if serial <= 25:
				early[serial] = seen[serial]
		logs.append(early)
		damages.append([activated, applied, split_d, float(split_lance.get("shot_damage")),
			int((split.player.get_stats() as WeaponStats).projectile_count)])
		if ranks == 4:
			# A long stall: at most 3 volleys are emitted in one step, the rest dropped.
			var emitted_before: int = split_lance.get("volleys_emitted")
			split_lance.call("advance", 1.0, split.ultimates.context)
			var in_limit := true
			for record: Dictionary in split_lance.call("shot_records"):
				in_limit = in_limit and float(record["travelled"]) <= float(record["limit"]) + 0.0001
			check(int(split_lance.get("volleys_emitted")) - emitted_before <= 3 and int(split_lance.get("volleys_dropped")) >= 8
				and int(split_lance.call("live_shot_count")) <= 48 and in_limit,
				"a 1 s stall emits at most 3 volleys and DROPS the rest (%d dropped); no shot passes its limit" % int(split_lance.get("volleys_dropped")))
		(split.ultimates as Node).cancel_for_travel()
	print("info: sun split logs %d / %d serials; %s" % [(logs[0] as Dictionary).size(), (logs[1] as Dictionary).size(), str(damages)])
	check((logs[0] as Dictionary).size() == 25 and logs[0] == logs[1] and int((damages[1] as Array)[4]) > int((damages[0] as Array)[4]),
		"Split 0 and Split max emit IDENTICAL shots (25 serials: volley, lance, direction) although the pistol fires %d vs %d projectiles"
		% [int((damages[0] as Array)[4]), int((damages[1] as Array)[4])])
	check(bool((damages[0] as Array)[0]) and bool((damages[1] as Array)[0])
		and near(float((damages[0] as Array)[3]), float((damages[0] as Array)[2]) * 40.0 / 60.0)
		and near(float((damages[1] as Array)[3]), float((damages[1] as Array)[2]) * 40.0 / 60.0),
		"the shot damage is 2/3 D in both runs: never multiplied by the lance count or by Split Shot")
	# Walls clip the REAL swept paths.
	var walled: Node = await arena_with(Catalog.SUN_LANCE, 5103)
	Fixture.pin_aim(gi, walled, Vector3.RIGHT)
	var hero: Node3D = walled.player
	Fixture.add_wall(walled, hero.global_position + Vector3(4.0, 1.0, 0.0), Vector3(0.5, 3.0, 40.0))
	var hidden := Fixture.spawn(walled, TANK, Vector3(8.0, 0.0, 0.0), 50.0)
	await physics(3)
	var wall_ok: bool = await Fixture.activate(self, walled)
	var walled_lance: RefCounted = walled.ultimates.effect
	var past_wall := 0
	var sampled := 0
	for step in range(steps(1.5)):
		await physics_frame
		for record: Dictionary in walled_lance.call("shot_records"):
			sampled += 1
			if (record["head"] as Vector3).x > hero.global_position.x + 3.76:
				past_wall += 1
	check(wall_ok and sampled > 50 and past_wall == 0 and int(walled_lance.get("walls_clipped")) > 0
		and near(Fixture.health_lost(hidden), 0.0),
		"a wall clips the real paths: no shot head ever passes it (%d samples) and nothing behind it is hit" % sampled)
	(walled.ultimates as Node).cancel_for_travel()


# -------------------------------------------------------------- crossfire --

func _test_crossfire() -> void:
	begin("crossfire")
	var arena: Node = await arena_with(Catalog.CROSSFIRE, 5201)
	var controller: Node = arena.ultimates
	var hero: Node3D = arena.player
	# Crossfire impact cluster: the crossing shots form a cluster around the
	# aimed hit (no screen-wide ladder); the sideways corridor is the
	# cluster's cross line at the 20 m kill probe.
	var stage := Fixture.clear_bearing(arena, 46.0, 2.5, 19.5, 6.5)
	check(not stage.is_empty(), "staging: an aim bearing with a cactus-free 46 m forward and 6.5 m sideways corridor exists")
	if stage.is_empty():
		return
	var aim: Vector3 = stage["aim"]
	var side: Vector3 = stage["side"]
	Fixture.pin_aim(gi, arena, aim)
	var far := Fixture.spawn(arena, TANK, aim * 40.0, 200.0)
	var side_far := Fixture.spawn(arena, TANK, aim * 5.0 + side * 30.0, 200.0)
	var between := Fixture.spawn(arena, WALKER, aim * 6.25 + side * 12.0, 200.0)
	var behind := Fixture.spawn(arena, WALKER, aim * -6.0, 200.0)
	var d := float(controller.reference_damage())
	await physics(2)
	# x100 enemy-health unit (reference damage D): the shotgun's
	# TOTAL trigger budget D is x100, old 5.0 -> new 500.0. All later damage,
	# kinematic and geometry assertions stay D-relative / unit-free.
	check(await Fixture.activate(self, arena) and near(d, 500.0), "Crossfire activates (D = the shotgun's TOTAL trigger budget, 500.0)")
	var cross: RefCounted = controller.effect
	var pellets := int((hero.call("get_stats") as WeaponStats).projectile_count)
	# The RENDER camera is moved 700 m away: damage must not depend on it.
	var camera: Camera3D = arena.camera
	var camera_home := camera.global_transform
	camera.top_level = true
	camera.global_position = hero.global_position + Vector3(500.0, 16.0, 500.0)
	var direct_before: int = arena.combat.direct_hits
	Fixture.fire(arena, aim)
	# Everything below is read in the firing call's own stack frame.
	var far_distance := Vector2(far.global_position.x - hero.global_position.x, far.global_position.z - hero.global_position.z).length()
	check(near(Fixture.health_lost(far), d / float(pellets), 0.001) and far_distance >= 39.9,
		"IMMEDIATE forward hit %.1f m away (beyond the old 9 / 16 / 22 / 28 m reaches): exactly ONE pellet's damage (%.3f)"
		% [far_distance, Fixture.health_lost(far)])
	var far_impact: Dictionary = cross.call("last_impact")
	check(bool(far_impact.get("primary", false)) and int(far_impact.get("target", 0)) == far.get_instance_id()
		and _flat_gap(far_impact["point"] as Vector3, far.global_position) <= float(far.call("get_body_radius")) + 0.05,
		"the cluster formed ON the real impact at the aimed body %.1f m away" % far_distance)
	check(near(Fixture.health_lost(side_far), 0.0) and near(Fixture.health_lost(between), 0.0) and near(Fixture.health_lost(behind), 0.0),
		"bodies far from the impact and a body behind the player are untouched (no screen-wide ladder)")
	var reach := float(cross.get("max_reach_seen"))
	check(camera.global_position.distance_to(hero.global_position) > 600.0 and is_finite(reach) and reach >= 44.0 - 0.01
		and reach < float(Catalog.tuning(Catalog.CROSSFIRE)["safe_reach"]) and int(cross.get("scans_truncated")) == 0,
		"camera-independent and finite: the render camera stood %.0f m away; the reach followed the farthest target (%.1f m), no INF / NaN"
		% [camera.global_position.distance_to(hero.global_position), reach])
	camera.top_level = false
	camera.global_transform = camera_home
	check(int(arena.combat.direct_hits) == direct_before + 1 and int(cross.get("pellets_resolved")) == pellets
		and int(cross.get("pellet_hits")) == 1 and int(cross.get("cross_hits")) == 0,
		"attribution kept apart: ONE direct PROJECTILE hit (the pellet); the aimed body never takes cluster damage")
	# LEGAL real-trigger path (the shipped shotgun has max_ricochets 0): every
	# pellet of this REAL trigger drew exactly ONE straight leg from the muzzle,
	# and the one struck pellet's leg ends ON the far body, not past it.
	var real_legs: Array = cross.call("last_forward")
	var real_muzzle := Fixture.muzzle(arena)
	var forward_cap := int(Catalog.tuning(Catalog.CROSSFIRE)["max_forward_tracers"])
	var one_leg_each := real_legs.size() == mini(pellets, forward_cap)
	var struck_legs := 0
	for entry: Dictionary in real_legs:
		var leg_from: Vector3 = entry["from"]
		var leg_to: Vector3 = entry["to"]
		one_leg_each = one_leg_each and int(entry["leg"]) == 0 and int(entry["legs"]) == 1 and leg_from.distance_to(real_muzzle) < 0.01
		if bool(entry["struck"]):
			struck_legs += 1
			one_leg_each = one_leg_each and Vector2(leg_to.x - far.global_position.x, leg_to.z - far.global_position.z).length() <= 2.0
	check(one_leg_each and struck_legs == 1 and int(cross.get("ricochet_legs")) == 0 and int(cross.get("max_legs_pellet")) == 1,
		"REAL trigger, legal build: %d pellets = %d single straight legs from the muzzle; the struck leg ends on the far body (no ricochet leg exists)"
		% [pellets, real_legs.size()])
	var held := [Fixture.health_lost(far), Fixture.health_lost(side_far)]
	await physics(steps(1.0))
	check(near(Fixture.health_lost(far), float(held[0])) and near(Fixture.health_lost(side_far), float(held[1]))
		and int(arena.bullets.get_child_count()) == 0, "never doubled: no pellet is still flying and no hit arrives later")
	# Kill attribution: a pellet kill is a direct weapon kill, a layer kill is not.
	var pellet_victim := Fixture.spawn(arena, WALKER, aim * 20.0, 0.01, 1)
	# On the cluster's cross line 5.4 m beside the 20 m impact, between pellet rays.
	var layer_victim := Fixture.spawn(arena, WALKER, aim * (20.0 - float(pellet_victim.call("get_body_radius"))) + side * 5.4, 0.01, 1)
	await physics(2)
	var direct_kills: int = arena.direct_weapon_kills
	var kills: int = arena.kill_count
	Fixture.fire(arena, aim)
	check(bool(pellet_victim.get("is_dead")) and int(pellet_victim.get("death_cause")) == DamageSource.PROJECTILE
		and bool(layer_victim.get("is_dead")) and int(layer_victim.get("death_cause")) == DamageSource.ULTIMATE,
		"a pellet kill is PROJECTILE, a crossing-layer kill is ULTIMATE (both in the firing call)")
	await physics(3)
	check(int(arena.kill_count) == kills + 2 and int(arena.direct_weapon_kills) == direct_kills + 1,
		"two kills through the ONE pipeline; only the pellet kill is a direct weapon kill")
	# The per-trigger budget, nearest to the impact first: 15 bodies ON the
	# cluster lines around an aimed body 12 m out (Fixture.cluster_crowd; the
	# offsets are (forward, lateral) in the aim's own basis).
	var aimed := Fixture.spawn(arena, TANK, aim * 12.0, 500.0)
	var row: Array[Node3D] = []
	for offset: Vector3 in Fixture.cluster_crowd(12.0 - float(aimed.call("get_body_radius"))):
		row.append(Fixture.spawn(arena, WALKER, aim * offset.x + side * offset.z, 500.0))
	await physics(2)
	var side_before := Fixture.health_lost(side_far)
	var hits_before: int = cross.get("cross_hits")
	var refusals_before: int = cross.get("cap_refusals")
	Fixture.fire(arena, aim)
	var struck := 0
	var nearest_only := true
	for index in range(row.size()):
		var lost := Fixture.health_lost(row[index])
		if lost > 0.0:
			struck += 1
			# cluster_crowd's three farthest bodies: indices 7, 12 (5.03 m) and 4 (5.6 m).
			nearest_only = nearest_only and index != 4 and index != 7 and index != 12 and near(lost, 0.3 * d, 0.001)
	check(struck == 12 and nearest_only and int(cross.get("cross_hits")) - hits_before == 12 and near(Fixture.health_lost(side_far), side_before)
		and int(cross.get("max_group_hits")) == 12 and int(cross.get("cap_refusals")) - refusals_before == 3,
		"at most 12 targets x 0.3 D per trigger, the twelve NEAREST the impact; the 3 farther bodies are refused (%d struck, %d refusals)"
		% [struck, int(cross.get("cap_refusals")) - refusals_before])
	var follow := AttackPayload.from_stats(hero.call("get_stats")).make_follow_up(0.6)
	var volleys_before: int = cross.get("volleys_resolved")
	cross.call("on_trigger", Fixture.muzzle(arena), aim, follow, controller.context)
	check(int(cross.get("follow_ups_ignored")) == 1 and int(cross.get("volleys_resolved")) == volleys_before,
		"a Double Blast follow-up adds no supplemental volley")
	var fx: Node = controller.pixel_fx
	check(int(fx.call("transient_count", PixelArt.Kind.TRACER)) <= 72 and int(fx.call("transient_count", PixelArt.Kind.SPARK)) <= 28
		and int(cross.get("max_rays_trigger")) <= 3 * 6 + 16 + 8 and int(cross.get("max_scan_seen")) <= 240,
		"bounded: <= 72 tracers, <= 28 sparks, <= 42 rays (8 aim sweeps, 18 line, 16 sight) and one <= 240 enemy pass per trigger")
	# After the window the shotgun is the ordinary shotgun again.
	cross.set("remaining", 0.05)
	await physics(3)
	var far_before := Fixture.health_lost(far)
	var resolved_before: int = cross.get("pellets_resolved")
	Fixture.fire(arena, aim)
	var flying := 0
	for bullet: Node in arena.bullets.get_children():
		if not bool(bullet.get("instant")) and not bullet.is_queued_for_deletion():
			flying += 1
	check(not controller.is_busy() and flying == pellets and near(Fixture.health_lost(far), far_before)
		and int(cross.get("pellets_resolved")) == resolved_before,
		"after the window: %d ordinary pellets FLY, nothing hits instantly, no callback resolves anything" % flying)
	# Walls (inside the cactus-free home tile).
	var walled: Node = await arena_with(Catalog.CROSSFIRE, 5202)
	Fixture.pin_aim(gi, walled, Vector3.RIGHT)
	var wall_hero: Node3D = walled.player
	Fixture.add_wall(walled, wall_hero.global_position + Vector3(4.0, 1.0, 0.0), Vector3(0.5, 3.0, 16.0))
	Fixture.add_wall(walled, wall_hero.global_position + Vector3(2.5, 1.0, 6.0), Vector3(6.0, 3.0, 0.5))
	var hidden: Array[Node3D] = [Fixture.spawn(walled, TANK, Vector3(10.0, 0.0, 0.0), 200.0),
		Fixture.spawn(walled, TANK, Vector3(8.0, 0.0, -3.0), 200.0)]
	var shielded := Fixture.spawn(walled, TANK, Vector3(2.5, 0.0, 9.0), 200.0)
	var open_side := Fixture.spawn(walled, TANK, Vector3(2.5, 0.0, -9.0), 200.0)
	await physics(3)
	var walled_ok: bool = await Fixture.activate(self, walled)
	var walled_cross: RefCounted = walled.ultimates.effect
	Fixture.fire(walled, Vector3.RIGHT)
	var walled_impact: Dictionary = walled_cross.call("last_impact")
	check(walled_ok and near(Fixture.health_lost(hidden[0]) + Fixture.health_lost(hidden[1]), 0.0)
		and int(walled_cross.get("misses")) == 1 and (walled_impact["point"] as Vector3).x <= wall_hero.global_position.x + 3.76
		and int(walled_cross.get("layers_blocked")) >= 1,
		"a wall across the aim stops the pellets and the aim: the miss fizzles ON the wall; lines centred inside it are not emitted")
	check(near(Fixture.health_lost(open_side), 0.0) and near(Fixture.health_lost(shielded), 0.0) and int(walled_cross.get("cross_hits")) == 0,
		"a fizzling miss deals no secondary damage anywhere (no fabricated target)")
	var clipped := true
	for layer: Dictionary in walled_cross.call("last_layers"):
		for end: Vector3 in [layer["to"] as Vector3, layer["from"] as Vector3]:
			clipped = clipped and end.x <= wall_hero.global_position.x + 3.76 and end.z <= wall_hero.global_position.z + 5.76
	check(clipped, "every fizzle line's real end stops at the walls (never drawn through them)")
	(walled.ultimates as Node).cancel_for_travel()
	await _probe_ricochet_legs()
	# A run WITHOUT an Ultimate: no sink, no renderer, the ordinary shotgun.
	var plain: Node = await arena_with(&"", 5203, 2)
	Fixture.pin_aim(gi, plain, Vector3.RIGHT)
	await physics(2)
	Fixture.fire(plain, Vector3.RIGHT)
	var plain_flying := 0
	for bullet: Node in plain.bullets.get_children():
		if not bool(bullet.get("instant")):
			plain_flying += 1
	check(not (plain.combat.ultimate_shot_sink as Callable).is_valid() and not (plain.combat.titan_swing_sink as Callable).is_valid()
		and plain.ultimates.pixel_fx == null and plain_flying == pellets and get_nodes_in_group(PixelFx.GROUP).is_empty(),
		"a run without an Ultimate has no sink and no renderer; its pellets fly as ever (%d)" % plain_flying)


func _flat_gap(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()


func _last_bullet(arena: Node) -> Node:
	var holder: Node = arena.bullets
	return holder.get_child(holder.get_child_count() - 1) if holder.get_child_count() > 0 else null


func _probe_ricochet_legs() -> void:
	# SUPPLEMENTAL CONFIGURED-PAYLOAD PROBE. NOT a legal build: the shipped
	# shotgun has max_ricochets 0, so no real Scattergunner trigger can
	# ricochet (the legal real-trigger path is proven above: one straight leg
	# per pellet). bullet.gd resolve_instant nevertheless runs the generic
	# Pierce / Ricochet sweep, so this probe covers that promised path narrowly:
	# a payload built from the hero's real stats with ONLY its secondary-hit
	# budgets configured (pierce 0, ricochet 1, range 6 m) goes through the
	# REAL CombatController.spawn_bullet, the real ultimate_shot_sink, the
	# running Crossfire effect, a REAL bullet node and real physics rays. No
	# skill is unlocked, no weapon data is edited, no effect state is set.
	var probe: Node = await arena_with(Catalog.CROSSFIRE, 5204)
	Fixture.pin_aim(gi, probe, Vector3.RIGHT)
	var hero: Node3D = probe.player
	var home := hero.global_position
	# RIGHT: first body straight ahead, the ricochet target round the corner,
	# and a pillar standing ON the false straight line muzzle -> final end.
	var first_body := Fixture.spawn(probe, TANK, Vector3(8.0, 0.0, 0.0), 200.0)
	var corner_body := Fixture.spawn(probe, TANK, Vector3(8.0, 0.0, 4.0), 200.0)
	Fixture.add_wall(probe, home + Vector3(4.0, 1.0, 1.65), Vector3(0.6, 3.0, 0.6))
	# LEFT: the ricochet target stands BEHIND a wall.
	var left_body := Fixture.spawn(probe, TANK, Vector3(-8.0, 0.0, 0.0), 200.0)
	var walled_body := Fixture.spawn(probe, TANK, Vector3(-8.0, 0.0, -5.0), 200.0)
	Fixture.add_wall(probe, home + Vector3(-8.0, 1.0, -2.5), Vector3(4.0, 3.0, 0.5))
	await physics(3)
	var activated: bool = await Fixture.activate(self, probe)
	var cross: RefCounted = probe.ultimates.effect
	var fx: Node = probe.ultimates.pixel_fx
	var combat: Node = probe.combat
	var origin := Fixture.muzzle(probe)
	var payloads: Array[AttackPayload] = []
	for serial in range(3):
		var configured := AttackPayload.from_stats(hero.call("get_stats"))
		configured.pierce = 0
		configured.ricochet = 1
		configured.ricochet_range = 6.0
		configured.ricochet_damage_keep = 0.5
		configured.attack_id = 990001 + serial
		payloads.append(configured)
	var stock_ricochet := int((hero.call("get_stats") as WeaponStats).ricochet)
	# 1) One real bullet RIGHT: first body, then the corner body.
	combat.call("spawn_bullet", origin, Vector3.RIGHT, payloads[0], false)
	var bullet := _last_bullet(probe)
	var legs: Array = cross.call("last_forward")
	var bullet_legs := PackedVector3Array()
	var hit_log: Array[int] = []
	if bullet != null:
		bullet_legs = bullet.get("instant_legs")
		hit_log = bullet.get("hit_log")
	var first_lost := Fixture.health_lost(first_body)
	var corner_lost := Fixture.health_lost(corner_body)
	check(activated and stock_ricochet == 0 and bullet != null and bool(bullet.get("instant")) and bullet.is_queued_for_deletion()
		and hit_log == [first_body.get_instance_id(), corner_body.get_instance_id()] and int(bullet.get("ricochets_done")) == 1
		and first_lost > 0.0 and corner_lost > 0.0 and int(cross.get("pellets_resolved")) == 1 and int(cross.get("pellet_hits")) == 1
		and int(cross.get("ricochet_legs")) == 1 and int(cross.get("max_legs_pellet")) == 2,
		"SUPPLEMENTAL configured-payload probe (not a legal build; the stock shotgun has ricochet %d): ONE real bullet through the real sink hits the first body, ricochets ONCE and hits the corner body, each exactly once"
		% stock_ricochet)
	var two_legs := legs.size() == 2 and bullet_legs.size() == 4
	var false_end := origin
	if two_legs:
		var leg_a: Dictionary = legs[0]
		var leg_b: Dictionary = legs[1]
		var a_from: Vector3 = leg_a["from"]
		var a_to: Vector3 = leg_a["to"]
		var b_from: Vector3 = leg_b["from"]
		var b_to: Vector3 = leg_b["to"]
		false_end = b_to
		var turn := angle_between(a_to - a_from, b_to - b_from)
		print("info: crossfire probe legs %s -> %s | %s -> %s turn=%.1f deg" % [str(a_from), str(a_to), str(b_from), str(b_to), turn])
		two_legs = int(leg_a["leg"]) == 0 and int(leg_b["leg"]) == 1 and int(leg_a["legs"]) == 2 and int(leg_b["legs"]) == 2 \
			and a_from.distance_to(origin) < 0.01 and absf(a_to.z - origin.z) < 0.01 and a_to.x < first_body.global_position.x \
			and _flat_gap(a_to, first_body.global_position) <= 2.0 and _flat_gap(a_to, b_from) < 0.001 \
			and _flat_gap(b_to, corner_body.global_position) <= 2.0 and b_to.z > a_to.z + 1.0 and turn > 45.0 \
			and bullet_legs[0].is_equal_approx(a_from) and bullet_legs[1].is_equal_approx(a_to) \
			and bullet_legs[2].is_equal_approx(b_from) and bullet_legs[3].is_equal_approx(b_to)
	check(two_legs, "the recorded AND drawn path is the two ACTUAL legs: muzzle -> impact on the first body, then from that corner -> impact on the corner body")
	# The false line (muzzle -> final end) is what the old single tracer drew.
	var tracer_mids: Array[Vector3] = []
	for record: Dictionary in fx.call("transients"):
		if int(record["kind"]) == PixelArt.Kind.TRACER:
			tracer_mids.append(record["point"])
	var false_mid := (origin + false_end) * 0.5
	var no_false_line := legs.size() == 2 and tracer_mids.size() == 2
	var legs_clear := legs.size() == 2
	for entry: Dictionary in legs:
		var mid: Vector3 = ((entry["from"] as Vector3) + (entry["to"] as Vector3)) * 0.5
		var drawn := false
		for tracer_mid in tracer_mids:
			drawn = drawn or _flat_gap(tracer_mid, mid) < 0.01
		no_false_line = no_false_line and drawn
		legs_clear = legs_clear and Fixture.world_clear(probe, entry["from"], entry["to"])
	for drawn_mid in tracer_mids:
		no_false_line = no_false_line and _flat_gap(drawn_mid, false_mid) > 0.5
	check(no_false_line and legs_clear and not Fixture.world_clear(probe, origin, false_end),
		"WALL: independent world rays find the pillar ON the straight line muzzle -> final end and nothing on either real leg; exactly the two legs are tracers, none joins the muzzle to the ricochet end")
	# 2) A repeat (new attack id) LEFT: the redirected leg is stopped by a wall.
	combat.call("spawn_bullet", origin, Vector3.LEFT, payloads[1], false)
	var left_bullet := _last_bullet(probe)
	var left_legs: Array = cross.call("last_forward")
	var left_log: Array[int] = []
	if left_bullet != null:
		left_log = left_bullet.get("hit_log")
	var wall_face := home.z - 2.25
	var stopped := left_legs.size() == 2 and left_bullet != null and left_bullet != bullet
	for entry: Dictionary in left_legs:
		stopped = stopped and int(entry["pellet"]) == 2
	if stopped:
		var wall_end: Vector3 = (left_legs[1] as Dictionary)["to"]
		print("info: crossfire probe wall leg ends at %s (wall face z=%.2f)" % [str(wall_end), wall_face])
		stopped = absf(wall_end.z - wall_face) < 0.02 and _flat_gap(wall_end, walled_body.global_position) > 2.0 \
			and _flat_gap((left_legs[0] as Dictionary)["to"], (left_legs[1] as Dictionary)["from"]) < 0.001
	var left_lost := Fixture.health_lost(left_body)
	check(stopped and left_log == [left_body.get_instance_id()] and int(left_bullet.get("ricochets_done")) == 1 and left_lost > 0.0
		and near(Fixture.health_lost(walled_body), 0.0) and near(Fixture.health_lost(first_body), first_lost)
		and near(Fixture.health_lost(corner_body), corner_lost),
		"CORNER + WALL: a ricochet towards a body behind a wall draws its second leg only up to the wall face; that body is untouched, and the repeat REPLACED the previous trigger's legs")
	# A second resolve of the same bullet is refused: no leg, no hit, no damage.
	var replay_ok := left_bullet != null
	if left_bullet != null:
		left_bullet.call("resolve_instant", 60.0)
		replay_ok = (left_bullet.get("instant_legs") as PackedVector3Array).size() == 4 and int(left_bullet.get("hit_count")) == 1 \
			and near(Fixture.health_lost(left_body), left_lost)
	# 3) The trigger cap counts LEGS: 8 bullets x 2 legs under one attack id.
	var cap := int(Catalog.tuning(Catalog.CROSSFIRE)["max_forward_tracers"])
	var refused_before: int = cross.get("tracers_refused")
	var drawn_before: int = cross.get("forward_tracers")
	for index in range(8):
		combat.call("spawn_bullet", origin, Vector3.RIGHT, payloads[2], false)
	var capped: Array = cross.call("last_forward")
	# The bullet script's own bound, read from the live bullet at run time (the
	# script is never preloaded here: it names an autoload).
	var newest := _last_bullet(probe)
	var leg_bound := 0
	var newest_points := -1
	if newest != null:
		leg_bound = int((newest.get_script() as GDScript).get_script_constant_map().get("MAX_INSTANT_LEGS", 0))
		newest_points = (newest.get("instant_legs") as PackedVector3Array).size()
	check(replay_ok and capped.size() == cap and int(cross.get("forward_tracers")) - drawn_before == cap
		and int(cross.get("tracers_refused")) - refused_before == 16 - cap and int(cross.get("ricochet_legs")) == 10
		and int(fx.call("transient_count", PixelArt.Kind.TRACER)) <= 72
		and newest_points == 4 and leg_bound == 10 and newest_points <= 2 * leg_bound,
		"BOUNDED: a resolved bullet refuses a second resolve; 16 legs of one trigger draw exactly the %d-tracer cap and count %d refusals; the record never exceeds the cap"
		% [cap, 16 - cap])
	# Nothing flies or lands later, and a cancellation clears the record.
	var totals := [Fixture.health_lost(first_body), Fixture.health_lost(corner_body), Fixture.health_lost(left_body)]
	await physics(steps(0.5))
	var flying: int = probe.bullets.get_child_count()
	(probe.ultimates as Node).cancel_for_travel()
	check(flying == 0 and near(Fixture.health_lost(first_body), float(totals[0])) and near(Fixture.health_lost(corner_body), float(totals[1]))
		and near(Fixture.health_lost(left_body), float(totals[2])) and near(Fixture.health_lost(walled_body), 0.0)
		and (cross.call("last_forward") as Array).is_empty() and int(fx.call("transient_count", PixelArt.Kind.TRACER)) == 0,
		"no duplicate damage: no bullet is left flying and no hit lands later; the cancellation clears every recorded leg and tracer")


# ---------------------------------------------------------------- harvest --

func _on_dash_step(from: Vector3, to: Vector3) -> void:
	if _harvest == null:
		return
	var index := int(_harvest.get("dash_index"))
	while _dash_lengths.size() <= index:
		_dash_lengths.append(0.0)
		_dash_steps.append(0)
	_dash_lengths[index] += Vector2(to.x - from.x, to.z - from.z).length()
	_dash_steps[index] += 1


func _test_harvest() -> void:
	begin("harvest")
	var arena: Node = await arena_with(Catalog.LAST_HARVEST, 5301)
	var controller: Node = arena.ultimates
	var player: Node3D = arena.player
	var combat: Node = arena.combat
	Fixture.pin_aim(gi, arena, Vector3.RIGHT)
	# Three REAL damage sources of the player, all off the cutting lane.
	var biter := Fixture.spawn(arena, WALKER, Vector3(0.0, 0.0, 14.0), 50.0)
	var boss := Fixture.spawn(arena, ABOMINATION, Vector3(0.0, 0.0, -14.0), 100.0)
	boss.set_physics_process(false)
	boss.set("state", 1)
	# FIXTURE STAGING (this probe only): the shipped Saint pool infects for
	# 0.6 s, far less than the nine-dash sequence, so it would expire in the
	# middle of the protection probe. A DUPLICATE of its definition gets an
	# active lifetime that covers the whole sequence (nine dashes, every gap,
	# the final gap) plus a wide margin for the run loop's wall-clock delta;
	# everything else is the shipped data. The shared resource is not edited
	# (asserted below) and every other hazard in this suite uses active_hazard.
	var harvest_tuning := Catalog.tuning(Catalog.LAST_HARVEST)
	var sequence_seconds := float(harvest_tuning["dashes"]) * (float(harvest_tuning["dash_seconds"]) + float(harvest_tuning["gap"]))
	var shared_pool := load(SAINT_POOL) as HazardDefinition
	var shared_active := float(shared_pool.active_seconds)
	var probe_pool := shared_pool.duplicate() as HazardDefinition
	probe_pool.active_seconds = minf(2.0 * sequence_seconds + 6.0, HazardDefinition.HARD_MAX_ACTIVE_SECONDS)
	var hazard := staged_hazard(arena, player.global_position + Vector3(-12.0, 0.0, -12.0), probe_pool)
	# On the lane: a durable target every dash crosses, and a weak one.
	var lane_target := Fixture.spawn(arena, TANK, Vector3(4.0, 0.0, 0.0), 500.0)
	var weak_id := watch(Fixture.spawn(arena, WALKER, Vector3(6.0, 0.0, 0.0), 0.01, 1))
	var d := float(controller.reference_damage())
	# CHANGED CONTRACT (body contact never hurts):
	# OLD the probe judged a plain Walker body and an idle boss body as real
	# infection sources; NEW every enemy body is harmless (refused as harmless
	# BEFORE the protection check), so the "enemy" and "boss" roles are the
	# explicit-attack fixture carrying the REAL shipped profiles (walker.tres
	# melee 25 HP + infects; the Abomination's charge pattern 40 HP) and reach
	# the SAME production judge path as every non-melee attack. The real
	# bodies stay spawned (unchanged staging); the hazard stays the real field.
	var source_script := load(EXPLICIT_SOURCE) as GDScript
	var enemy_attack: Node3D = source_script.new()
	enemy_attack.call(&"configure_from_melee", load(WALKER) as EnemyDefinition)
	arena.add_child(enemy_attack)
	var boss_attack: Node3D = source_script.new()
	boss_attack.call(&"configure_from_pattern", (load(ABOMINATION_BOSS) as BossDefinition).patterns[0])
	arena.add_child(boss_attack)
	await physics(2)
	check(hazard != null and bool(hazard.call("can_infect")) and bool(boss_attack.call("can_infect"))
		and bool(enemy_attack.call("can_infect")) and not bool(boss.call("can_infect")) and bool(biter.call("can_infect")),
		"staging: an enemy attack, a boss attack and an ACTIVE ground hazard can all really hit (the idle boss body cannot)")
	var staged_active := float((hazard.get("definition") as HazardDefinition).active_seconds) if hazard != null else 0.0
	check(hazard != null and probe_pool != shared_pool and near(staged_active, float(probe_pool.active_seconds))
		and staged_active >= sequence_seconds + 6.0 and float((load(SAINT_POOL) as HazardDefinition).active_seconds) == shared_active
		and shared_active < sequence_seconds,
		"fixture staging: the probe hazard is a DUPLICATED definition admitted by the real HazardField, active %.2f s >= the %.3f s sequence + 6 s; the shared Saint pool keeps its %.2f s" % [
		staged_active, sequence_seconds, shared_active])
	arena.run_state.immunity_remaining = 0.0
	var hits_before: int = arena.run_state.hits_taken
	var refused_before: int = combat.ultimate_protected_contacts
	var direct_kills: int = arena.direct_weapon_kills
	var kills: int = arena.kill_count
	_dash_lengths.clear()
	_dash_steps.clear()
	_harvest = controller.effect
	player.connect(&"ultimate_dash_step", _on_dash_step)
	ga.reset_stats()
	var cue_before := int((controller.context.cue_requests as Dictionary).get(&"ultimate_last_harvest", 0))
	Fixture.fill_charge(arena)
	await physics_frame
	Input.action_press(&"ultimate")
	await physics(2)
	Input.action_release(&"ultimate")
	var harvest: RefCounted = controller.effect
	check(int(controller.activations) == 1 and bool(player.call("is_ultimate_protected")) and bool(player.ultimate_motion_locked)
		and not bool(player.call("is_contact_protected")),
		"activated by the real action: its OWN protection and the motion lock from the first step (never Sand Step protection)")
	var sampled := 0
	var unprotected := 0
	var phases := {}
	var judged := {"enemy": 0, "boss": 0, "hazard": 0}
	# A sampled step in which a source was freed or could not infect is a
	# FAILURE of the probe (counted here), never a silently skipped sample.
	var missed := {"enemy": 0, "boss": 0, "hazard": 0}
	var sources: Array = [["enemy", enemy_attack], ["boss", boss_attack], ["hazard", hazard]]
	var accepted := 0
	var guard_drawn := 0
	var peak_ribbons := 0
	var aim_set_for := -1
	var guard := 0
	var fx: Node = controller.pixel_fx
	while controller.is_busy() and guard < steps(7.0):
		guard += 1
		var phase := int(harvest.get("phase"))
		phases[phase] = int(phases.get(phase, 0)) + 1
		sampled += 1
		if not bool(player.call("is_ultimate_protected")):
			unprotected += 1
		if phase == 2 and int(harvest.get("dash_index")) > aim_set_for:
			aim_set_for = int(harvest.get("dash_index"))
			Fixture.pin_aim(gi, arena, Vector3.LEFT if aim_set_for % 2 == 0 else Vector3.RIGHT)
		# The PRODUCTION judge for each source, every sampled step.
		for entry: Array in sources:
			# Validity BEFORE any typed binding: a freed instance cannot be
			# assigned to a Node3D variable.
			var candidate: Variant = entry[1]
			if not is_instance_valid(candidate):
				missed[entry[0]] = int(missed[entry[0]]) + 1
				continue
			var source: Node3D = candidate
			if not bool(source.call("can_infect")):
				missed[entry[0]] = int(missed[entry[0]]) + 1
				continue
			judged[entry[0]] = int(judged[entry[0]]) + 1
			if bool(combat.call("judge_contact", source)):
				accepted += 1
		if int(fx.call("live_count", PixelArt.Kind.GUARD)) > 0:
			guard_drawn += 1
		peak_ribbons = maxi(peak_ribbons, int(fx.call("ribbon_count")))
		await physics_frame
	player.disconnect(&"ultimate_dash_step", _on_dash_step)
	_harvest = null
	print("info: harvest sampled=%d phases=%s judged=%s missed=%s accepted=%d lengths=%s steps=%s guard_steps=%d peak_ribbons=%d" % [sampled,
		str(phases), str(judged), str(missed), accepted, str(_dash_lengths), str(_dash_steps), guard_drawn, peak_ribbons])
	var outlived := 0
	for entry: Array in sources:
		var survivor: Variant = entry[1]
		if is_instance_valid(survivor) and bool((survivor as Node3D).call("can_infect")):
			outlived += 1
	var hazard_alive: bool = is_instance_valid(hazard)
	var hazard_age := float(hazard.get("phase_time")) if hazard_alive else -1.0
	print("info: harvest staged hazard active %.3f of %.2f s after the sequence; sources still infectious=%d/3" % [hazard_age,
		staged_active, outlived])
	check(outlived == 3 and hazard_alive and hazard_age > 0.0 and hazard_age < staged_active
		and int(missed["enemy"]) + int(missed["boss"]) + int(missed["hazard"]) == 0,
		"all THREE sources stayed alive and infectious through the WHOLE sequence and its cleanup: no sampled step was skipped (%s), the real field aged the hazard %.3f s of %.2f s" % [
		str(missed), hazard_age, staged_active])
	var lengths_ok := _dash_lengths.size() == 9
	var speed_ok := _dash_steps.size() == 9
	for index in range(_dash_lengths.size()):
		lengths_ok = lengths_ok and _dash_lengths[index] >= 7.9 and _dash_lengths[index] <= 8.05
		speed_ok = speed_ok and _dash_steps[index] >= 7 and _dash_steps[index] <= 9
	check(lengths_ok and int(harvest.get("dashes_started")) == 9, "exactly NINE real dashes of 8 m each (%s)" % str(_dash_lengths))
	check(speed_ok, "each dash takes 7..9 physics steps: 8 m in ~0.125 s, i.e. 64 m/s (%s steps)" % str(_dash_steps))
	check(sampled >= steps(3.125) and unprotected == 0 and int(phases.get(1, 0)) > 0 and int(phases.get(2, 0)) > 0,
		"protected in EVERY sampled step: dashes, gaps and phase boundaries (%d steps)" % sampled)
	check(int(judged["enemy"]) == sampled and int(judged["boss"]) == sampled and int(judged["hazard"]) == sampled and accepted == 0
		and int(arena.run_state.hits_taken) == hits_before,
		"all THREE sources (enemy contact, boss contact, ground hazard) were judged in EVERY sampled step (%s of %d) and none was accepted" % [
		str(judged), sampled])
	check(int(combat.ultimate_protected_contacts) - refused_before >= int(judged["enemy"]) + int(judged["boss"]) + int(judged["hazard"]),
		"every judged contact was refused by the Ultimate-owned protection")
	check(near(Fixture.health_lost(lane_target), 18.0 * d, 0.001) and int(harvest.get("max_hits_in_dash")) <= 24,
		"a target cut once by every dash took 9 x 2 D = 18 D: the changed maximum, never divided down (%.3f)" % Fixture.health_lost(lane_target))
	check(cause_of(weak_id) == DamageSource.ULTIMATE and int(arena.kill_count) == kills + 1
		and int(arena.direct_weapon_kills) == direct_kills, "a cut kill is ONE ULTIMATE kill and never a direct weapon kill")
	check(int(harvest.get("dash_cues")) == 9
		and int((controller.context.cue_requests as Dictionary).get(&"ultimate_last_harvest", 0)) - cue_before == 9,
		"ONE cut cue per executed dash: nine requests, none ahead of a dash")
	check(guard_drawn >= sampled - 2 and peak_ribbons >= 2 and peak_ribbons <= 4 and int(fx.get("ribbons_started")) == 9
		and int(fx.get("afterimages_spawned")) == 9,
		"presentation follows the real state: the guard rim while protected, one ribbon and one afterimage per REAL dash, at most 4 ribbons live")
	check(not controller.is_busy() and not bool(player.call("is_ultimate_protected")) and int(harvest.get("protection_releases")) == 1
		and not bool(player.ultimate_motion_locked) and controller.owned_visuals().is_empty(),
		"completion releases the protection exactly once, the lock and every trail")
	# FIXTURE CLEANUP: the long-lived probe hazard is retired through the
	# field's own eviction (it stops infecting at once), so the check below
	# judges a FRESH shipped Saint pool with its shipped timing.
	arena.hazards.call("evict_kind", probe_pool.id)
	var after_hazard := active_hazard(arena, player.global_position + Vector3(-10.0, 0.0, 10.0))
	check(after_hazard != null and bool(combat.call("judge_contact", after_hazard)) and int(arena.run_state.hits_taken) == hits_before + 1,
		"right after the sequence a real hazard contact is accepted again: the gate WAS the protection")
	arena.run_state.immunity_remaining = 1.0e6
	# A THIN wall at 64 m/s: the swept motion never tunnels it.
	var walled: Node = await arena_with(Catalog.LAST_HARVEST, 5302)
	var runner: Node3D = walled.player
	Fixture.pin_aim(gi, walled, Vector3.RIGHT)
	var wall_x := runner.global_position.x + 3.0
	Fixture.add_wall(walled, Vector3(wall_x, 1.0, runner.global_position.z), Vector3(0.1, 3.0, 12.0))
	var beyond := Fixture.spawn(walled, TANK, Vector3(4.2, 0.0, 0.0), 200.0)
	await physics(3)
	var wall_ok: bool = await Fixture.activate(self, walled)
	var worst_x := -1.0e9
	var wall_steps := 0
	while (walled.ultimates as Node).is_busy() and wall_steps < steps(7.0):
		wall_steps += 1
		worst_x = maxf(worst_x, runner.global_position.x)
		await physics_frame
	var walled_harvest: RefCounted = walled.ultimates.effect
	check(wall_ok and int(walled_harvest.get("dashes_started")) == 9 and worst_x <= wall_x - 0.05 - 0.3
		and near(Fixture.health_lost(beyond), 0.0),
		"a 0.1 m wall stops all nine 64 m/s dashes (never past x = %.2f, reached %.2f); nothing behind it is cut" % [wall_x - 0.05, worst_x])
	# A result in the middle of a dash: only the Ultimate's own locks go.
	var lost: Node = await arena_with(Catalog.LAST_HARVEST, 5303)
	var faller: Node3D = lost.player
	Fixture.pin_aim(gi, lost, Vector3.RIGHT)
	Fixture.spawn(lost, TANK, Vector3(6.0, 0.0, 0.0), 500.0)
	faller.call("grant_ultimate_protection", &"probe_owner")
	await physics(2)
	Fixture.fill_charge(lost)
	var began: bool = (lost.ultimates as Node).request_activation()
	await physics(3)
	var mid_dash: bool = faller.call("is_ultimate_dashing")
	var lost_effect: RefCounted = lost.ultimates.effect
	lost.finish_run(false, &"hit")
	var hits_at_cancel: int = lost.ultimates.context.hits_dealt
	var cues_at_cancel: int = lost_effect.get("dash_cues")
	var owners: Array = faller.call("ultimate_protection_owners")
	check(began and mid_dash and not bool(faller.call("is_ultimate_dashing")) and not bool(faller.ultimate_motion_locked)
		and owners.size() == 1 and owners.has(&"probe_owner"),
		"a result mid-dash stops the dash and releases ONLY the Ultimate's own protection and lock (another owner stays)")
	await frames(40)
	check(int(lost.flow_state) == FLOW_RESULT and int(lost.ultimates.context.hits_dealt) == hits_at_cancel
		and int(lost_effect.get("dash_cues")) == cues_at_cancel and int(lost_effect.get("dashes_started")) == 1
		and not (lost.ultimates as Node).is_busy(),
		"nothing after the cancellation: no later hit, no later dash, no later cue")
	faller.call("release_ultimate_protection", &"probe_owner")


# -------------------------------------------------------------- preserved --

func _test_preserved() -> void:
	begin("preserved")
	# GRAVITY CORE: rules unchanged, quiet local feedback scoped to its source.
	var arena: Node = await arena_with(Catalog.GRAVITY_CORE, 5401)
	var controller: Node = arena.ultimates
	Fixture.pin_aim(gi, arena, Vector3.RIGHT)
	var normal := Fixture.spawn(arena, TANK, Vector3(3.5, 0.0, 2.6), 200.0)
	var boss_like := Fixture.spawn(arena, TANK, Vector3(1.2, 0.0, 3.0), 200.0)
	boss_like.add_to_group(&"bosses")
	var doomed_id := watch(Fixture.spawn(arena, WALKER, Vector3(2.4, 0.0, -1.2), 0.01, 1))
	var tuning := Catalog.tuning(Catalog.GRAVITY_CORE)
	var d := float(controller.reference_damage())
	await physics(3)
	var start_normal := normal.global_position
	var start_boss := boss_like.global_position
	var direct_kills: int = arena.direct_weapon_kills
	# The enemy's hit-flash tween object BEFORE any tick (a new flash would
	# replace it with a new Tween).
	var flash_before: Variant = normal.get("hit_tween")
	ga.reset_stats()
	check(await Fixture.activate(self, arena) and float(tuning["duration"]) == 7.0 and float(tuning["radius"]) == 4.0
		and float(tuning["tick_d"]) == 0.5 and float(tuning["pull_speed"]) == 3.0, "Gravity Core activates with its unchanged numbers")
	var core: RefCounted = controller.effect
	await physics(steps(2.0))
	var hit_sound := StringName((normal.get("definition") as EnemyDefinition).hit_sound)
	var flash: Variant = normal.get("hit_tween")
	# Every tick that reached this body dealt exactly tick_d x D (0.5 D): its
	# loss is a whole number of such ticks, never more than the ticks so far.
	var tick_damage := float(tuning["tick_d"]) * d
	var ticks_taken := roundi(Fixture.health_lost(normal) / tick_damage)
	check(Fixture.health_lost(normal) > 0.0 and int(core.get("tick_hits")) > 0 and is_same(flash, flash_before)
		and (hit_sound == &"" or played(hit_sound) == 0)
		and ticks_taken >= 1 and ticks_taken <= int(core.get("ticks_done"))
		and near(Fixture.health_lost(normal), float(ticks_taken) * tick_damage, 0.001),
		"ticks of exactly 0.5 D damage the cluster WITHOUT a per-target hit flash or hit sound (%d tick hits, %d x 0.5 D on the body, %s played %d)"
		% [int(core.get("tick_hits")), ticks_taken, hit_sound, played(hit_sound)])
	controller.context.strike(normal, 0.01, DamageSource.ULTIMATE)
	var other_flash: Variant = normal.get("hit_tween")
	check(other_flash != null and not is_same(other_flash, flash_before) and DamageSource.is_ultimate(DamageSource.ULTIMATE_FIELD)
		and DamageSource.is_secondary(DamageSource.ULTIMATE_FIELD)
		and not DamageSource.is_direct_weapon(DamageSource.ULTIMATE_FIELD) and not DamageSource.is_periodic(DamageSource.ULTIMATE_FIELD),
		"the suppression is scoped to the Gravity source: any other ULTIMATE hit still flashes; the kind keeps every ULTIMATE rule")
	check(cause_of(doomed_id) == DamageSource.ULTIMATE_FIELD and int(arena.direct_weapon_kills) == direct_kills, "a tick kill is an Ultimate kill, never a direct weapon kill")
	var moved := Fixture.health_lost(normal) > 0.0 and Vector2(normal.global_position.x - start_normal.x, normal.global_position.z - start_normal.z).length() > 0.5
	check(moved and boss_like.global_position.distance_to(start_boss) < 0.01 and int(core.get("max_tick_hits")) <= 16
		and float(core.get("travelled")) > 3.5 and float(core.get("travelled")) < 4.5,
		"pull, boss immunity, the 16-target tick and the 2 m/s travel are unchanged")
	var fx: Node = controller.pixel_fx
	var core_position: Vector3 = core.get("core_position")
	var rim_ok := int(fx.call("live_count", PixelArt.Kind.RIM)) == 20
	for item: Dictionary in fx.call("live_items"):
		if int(item["kind"]) == PixelArt.Kind.RIM:
			var point: Vector3 = item["point"]
			rim_ok = rim_ok and absf(Vector2(point.x - core_position.x, point.z - core_position.z).length() - 4.0) <= 0.06
	var inward := true
	for index in range(PixelFx.MOTES):
		var mote_outer := PixelFx._mote_point(Vector3.ZERO, 1.0, 4.0, index, 0.1)
		var mote_inner := PixelFx._mote_point(Vector3.ZERO, 1.0, 4.0, index, 0.9)
		inward = inward and Vector2(mote_inner.x, mote_inner.z).length() < Vector2(mote_outer.x, mote_outer.z).length() - 1.5 \
			and absf(atan2(mote_inner.z, mote_inner.x) - atan2(mote_outer.z, mote_outer.x)) > 0.2
	check(int(fx.call("live_count", PixelArt.Kind.CORE)) == 1 and rim_ok and int(fx.call("live_count", PixelArt.Kind.MOTE)) == PixelFx.MOTES
		and inward, "one small core, an OPEN dashed outline ON the true 4 m radius (20 dashes), 18 motes on inward CURVED paths")
	await physics(steps(5.3))
	check(not controller.is_busy() and int(core.get("ticks_done")) == 28 and controller.owned_visuals().is_empty(),
		"the core ends after 7 s with exactly 28 ticks; its visuals are gone")
	# DRAGON BREATH: budgets unchanged, the report replaces the normal blast.
	var dragon_arena: Node = await arena_with(Catalog.DRAGON_BREATH, 5402)
	var dragon_controller: Node = dragon_arena.ultimates
	Fixture.pin_aim(gi, dragon_arena, Vector3.RIGHT)
	var targets: Array[Node3D] = []
	for z: float in [-0.9, 0.0, 0.9]:
		for x: float in [2.5, 3.3]:
			targets.append(Fixture.spawn(dragon_arena, TANK, Vector3(x, 0.0, z), 300.0))
	var dragon_d := float(dragon_controller.reference_damage())
	await physics(3)
	var dragon_ok: bool = await Fixture.activate(self, dragon_arena)
	var dragon: RefCounted = dragon_controller.effect
	ga.reset_stats()
	Fixture.fire(dragon_arena, Vector3.RIGHT)
	var dragon_fx: Node = dragon_controller.pixel_fx
	check(dragon_ok and played(&"ultimate_dragon_shot") == 1 and played(&"shotgun_blast") == 0
		and int(dragon_fx.call("transient_count", PixelArt.Kind.DRAGON_FLASH)) == 1,
		"ONE ultimate_dragon_shot report and ONE ignition flash per trigger, never the normal blast on top")
	await physics(8)
	var primaries := 0
	for target in targets:
		var record: Dictionary = dragon.call("burn_of", target)
		if not record.is_empty() and not bool(record["inherited"]):
			primaries += 1
	check(primaries >= 1 and primaries <= 3 and int(dragon.get("spreads_queued")) == primaries
		and int(dragon.get("spread_applied")) <= 2 * primaries,
		"at most 3 primary ignitions per trigger, one immediate spread each to at most 2 (%d primaries)" % primaries)
	check(int(dragon_fx.call("live_count", PixelArt.Kind.FLAME)) == int(dragon.call("burn_count")) and int(dragon.call("burn_count")) <= 32,
		"one core body flame per live burn (%d; G revision 1 adds the engulfing BLAZE tongues around it)" % int(dragon.call("burn_count")))
	await physics(steps(3.3))
	var primary_damage := 0.0
	for target in targets:
		primary_damage = maxf(primary_damage, float(target.get("burn_damage_taken")))
	check(near(primary_damage, 6.0 * 0.15 * dragon_d, 0.001), "a primary burn still deals 6 ticks of 0.15 D (%.3f)" % primary_damage)
	var primary := Fixture.spawn(dragon_arena, TANK, Vector3(-4.0, 0.0, 0.0), 300.0)
	var fresh: Array[Node3D] = [Fixture.spawn(dragon_arena, TANK, Vector3(-6.0, 0.0, 0.0), 300.0),
		Fixture.spawn(dragon_arena, TANK, Vector3(-5.0, 0.0, 1.8), 300.0), Fixture.spawn(dragon_arena, TANK, Vector3(-5.0, 0.0, -1.8), 300.0)]
	await physics(2)
	dragon.call("apply_burn", primary, float(dragon.get("primary_tick")), false, dragon_controller.context)
	# x100 enemy-health unit (same as in
	# ultimate_playtest_rework.gd): the forced killing blow is x100,
	# old 99999 -> new 9999900. A Tank x300 now has 600 x 300 = 180000 HP
	# (was 1800), so 99999 no longer killed it and the death burst never fired.
	primary.call("take_attributed_hit", 9999900.0, DamageSource.PROJECTILE)
	await physics(2)
	var reached := 0
	for enemy in fresh:
		var burn: Dictionary = dragon.call("burn_of", enemy)
		if not burn.is_empty() and bool(burn["inherited"]):
			reached += 1
	check(reached == 3 and int(dragon.call("burst_visual_count")) == 1 and int(dragon_fx.call("transient_count", PixelArt.Kind.EMBER)) >= 12,
		"the death burst still ignites 3 fresh neighbours (inherited, no further spread) and shows ONE burst with its radius / link embers")
	dragon_controller.cancel_for_travel()
	# TITAN SCYTHE: numbers unchanged, the blade attached and restored.
	var titan_arena: Node = await arena_with(Catalog.TITAN_SCYTHE, 5403)
	var titan_controller: Node = titan_arena.ultimates
	var reaper: Node3D = titan_arena.player
	Fixture.pin_aim(gi, titan_arena, Vector3.RIGHT)
	var stats: WeaponStats = reaper.call("get_stats")
	var inner := Fixture.spawn(titan_arena, TANK, Vector3(2.0, 0.0, 0.0), 300.0)
	var long_reach := Fixture.spawn(titan_arena, TANK, Vector3(stats.melee_reach * 2.2, 0.0, 0.0), 300.0)
	var beyond := Fixture.spawn(titan_arena, TANK, Vector3(stats.melee_reach * 2.5 + 1.6, 0.0, 0.0), 300.0)
	await physics(3)
	ga.reset_stats()
	Fixture.fire(titan_arena, Vector3.RIGHT)
	var base_hit := Fixture.health_lost(inner)
	var normal_pitch: float = reaper.get("last_report_pitch")
	var legacy_before: int = titan_arena.combat.legacy_slashes
	await physics(steps(0.8))
	for target in [inner, long_reach, beyond]:
		target.set("knockback_velocity", Vector3.ZERO)
	inner.global_position = reaper.global_position + Vector3(2.0, 0.0, 0.0)
	await physics(2)
	var titan_ok: bool = await Fixture.activate(self, titan_arena)
	var head := (reaper.get("weapon_mesh") as Node3D).get_node_or_null(^"Scythe/Head") as Node3D
	var plain_blade := head.get_node_or_null(^"Blade") as Node3D if head != null else null
	var titan_fx: Node = titan_controller.pixel_fx
	var blade := titan_fx.call("blade_node") as MeshInstance3D
	# Weapon looks: the shipped scythe look is the drawn scythe; it is scaled
	# once through the swing node and the crescent is VISIBLE on the head.
	var scythe_look := reaper.get("weapon_look_view") as Node3D
	if scythe_look != null:
		scythe_look.call("sync_pose")
	check(titan_ok and near(float((reaper.get("weapon_mesh") as Node3D).scale.x), 2.5) and blade != null and blade.get_parent() == head
		and plain_blade != null and not plain_blade.visible and near(blade.global_basis.x.length(), 1.0, 0.001)
		and blade.is_visible_in_tree() and scythe_look != null and scythe_look.is_visible_in_tree()
		and near(scythe_look.global_basis.x.length(), 2.5, 0.001),
		"the model is scaled x2.5 and the spectral crescent is attached to the REAL scythe head at 0.055 m per texel; the plain blade is hidden")
	var inner_before := Fixture.health_lost(inner)
	reaper.set("harvest_ready", false)
	ga.reset_stats()
	Fixture.fire(titan_arena, Vector3.RIGHT)
	check(near(Fixture.health_lost(inner) - inner_before, base_hit * 1.25, 0.001) and near(Fixture.health_lost(long_reach), base_hit * 1.25, 0.001)
		and near(Fixture.health_lost(beyond), 0.0), "x1.25 damage, the x2.5 reach hits, nothing beyond it: unchanged")
	var swing_cues := played(&"scythe_swing") + played(&"whirlwind") + played(&"harvest_swing")
	check(swing_cues == 1 and near(normal_pitch, 1.0) and near(float(reaper.get("last_report_pitch")), 0.72)
		and int(titan_arena.combat.legacy_slashes) == legacy_before and int(titan_arena.combat.titan_swings_presented) == 1,
		"a Titan swing plays its ONE swing report deeper (pitch 0.72, was %.2f) and draws its cut arc instead of a filled sector" % normal_pitch)
	var arc_radius := 0.0
	for record: Dictionary in titan_fx.call("transients"):
		if int(record["kind"]) == PixelArt.Kind.ARC:
			var point: Vector3 = record["point"]
			arc_radius = maxf(arc_radius, Vector2(point.x - reaper.global_position.x, point.z - reaper.global_position.z).length())
	# History needs the first lag plus a full 12 Hz sampling interval if
	# the previous sample landed one tick before the first echo was ready.
	await physics(PixelFx.ECHO_LAGS[0] + steps(1.0 / PixelArt.FPS))
	check(near(arc_radius, stats.melee_reach * 2.5 - 0.15, 0.01) and int(titan_fx.call("echo_count")) <= PixelFx.MAX_ECHOES
		and int(titan_fx.call("echo_count")) >= 1,
		"the open cut arc lies on the real x2.5 reach (%.2f m) and at most two stepped echoes follow the blade (%d)" % [arc_radius,
		int(titan_fx.call("echo_count"))])
	var titan: RefCounted = titan_controller.effect
	titan.set("remaining", 0.02)
	await physics(3)
	# Updated expectation (weapon looks): the ordinary scythe is the drawn
	# look again at scale 1; the code-built steel blade returns to ITS state
	# under the look (hidden: one blade, never two).
	if scythe_look != null:
		scythe_look.call("sync_pose")
	check(not titan_controller.is_busy() and near(float((reaper.get("weapon_mesh") as Node3D).scale.x), 1.0)
		and not plain_blade.visible and scythe_look != null and scythe_look.is_visible_in_tree() and near(scythe_look.global_basis.x.length(), 1.0, 0.001)
		and titan_fx.call("blade_node") == null and not bool(reaper.call("has_ultimate_weapon_overlay"))
		and (reaper.get("ultimate_melee_modifier") as Dictionary).is_empty(),
		"the end restores the ordinary scythe look: scale 1, no second blade, the overlay removed, the modifier cleared")


# -------------------------------------------------------------- lifecycle --

func _test_lifecycle() -> void:
	begin("lifecycle")
	var arena: Node = await arena_with(Catalog.SUN_LANCE, 5501)
	var controller: Node = arena.ultimates
	Fixture.pin_aim(gi, arena, Vector3.RIGHT)
	Fixture.spawn(arena, TANK, Vector3(6.0, 0.0, 0.0), 500.0)
	await physics(2)
	check(await Fixture.activate(self, arena), "a barrage to freeze")
	var lance: RefCounted = controller.effect
	var fx: Node = controller.pixel_fx
	await physics(20)
	arena.toggle_pause()
	var frozen_records := str(lance.call("shot_records"))
	var frozen_fx := str(fx.call("transients")) + str(fx.call("live_items"))
	var frozen_remaining: float = lance.get("remaining")
	var frozen_hits: int = controller.context.hits_dealt
	await physics(30)
	check(int(arena.flow_state) == FLOW_PAUSED and str(lance.call("shot_records")) == frozen_records
		and str(fx.call("transients")) + str(fx.call("live_items")) == frozen_fx and near(float(lance.get("remaining")), frozen_remaining)
		and int(controller.context.hits_dealt) == frozen_hits, "pause freezes every shot record, flipbook, the window and all damage")
	arena.toggle_pause()
	await frames(2)
	# A real level-up choice freezes it too.
	arena.run_state.add_xp(arena.run_state.xp_to_next_level())
	arena.check_level_up()
	await frames(4)
	var modal_records := str(lance.call("shot_records"))
	var modal_clock: float = fx.call("clock")
	await physics(20)
	check(int(arena.flow_state) == FLOW_UPGRADE and str(lance.call("shot_records")) == modal_records
		and near(float(fx.call("clock")), modal_clock), "a level-up modal freezes the records and the presentation clock")
	var offer: Array[StringName] = arena.level_ups.current_offer
	arena.level_ups.choose(offer[0])
	await frames(4)
	check(int(arena.flow_state) == FLOW_PLAYING and controller.is_busy(), "the barrage resumes after the choice")
	# Travel: cancelled without a later hit; the presentation is empty.
	await physics(6)
	var hits_at_travel: int = controller.context.hits_dealt
	arena.travel.debug_enabled = true
	var travelled: bool = arena.travel.debug_travel_now(true)
	await frames(8)
	fx.call("refresh")
	check(travelled and not controller.is_busy() and not bool(arena.player.ultimate_attack_locked)
		and int(lance.call("live_shot_count")) == 0 and not bool(fx.call("has_content")) and int(fx.get("drawn_instances")) == 0,
		"travel ends the barrage: no shot record, the lock released, the presentation empty")
	await physics(40)
	check(int(controller.context.hits_dealt) == hits_at_travel and is_instance_valid(fx) and fx.get_parent() == controller,
		"no hit after the cancellation; the renderer survives the area swap (it is the controller's child, not an effect-root node)")
	# Result: Crossfire closes, the tracers go, nothing resolves afterwards.
	var cross_arena: Node = await arena_with(Catalog.CROSSFIRE, 5502)
	var cross_controller: Node = cross_arena.ultimates
	Fixture.pin_aim(gi, cross_arena, Vector3.RIGHT)
	Fixture.spawn(cross_arena, TANK, Vector3(10.0, 0.0, 0.0), 300.0)
	await physics(2)
	var cross_ok: bool = await Fixture.activate(self, cross_arena)
	Fixture.fire(cross_arena, Vector3.RIGHT)
	var cross_fx: Node = cross_controller.pixel_fx
	var cross: RefCounted = cross_controller.effect
	var tracers_live := int(cross_fx.call("transient_count"))
	cross_arena.finish_run(false, &"hit")
	await frames(6)
	check(cross_ok and tracers_live > 0 and int(cross_arena.flow_state) == FLOW_RESULT and bool(cross_controller.closed)
		and int(cross_fx.call("transient_count")) == 0 and cross_controller.owned_visuals().is_empty(),
		"a result closes the Ultimate and removes every tracer (%d were live)" % tracers_live)
	var resolved: int = cross.get("pellets_resolved")
	var seen: int = cross.get("triggers_seen")
	cross.call("on_trigger", Fixture.muzzle(cross_arena), Vector3.RIGHT, AttackPayload.from_stats(cross_arena.player.get_stats()),
		cross_controller.context)
	(cross_controller as Node).call("_on_shot_spawned", null, Vector3.ZERO, Vector3.RIGHT, null)
	check(int(cross.get("pellets_resolved")) == resolved and int(cross.get("triggers_seen")) == seen
		and not cross_controller.request_activation(), "after the result no callback resolves anything and nothing can activate")
	# Titan: Restart frees the old controller, renderer and overlay.
	var titan_arena: Node = await arena_with(Catalog.TITAN_SCYTHE, 5503)
	Fixture.pin_aim(gi, titan_arena, Vector3.RIGHT)
	await physics(2)
	var titan_ok: bool = await Fixture.activate(self, titan_arena)
	var old_controller: Node = titan_arena.ultimates
	var old_fx: Node = old_controller.pixel_fx
	var old_blade: Node = old_fx.call("blade_node")
	check(titan_ok and old_blade != null and ultimate_nodes(root) >= 2, "a Titan blade and the tagged view exist before Restart")
	titan_arena.toggle_pause()
	titan_arena.leave_paused_run(true)
	await frames(8)
	var fresh: Node = current_scene
	check(fresh != titan_arena and not is_instance_valid(old_controller) and not is_instance_valid(old_fx) and not is_instance_valid(old_blade),
		"Restart freed the old controller, its renderer and the attached blade")
	var fresh_fx: Node = fresh.ultimates.pixel_fx
	var fresh_head := (fresh.player.get("weapon_mesh") as Node3D).get_node_or_null(^"Scythe/Head/Blade") as Node3D
	var fresh_look := fresh.player.get("weapon_look_view") as Node3D
	check(fresh.ultimate_loadout == Catalog.TITAN_SCYTHE and fresh_fx != null and not bool(fresh_fx.call("has_content"))
		and fresh_head != null and not fresh_head.visible and fresh_look != null and fresh_look.is_visible_in_tree()
		and near(float(fresh.player.weapon_mesh.scale.x), 1.0)
		and not (fresh.ultimates as Node).charge.is_ready(),
		"the restarted run keeps the choice with an empty renderer, the ordinary scythe and an empty charge")
	fresh.toggle_pause()
	fresh.leave_paused_run(false)
	await frames(8)
	check(current_scene.scene_file_path.ends_with("title_screen.tscn") and ultimate_nodes(root) == 0
		and get_nodes_in_group(PixelFx.GROUP).is_empty(), "Title: no Ultimate view, blade, echo or afterimage node survives")
	# Gravity Core: a result mid-pull revokes the pending pulls and the visuals.
	var core_arena: Node = await arena_with(Catalog.GRAVITY_CORE, 5504)
	Fixture.pin_aim(gi, core_arena, Vector3.RIGHT)
	var pulled := Fixture.spawn(core_arena, TANK, Vector3(3.5, 0.0, 2.6), 300.0)
	await physics(2)
	var core_ok: bool = await Fixture.activate(self, core_arena)
	await physics(steps(1.0))
	core_arena.finish_run(false, &"hit")
	var core_hits: int = core_arena.ultimates.context.hits_dealt
	await frames(30)
	check(core_ok and (pulled.get("ultimate_pull_velocity") as Vector3).is_zero_approx()
		and int(core_arena.ultimates.context.hits_dealt) == core_hits and not bool(core_arena.ultimates.pixel_fx.call("has_content")),
		"a result mid-pull: no pending pull, no later tick, no visual")
	check(int(ga.get_active_voice_count()) <= 16, "the voice pool never exceeds its 16 voices")
	paused = false


# --------------------------------------------------------------------- ab --

func _sun_run(suppressed: bool) -> Dictionary:
	# SUPPLEMENTARY deterministic staging (A/B only; see ArenaPhysicsDriver):
	# the Arena's _process is off and the driver calls the REAL
	# Arena.advance_frame once per physics tick. The Ultimate itself keeps its
	# ONE production clock (Arena._physics_process -> UltimateController.advance);
	# nothing here advances an effect, a shot or the presentation clock.
	PixelFx.suppress_drawing = suppressed
	var arena: Node = await arena_with(Catalog.SUN_LANCE, 5601)
	arena.set_process(false)
	var driver := ArenaPhysicsDriver.new()
	driver.name = "ABPhysicsDriver"
	driver.arena = arena
	arena.add_child(driver)
	Fixture.pin_aim(gi, arena, Vector3.RIGHT)
	var targets: Array[Node3D] = [Fixture.spawn(arena, TANK, Vector3(6.0, 0.0, 0.0), 500.0),
		Fixture.spawn(arena, WALKER, Vector3(9.0, 0.0, 2.0), 500.0), Fixture.spawn(arena, WALKER, Vector3(11.0, 0.0, -3.0), 500.0)]
	await physics(2)
	Fixture.fill_charge(arena)
	var activated: bool = (arena.ultimates as Node).request_activation()
	var lance: RefCounted = arena.ultimates.effect
	var fx: Node = arena.ultimates.pixel_fx
	var view := fx.call("view_node") as MultiMeshInstance3D
	# Window audit: read at the same point of a physics tick (right after the
	# physics_frame signal) at the start and at the end.
	var frames_at_start := Engine.get_physics_frames()
	var advances_at_start := driver.advances
	var seconds_at_start := driver.advanced_seconds
	var elapsed_at_start := float(arena.get("elapsed_time"))
	var fx_clock_at_start := float(fx.call("clock"))
	var syncs_at_start := int(fx.get("syncs"))
	var trace: Array = []
	# CPU-SUBMITTED instance counts, sampled EVERY tick while the barrage runs:
	# drawn_instances (the renderer's own count of written quads) and the
	# MultiMesh's visible_instance_count (what the node handed to the
	# RenderingServer). Neither is a GPU read-back.
	var drawn_sum := 0
	var visible_sum := 0
	var drawn_ticks := 0
	var peak_drawn := 0
	var peak_queued := 0
	for step in range(steps(5.3)):
		await physics_frame
		# refresh() only copies the current records into the instance buffer (the
		# same copy _process makes); it reads no clock and touches no gameplay.
		fx.call("refresh")
		var drawn := int(fx.get("drawn_instances"))
		var submitted := int(view.multimesh.visible_instance_count) if view != null else -1
		drawn_sum += drawn
		visible_sum += submitted
		drawn_ticks += 1 if drawn > 0 and submitted > 0 else 0
		peak_drawn = maxi(peak_drawn, drawn)
		# Records QUEUED on the CPU (lances + flipbooks), drawn or not.
		peak_queued = maxi(peak_queued, int(fx.call("live_count", PixelArt.Kind.LANCE)) + int(fx.call("transient_count")))
		trace.append([int(lance.get("shots_fired")), int(lance.get("shot_hits")), int(lance.get("budget_capped")),
			int(arena.ultimates.context.hits_dealt), int(lance.call("live_shot_count")), snappedf(Fixture.health_lost(targets[0]), 0.0001),
			snappedf(Fixture.health_lost(targets[1]), 0.0001), snappedf(Fixture.health_lost(targets[2]), 0.0001)])
	var ticks := Engine.get_physics_frames() - frames_at_start
	var advances := driver.advances - advances_at_start
	var advanced := driver.advanced_seconds - seconds_at_start
	var elapsed := float(arena.get("elapsed_time")) - elapsed_at_start
	var fx_clock := float(fx.call("clock")) - fx_clock_at_start
	var losses: Array = []
	for target in targets:
		losses.append(snappedf(Fixture.health_lost(target), 0.0001))
	PixelFx.suppress_drawing = false
	print("info: ab coupling suppressed=%s physics_ticks=%d arena_advances=%d advanced=%.6f elapsed=%.6f fx_clock=%.6f process=%s display=%s"
		% [str(suppressed), ticks, advances, advanced, elapsed, fx_clock, str(arena.is_processing()), DisplayServer.get_name()])
	print("info: ab drawing suppressed=%s drawn_sum=%d visible_sum=%d drawn_ticks=%d peak_drawn=%d peak_queued=%d syncs=%d"
		% [str(suppressed), drawn_sum, visible_sum, drawn_ticks, peak_drawn, peak_queued, int(fx.get("syncs")) - syncs_at_start])
	return {"activated": activated, "losses": losses, "trace": trace, "shots": int(lance.get("shots_fired")),
		"hits": int(lance.get("shot_hits")), "capped": int(lance.get("budget_capped")), "walls": int(lance.get("walls_clipped")),
		"dealt": int(arena.ultimates.context.hits_dealt), "ticks": ticks, "advances": advances, "advanced": advanced,
		"elapsed": elapsed, "fx_clock": fx_clock, "processing": arena.is_processing(), "has_view": view != null,
		"drawn_sum": drawn_sum, "visible_sum": visible_sum, "drawn_ticks": drawn_ticks, "peak_drawn": peak_drawn,
		"peak_queued": peak_queued, "syncs": int(fx.get("syncs")) - syncs_at_start}


func _coupled(run: Dictionary, window: int) -> bool:
	# Exactly ONE real Arena.advance_frame per physics tick of the window, all
	# of it at the physics delta; the run clock moved by exactly that time and
	# the presentation clock was stepped once per tick by production alone.
	return (int(run["ticks"]) == window and int(run["advances"]) == window and not bool(run["processing"])
		and absf(float(run["elapsed"]) - float(run["advanced"])) < 1.0e-6
		and absf(float(run["fx_clock"]) - float(run["advanced"])) < 1.0e-4)


func _test_ab() -> void:
	begin("ab")
	var shown := await _sun_run(false)
	var hidden := await _sun_run(true)
	var window := steps(5.3)
	var shown_trace: Array = shown["trace"]
	var hidden_trace: Array = hidden["trace"]
	var first_diff := -1
	for index in range(mini(shown_trace.size(), hidden_trace.size())):
		if shown_trace[index] != hidden_trace[index]:
			first_diff = index
			break
	print("info: ab trace rows %d / %d, first diff %d (shots, hits, capped, dealt, live shots, three losses); final shown=%s hidden=%s"
		% [shown_trace.size(), hidden_trace.size(), first_diff, str(shown_trace.back()), str(hidden_trace.back())])
	if first_diff >= 0:
		print("info: ab diff row %d shown=%s hidden=%s" % [first_diff, str(shown_trace[first_diff]), str(hidden_trace[first_diff])])
	check(bool(shown["activated"]) and bool(hidden["activated"]) and int(shown["shots"]) == 300 and int(hidden["shots"]) == 300,
		"two identical seeded runs each fired their 300 shots")
	check(_coupled(shown, window) and _coupled(hidden, window) and int(shown["ticks"]) == int(hidden["ticks"])
		and int(shown["advances"]) == int(hidden["advances"]) and absf(float(shown["advanced"]) - float(hidden["advanced"])) < 1.0e-9
		and shown_trace.size() == window and hidden_trace.size() == window,
		"staging audit: both runs took the SAME %d physics ticks = %d real Arena.advance_frame calls = %.4f simulated s, with the Arena's own _process off and ONE presentation clock step per tick; equal trace lengths"
		% [window, int(shown["advances"]), float(shown["advanced"])])
	check(first_diff == -1 and shown["trace"] == hidden["trace"] and shown["losses"] == hidden["losses"]
		and int(shown["hits"]) == int(hidden["hits"]) and int(shown["capped"]) == int(hidden["capped"])
		and int(shown["dealt"]) == int(hidden["dealt"]) and int(shown["walls"]) == int(hidden["walls"]),
		"with every instance kept out of the draw buffer the damage, hit and ledger facts are IDENTICAL in EVERY tick (%d rows), not only at the end"
		% shown_trace.size())
	check(bool(shown["has_view"]) and int(shown["drawn_sum"]) > 0 and int(shown["visible_sum"]) > 0 and int(shown["drawn_ticks"]) >= steps(4.0)
		and int(shown["peak_drawn"]) >= 10 and int(shown["syncs"]) >= window,
		"positive control: DURING the barrage the visible run submitted instances on the CPU side in %d of %d ticks (%d in total, %d at once; MultiMesh visible count, no GPU read-back)"
		% [int(shown["drawn_ticks"]), window, int(shown["visible_sum"]), int(shown["peak_drawn"])])
	check(bool(hidden["has_view"]) and int(hidden["drawn_sum"]) == 0 and int(hidden["visible_sum"]) == 0 and int(hidden["drawn_ticks"]) == 0
		and int(hidden["peak_drawn"]) == 0 and int(hidden["syncs"]) >= window and int(hidden["peak_queued"]) > 0
		and int(hidden["peak_queued"]) == int(shown["peak_queued"]),
		"negative control: the suppressed run queued the SAME records (%d at once) through the same %d buffer syncs and submitted NONE in any tick"
		% [int(hidden["peak_queued"]), int(hidden["syncs"])])


# ---------------------------------------------------------------- budgets --

func _test_budgets() -> void:
	begin("budgets")
	# SUPPLEMENTARY synthetic stress of the real renderer of a real arena (the
	# gameplay proofs above never rely on it): floods far beyond any play.
	var arena: Node = await arena_with(Catalog.CROSSFIRE, 5701)
	var controller: Node = arena.ultimates
	var fx: Node = controller.pixel_fx
	var hero: Node3D = arena.player
	var view := fx.call("view_node") as MultiMeshInstance3D
	# Dragon projectiles: + 48 tracked Dragon projectiles x (1 + 2 embers); the live
	# layer holds 32 engulfed burning bodies x 9 quads = 288 (was 224):
	# 288 + 160 + 40 + 144 = 632.
	check(view.multimesh.instance_count == PixelFx.MAX_INSTANCES and PixelFx.MAX_INSTANCES == 632 and view.multimesh.mesh == PixelArt.upright_quad()
		and (view.multimesh.mesh as QuadMesh).material == PixelArt.upright_material() and fx.get_child_count() == 1,
		"ONE MultiMesh node of 632 instances on the shared quad and material (one draw call), no other node")
	seed(424242)
	var expected_random := randi()
	seed(424242)
	var accepted := 0
	for index in range(200):
		if bool(fx.call("spawn_spark", hero.global_position + Vector3(float(index) * 0.1, 1.0, 0.0), PixelArt.SPARK_CROSS)):
			accepted += 1
	check(accepted == PixelFx.SPARKS_PER_FRAME and int(fx.get("throttled_sparks")) == 200 - PixelFx.SPARKS_PER_FRAME,
		"at most %d new hit sparks per physics frame; the rest are counted, never queued" % PixelFx.SPARKS_PER_FRAME)
	for index in range(300):
		fx.call("spawn_tracer", hero.global_position + Vector3(0.0, 0.9, float(index) * 0.05), hero.global_position + Vector3(60.0, 0.9, float(index) * 0.05))
	var overflow: Dictionary = fx.get("overflowed")
	check(int(fx.call("transient_count", PixelArt.Kind.TRACER)) == 72 and int(overflow.get(PixelArt.Kind.TRACER, 0)) == 228
		and int(fx.call("transient_count")) <= PixelFx.MAX_TRANSIENT,
		"the tracer budget holds at 72: the OLDEST decoration is dropped and counted (228)")
	fx.call("begin_live")
	var live_ok := 0
	for index in range(400):
		if bool(fx.call("live_flat", PixelArt.Kind.LANCE, 0, 0, hero.global_position + Vector3(float(index) * 0.01, 0.9, 0.0), Vector3.RIGHT)):
			live_ok += 1
	check(live_ok == PixelFx.MAX_LIVE and int(fx.get("live_refused")) == 400 - PixelFx.MAX_LIVE,
		"the live layer refuses items beyond %d (counted); nothing grows" % PixelFx.MAX_LIVE)
	for index in range(9):
		fx.call("ribbon_begin", hero.global_position + Vector3(float(index), 0.0, 0.0))
		fx.call("ribbon_extend", hero.global_position + Vector3(float(index) + 8.0, 0.0, 0.0))
		fx.call("spawn_afterimage", hero)
	fx.call("ribbon_end")
	fx.call("refresh")
	check(int(fx.call("ribbon_count")) == PixelFx.MAX_RIBBONS and int(fx.get("ribbons_evicted")) == 5
		and int(fx.call("afterimage_count")) == PixelFx.MAX_AFTERIMAGES and int(fx.get("drawn_instances")) <= PixelFx.MAX_INSTANCES,
		"at most 4 ribbons and 4 afterimages live however many dashes ran; the drawn total stays inside the buffer (%d)" % int(fx.get("drawn_instances")))
	check(randi() == expected_random, "the presentation consumed NO global RNG value")
	fx.call("clear")
	check(not bool(fx.call("has_content")) and int(fx.get("drawn_instances")) == 0, "clear() empties every layer at once")
	# Far from the origin: local instance coordinates and local bounds.
	for target: Vector3 in [Vector3(5216.0, 0.05, 3104.0), Vector3(-6304.0, 0.05, -4720.0)]:
		hero.global_position = target
		hero.set("velocity", Vector3.ZERO)
		fx.call("begin_live")
		fx.call("show_gravity", target + Vector3(2.0, 0.0, 0.0), 1.0, 4.0, 0.5)
		fx.call("refresh")
		var box: AABB = view.custom_aabb
		var local_ok := view.global_position.distance_to(target) < 0.5 and box.size.length() < 40.0 and box.position.length() < 40.0
		for index in range(view.multimesh.visible_instance_count):
			if DisplayServer.get_name() != "headless":
				local_ok = local_ok and view.multimesh.get_instance_transform(index).origin.length() < 40.0
		check(local_ok and int(fx.get("drawn_instances")) > 20,
			"far origin %s: the view sits on the player, quads and bounds are LOCAL (box %.1f m, %d instances)" % [str(target),
			box.size.length(), int(fx.get("drawn_instances"))])
	fx.call("clear")
