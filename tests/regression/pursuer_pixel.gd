extends SceneTree

# ---------------------------------------------------------------------------
# PURSUER PIXEL (Pursuer pixel-art pass) regression: the Gravebound Pursuer's GRAVE CLEAVE,
# DEATH FURROW and BURIAL RING piece views, driven by the REAL arena
# (scenes/run/arena.tscn, Desert Dunes Endless), the real BossDirector hunter
# slot, real physics ticks and the real HazardField.
# HEADLESS-SAFE: only CPU-side state is read (uniforms the materials really
# hold, renderer records / counters, node visibility); no GPU read-back.
#
# STAGING (documented, fixture only; tests/support/pursuer_fixture.gd): the
# hunter arrives through the real director slot (schedule clock moved to just
# before 900 s, real warning, real spawn); a pattern is PREFERRED at the next
# legal attack (debug_next_pattern; range / state machine / snapshot real),
# the screen gate forced on, the cooldown zeroed, the on-screen clock aligned;
# the player is immune and placed at a legal range / bearing. Phase 2 comes
# from one real attributed hit. A bounded room is passed through the boss's
# own set_arena_bounds() (the director's call). Nothing in production changes.
#
#   art        atlas built once (26 cells), alpha 0/1, <= 6 colours, tinted
#              outline on every painted edge, stepped frames distinct (two rib
#              rises), no executable TIME / depth_test_disabled (comments
#              stripped; scanner controls), danger tones violet and
#              harmless tones not; CPU mirror == HazardShape.contains_xz for
#              SECTOR / LANE / ARC with and without a clip rect; bounds enclose
#   identity   ONLY the three exact id + kind + style pairs get the view;
#              every foreign id / kind / style, PLAIN, quake, Saint pool,
#              lava / poison and a Pursuer id disc keep their own renderer
#   cleave     exact sector uniforms from the first WARNING tick, no upright
#              before ACTIVE, the sickle sweep only while the FIELD piece is
#              ACTIVE (3 sickles, frames 0..2), contact only ACTIVE, harmless
#              remnant, field phase != boss phase, freed after the fade
#   furrow     five pieces, exact lane uniforms, independent field clocks:
#              each piece's spikes start at ITS OWN activation (stagger),
#              wall-clipped lane: clip uniforms, anchors inside the room;
#              no homing: the real player moves during the full warning and
#              every snapshotted lane + its exact view uniforms stay unchanged;
#              spike fit (real view + real camera): standard unclipped
#              real-recipe lane pieces at 0..315 deg (+200) draw >= 1 spike at
#              the early and full ACTIVE step, read-back quads project inside
#              the exact piece; a narrow-lane control proves the cull remains
#   ring       six arcs, staggered per ring, two stepped rises then collapse
#              (first ACTIVE step: every drawn rib low, undrawn ribs accounted
#              as own-footprint culls, >= 1 arc really drawn low then high),
#              radial corridors / annuli / gap chords outside every piece and
#              every upright's projected footprint inside its own piece
#   phase2     the combo furrow appears only after the cleave piece left
#              WARNING / ACTIVE, fresh full warning (stage 0), never two
#              hurting pieces at once, one fresh furrow tell
#   lifecycle  rejected requests build nothing; evict_kind hides at once;
#              death in WARNING shows no cut; pause / pause menu / upgrade
#              modal freeze; a long step shows the harmless fade (stale cue
#              skipped); result evicts; clear_all / Title free every view;
#              the real pause-menu Restart (reload_current_scene; arena.tscn
#              without debug_fixture, so debug_navigation does not intercept)
#              frees old pieces / views and builds a fresh Arena;
#              the 12-node cap keeps every Pursuer piece over puddles
#   ab         two identical seeded fights, the second with every view
#              DETACHED: per-tick state / position / RNG / field query /
#              contact identical, attack / request / activation / hit facts
#              identical. STAGING (A/B only): the Arena's _process is off and
#              a test node calls the real Arena.advance_frame(physics delta)
#              once per physics tick after the enemies' physics, so both runs
#              share one deterministic clock (first-diff diagnostics printed)
#   stress     fixed budgets, overflow drops decoration only, no global RNG
#              (probed around synchronous view setup / apply / refresh only,
#              after the field / audio work), per-piece materials on shared
#              meshes, far-origin local bounds
#
#   <godot_console.exe> --headless --path . --audio-driver Dummy --max-fps 60 \
#       --script res://tests/regression/pursuer_pixel.gd
# (--max-fps 60 ONLY: keeps GameAudio's wall-clock min_interval in step with
# the physics ticks. Do NOT add --fixed-fps.)
# Prints "SECTION ...", "info:" and "PURSUER PIXEL checks=N failures=M
# sections=K/K"; exits 1 on any failure or incomplete section. All four
# persistence leases; the real settings / profile files are compared by
# SHA-256. The runner must also treat engine ERROR / SCRIPT ERROR lines as
# failures (a script cannot observe them).
# ---------------------------------------------------------------------------

const Art := preload("res://scripts/presentation/pursuer_pixel_art.gd")
const PursuerView := preload("res://scripts/presentation/pursuer_hazard_view.gd")
const QuakeView := preload("res://scripts/presentation/abomination_quake_view.gd")
const SaintPoolView := preload("res://scripts/presentation/saint_pool_view.gd")
const GunArt := preload("res://scripts/presentation/gunslinger_pixel_art.gd")
const Fixture := preload("res://tests/support/pursuer_fixture.gd")
const DamageSource := preload("res://scripts/combat/damage_source.gd")
const ARENA_SCENE := "res://scenes/run/arena.tscn"
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const SAINT_POOL := "res://data/hazards/saint_pool.tres"
const BLOATED := "res://data/enemies/bloated.tres"
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
const H_WARNING := 0
const H_ACTIVE := 1
const H_FADING := 2
const SAND := Color(0.8, 0.68, 0.48)
# Minimum checks per section = the checks a passing run executes there
# (counted from the source; no padding). A section that returns early is
# reported INCOMPLETE.
const SECTION_MINIMUMS := {"art": 12, "identity": 3, "cleave": 9, "furrow": 11, "ring": 9, "phase2": 5, "lifecycle": 12,
	"ab": 5, "stress": 6}

const TRACE_PARTS := ["boss_state", "boss_position", "boss_rng_state", "cleave_unresolved", "furrow_unresolved", "ring_unresolved",
	"player_contact", "piece_phases"]


# A/B ONLY: drives the REAL Arena.advance_frame() once per physics tick with
# the physics delta, AFTER every default-priority _physics_process (enemies,
# player, Arena) of that tick. The Arena's own _process is switched off while
# it runs, so the run loop never also advances on the variable PROCESS delta
# (--max-fps 60 alone gives 0..2 physics ticks per process frame).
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
	await _test_cleave()
	await _test_furrow()
	await _test_ring()
	await _test_phase2()
	await _test_lifecycle()
	await _test_ab()
	await _test_stress()
	PursuerView.detach_new = false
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
	print("PURSUER PIXEL checks=%d failures=%d sections=%d/%d" % [checks, failures, complete, SECTION_MINIMUMS.size()])
	quit(0 if failures == 0 and complete == SECTION_MINIMUMS.size() else 1)


func _file_stamps() -> Dictionary:
	var result := {}
	for path: String in PERSISTED:
		result[path] = FileAccess.get_sha256(path) if FileAccess.file_exists(path) else "missing"
	return result


# ---------------------------------------------------------------- helpers --

func make_arena(seed_value: int) -> Node:
	paused = false
	gp.end_debug_lease()
	gp.begin_debug_lease()
	session.selected_character = 0
	session.selected_mode = 0
	session.selected_map_id = &"desert_dunes"
	session.set_ultimate(0, &"")
	var arena: Node = (load(ARENA_SCENE) as PackedScene).instantiate()
	arena.set("travel_fade_seconds", 0.0)
	for property: String in ["upgrade_seed", "loot_seed", "spawn_seed", "boss_seed", "oasis_seed", "area_seed", "mutation_seed"]:
		arena.set(property, seed_value)
	change_scene_to_node(arena)
	await frames(6)
	arena.director.spawning_enabled = false
	arena.run_state.immunity_remaining = 1.0e6
	arena.combat.clear_transient_actors(null)
	await physics(2)
	return arena


func spawn(arena: Node) -> Node3D:
	return await Fixture.spawn(self, arena)


func force(arena: Node, boss: Node3D, pattern_id: StringName, distance: float, bearing_degrees: float) -> bool:
	var started: bool = await Fixture.force(self, arena, boss, pattern_id, distance, bearing_degrees)
	# The pieces are requested in the boss's physics step and created by the
	# field's deferred flush at the end of that frame.
	await process_frame
	return started


func view_of(hazard: Node) -> PursuerView:
	return Fixture.view_of(hazard) as PursuerView


func kill(boss: Node3D) -> void:
	if is_instance_valid(boss):
		boss.call("take_attributed_hit", float(boss.get("health")) + 1.0, DamageSource.PROJECTILE)


func shader_code_only(code: String) -> String:
	# The shader source without // line comments and /* */ block comments (a
	# comment is replaced by one space / its newlines so tokens never merge).
	var result := ""
	var at := 0
	var size := code.length()
	while at < size:
		if code.substr(at, 2) == "//":
			var line_end := code.find("\n", at)
			if line_end < 0:
				break
			result += " "
			at = line_end
		elif code.substr(at, 2) == "/*":
			var block_end := code.find("*/", at + 2)
			var skipped := code.substr(at, (block_end + 2 - at) if block_end >= 0 else size - at)
			result += " " + "\n".repeat(skipped.count("\n"))
			if block_end < 0:
				break
			at = block_end + 2
		else:
			result += code[at]
			at += 1
	return result


func shader_uses(code: String, token: String) -> bool:
	# `token` as a whole identifier in EXECUTABLE shader code.
	var pattern := RegEx.create_from_string("\\b" + token + "\\b")
	return pattern.search(shader_code_only(code)) != null


func flat(point: Vector3) -> Vector2:
	return Vector2(point.x, point.z)


func violet(colour: Color) -> bool:
	# Danger tone class: blue above red and green (desert sand never is).
	return colour.b >= colour.r + 0.03 and colour.b >= colour.g + 0.03


func expected_phase(hazard: Node) -> int:
	# The look a view MUST hold for its hazard's field phase.
	var phase := int(hazard.get("phase"))
	if bool(hazard.get("evicted")) and phase >= H_FADING:
		return Art.PHASE_HIDDEN
	match phase:
		H_WARNING:
			return Art.PHASE_WARNING
		H_ACTIVE:
			return Art.PHASE_ACTIVE
		H_FADING:
			return Art.PHASE_FADING
	return Art.PHASE_HIDDEN


func uprights_in_own_piece(view: PursuerView) -> bool:
	# Every drawn quad's ground shadow along the live camera's view direction
	# (corners + edge midpoints) lies inside the view's exact piece.
	var camera := view.get_viewport().get_camera_3d() if view.is_inside_tree() else null
	if camera == null:
		return view.records().is_empty()
	var facing := view.view_node().global_basis.orthonormalized().inverse() * camera.global_basis.orthonormalized()
	var forward := -facing.z
	for record: Dictionary in view.records():
		var placed: Transform3D = record["placed"]
		for corner: Vector2 in [Vector2(-0.5, -0.5), Vector2(0.5, -0.5), Vector2(0.5, 0.5), Vector2(-0.5, 0.5),
				Vector2(0.0, -0.5), Vector2(0.5, 0.0), Vector2(0.0, 0.5), Vector2(-0.5, 0.0)]:
			var point := placed * Vector3(corner.x, corner.y, 0.0)
			var travel := -point.y / forward.y if forward.y < -0.05 else 0.0
			if not Art.local_inside(view.piece, Vector2(point.x + forward.x * travel, point.z + forward.z * travel)):
				return false
	return true


func anchors_clear(view: PursuerView, clearance: float) -> bool:
	for foot: Vector2 in view.anchors():
		for probe: Vector2 in [Vector2.ZERO, Vector2(clearance, 0.0), Vector2(-clearance, 0.0), Vector2(0.0, clearance), Vector2(0.0, -clearance)]:
			if not view.piece.contains_xz(view.piece.anchor + foot + probe * 0.7):
				return false
	return true


func lane_facts(piece: HazardShape) -> Array:
	# Every geometric fact of a field piece (null-safe).
	if piece == null:
		return []
	return [piece.kind, piece.anchor, piece.facing, piece.length, piece.half_width, piece.radius, piece.half_angle,
		piece.inner_radius, piece.outer_radius, piece.start_angle, piece.sweep, piece.clip, piece.extra_warning]


func uniform_facts(view: PursuerView) -> Array:
	# The geometry uniforms + ground transform a view's material holds (the
	# phase / stage / frame / hot look uniforms are excluded: they animate).
	var state := view.ground_state()
	var facts := []
	for key: String in ["shape", "radius", "facing", "half_angle", "lane_length", "lane_half_width", "inner_radius", "outer_radius",
			"start_angle", "sweep", "clipped", "clip_rect", "plane_center", "half_size", "transform"]:
		facts.append(state.get(key))
	return facts


func params_match(view: PursuerView, piece: HazardShape) -> bool:
	var state := view.ground_state()
	var clip := Art.clip_local(piece)
	var rect: Vector4 = state["clip_rect"]
	var same := int(state["shape"]) == piece.kind and int(state["clipped"]) == (1 if clip.has_area() else 0)
	same = same and is_equal_approx(float(state["radius"]), piece.radius) and is_equal_approx(float(state["facing"]), piece.facing) \
		and is_equal_approx(float(state["half_angle"]), piece.half_angle) and is_equal_approx(float(state["lane_length"]), piece.length) \
		and is_equal_approx(float(state["lane_half_width"]), piece.half_width) \
		and is_equal_approx(float(state["inner_radius"]), piece.inner_radius) \
		and is_equal_approx(float(state["outer_radius"]), piece.outer_radius) \
		and is_equal_approx(float(state["start_angle"]), piece.start_angle) and is_equal_approx(float(state["sweep"]), piece.sweep)
	if clip.has_area():
		same = same and rect.is_equal_approx(Vector4(clip.position.x, clip.position.y, clip.end.x, clip.end.y))
	return same


# -------------------------------------------------------------------- art --

func _test_art() -> void:
	begin("art")
	Art.prewarm()
	var builds := Art.atlas_builds
	Art.atlas_texture()
	Art.upright_quad()
	check(Art.atlas_builds == builds and builds == 1 and Art.cell_count() == 26, "one shared atlas of 26 cells, built once (%d cells)" % Art.cell_count())
	var palette: Array[Color] = []
	for index in range(1, Art.BONE_COLORS.size()):
		var probe := Image.create(1, 1, false, Image.FORMAT_RGBA8)
		probe.set_pixel(0, 0, Art.BONE_COLORS[index] as Color)
		palette.append(probe.get_pixel(0, 0))
	var outline: Color = palette[0]
	var binary := true
	var in_palette := true
	var outlined := true
	var distinct := true
	var rises_step := true
	for kind: int in [Art.Kind.SICKLE, Art.Kind.SPIKE, Art.Kind.RIB]:
		for variant in range(Art.variant_count(kind)):
			var previous: Image = null
			var rows: Array[int] = []
			for frame_index in range(Art.frame_count(kind)):
				var image := Art.cell_image(kind, variant, frame_index)
				var opaque_rows := 0
				for y in range(image.get_height()):
					var row_opaque := false
					for x in range(image.get_width()):
						var texel := image.get_pixel(x, y)
						if texel.a > 0.0 and texel.a < 1.0:
							binary = false
						if texel.a < 0.5:
							continue
						row_opaque = true
						in_palette = in_palette and palette.has(Color(texel.r, texel.g, texel.b, 1.0))
						var edge := false
						for offset: Vector2i in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
							var at := Vector2i(x, y) + offset
							if at.x < 0 or at.y < 0 or at.x >= image.get_width() or at.y >= image.get_height() or image.get_pixelv(at).a < 0.5:
								edge = true
						if edge and not Color(texel.r, texel.g, texel.b, 1.0).is_equal_approx(outline):
							outlined = false
					opaque_rows += 1 if row_opaque else 0
				rows.append(opaque_rows)
				if previous != null and previous.get_data() == image.get_data():
					distinct = false
				previous = image
			if kind == Art.Kind.RIB:
				rises_step = rises_step and rows[Art.RIB_HIGH] > rows[Art.RIB_LOW] + 2
			if kind == Art.Kind.SPIKE:
				rises_step = rises_step and rows[Art.SPIKE_FULL] > rows[Art.SPIKE_HALF] and rows[Art.SPIKE_HALF] > rows[Art.SPIKE_BUMP]
	check(binary, "every atlas texel is fully transparent or fully opaque (alpha 0 / 1)")
	check(in_palette and Art.BONE_COLORS.size() == 7, "one bone / ivory + violet family table: 6 colours + clear")
	check(outlined, "every painted edge texel is the tinted dark violet outline (never pure black)")
	check(distinct and rises_step, "consecutive frames differ; spikes and ribs rise in stepped drawings (rib low -> high)")
	# The scanner reads EXECUTABLE shader code only (// and /* */ comments are
	# stripped; the production shaders document "No TIME" in comments). Its
	# positive controls prove it still sees a real TIME / depth_test_disabled
	# use (also next to such a comment) and does not trip on a TIME-like name.
	var control_time := "shader_type spatial;\n// No TIME here.\nvoid fragment() { ALBEDO = vec3(sin(TIME)); }\n"
	var control_comment := "shader_type spatial;\n// No TIME here.\n/* TIME\n depth_test_disabled */\nvoid fragment() { float MY_TIME = 1.0; ALBEDO = vec3(MY_TIME); }\n"
	var control_depth := "shader_type spatial;\nrender_mode unshaded, depth_test_disabled; // depth_draw_never\n"
	var scanner_ok := shader_uses(control_time, "TIME") and not shader_uses(control_comment, "TIME") \
		and not shader_uses(control_comment, "depth_test_disabled") and shader_uses(control_depth, "depth_test_disabled") \
		and not shader_uses(control_depth, "depth_draw_never")
	print("info: art shader comments mention TIME: ground=%s gunslinger=%s (comments are not code)"
		% [str(Art.GROUND_SHADER_CODE.contains("TIME")), str(GunArt.SHADER_CODE.contains("TIME"))])
	check(scanner_ok, "the shader scanner flags executable TIME / depth_test_disabled and ignores them in comments (positive + negative controls)")
	check(not shader_uses(Art.GROUND_SHADER_CODE, "TIME") and not shader_uses(GunArt.SHADER_CODE, "TIME")
		and not shader_uses(Art.GROUND_SHADER_CODE, "depth_test_disabled") and shader_uses(Art.GROUND_SHADER_CODE, "depth_draw_never"),
		"no executable shader TIME, depth test stays ON (ground writes no depth)")
	var danger_ok := true
	for key: int in [0, 3, 4]:
		var colour: Color = Art.GROUND_COLORS[key]
		danger_ok = danger_ok and (key == 0 or violet(colour.lerp(SAND, 1.0 - float(Art.GROUND_ALPHAS[key]))))
	var harmless_ok := true
	for key: int in [5, 6]:
		var colour: Color = Art.GROUND_COLORS[key]
		harmless_ok = harmless_ok and not violet(SAND.lerp(colour, float(Art.GROUND_ALPHAS[key])))
	check(danger_ok and harmless_ok, "rim / hot tones read violet over sand; the remnant / rubble tones never do")
	# CPU mirror == the hurt model (sector / lane / arc, with and without walls).
	var anchor := Vector2(12.53, -7.21)
	var shapes: Array[HazardShape] = [HazardShape.sector(anchor, 0.83, 5.0, 150.0), HazardShape.lane(anchor, -2.1, 2.8, 0.75),
		HazardShape.arc(anchor, 6.5, 7.5, 1.1, 2.6)]
	var room := Rect2(anchor + Vector2(-2.3, -3.1), Vector2(5.9, 4.7))
	for index in range(3):
		var clipped := shapes[index].sanitized()
		clipped.clip = room
		shapes.append(clipped.sanitized())
	var mismatches := 0
	var outside_bounds := 0
	var inside_samples := 0
	for piece in shapes:
		var bounds := Art.ground_bounds(piece)
		for iy in range(-110, 111):
			for ix in range(-110, 111):
				var local := Vector2(float(ix) * 0.0937 + 0.0113, float(iy) * 0.0937 - 0.0071)
				var mirror := Art.local_inside(piece, local)
				if mirror != piece.contains_xz(piece.anchor + local):
					mismatches += 1
				if mirror:
					inside_samples += 1
					if not bounds.grow(-Art.CELL_SIZE * 0.5).has_point(local):
						outside_bounds += 1
	print("info: art mirror samples inside=%d mismatches=%d outside_bounds=%d" % [inside_samples, mismatches, outside_bounds])
	check(mismatches == 0 and inside_samples > 1000, "the CPU mirror of the ground clip equals HazardShape.contains_xz on 6 x 49 k samples")
	check(outside_bounds == 0, "every inside sample lies in the ground plane's bounds (with half a cell to spare)")
	var depth_ok := true
	for piece in shapes:
		for iy in range(-60, 61):
			for ix in range(-60, 61):
				var local := Vector2(float(ix) * 0.173 + 0.031, float(iy) * 0.173 - 0.017)
				if Art.local_depth(piece, local) >= Art.CELL_SIZE * 0.5 and not Art.local_inside(piece, local):
					depth_ok = false
	check(depth_ok, "a positive colour depth (outline / rim selection) only ever occurs inside the exact shape")
	var cut := HazardShape.arc(anchor, 3.0, 4.0, 0.0, 1.0)
	cut.clip = Rect2(anchor + Vector2(-50.0, -50.0), Vector2(10.0, 10.0))
	check(not Art.ground_bounds(cut.sanitized()).has_area(), "a piece the wall removes entirely gets no ground plane")


# --------------------------------------------------------------- identity --

func _test_identity() -> void:
	begin("identity")
	var arena: Node = await make_arena(4400)
	var field: Node3D = arena.hazards
	var make := func(hazard_id: StringName) -> HazardDefinition:
		var definition := HazardDefinition.new()
		definition.id = hazard_id
		definition.contact_margin = 0.0
		return definition
	var styled := func(piece: HazardShape, style_value: int) -> HazardShape:
		piece.style = style_value
		return piece
	var base := Vector2(60.0, 60.0)
	# [definition, shape (or null), expected look]
	var cases: Array = [
		[make.call(&"pursuer_cleave"), styled.call(HazardShape.sector(base, 0.0, 5.0, 150.0), HazardShape.Style.BLADE), "pursuer"],
		[make.call(&"pursuer_furrow"), styled.call(HazardShape.lane(base + Vector2(14.0, 0.0), 0.0, 2.8, 0.75), HazardShape.Style.BONES), "pursuer"],
		[make.call(&"pursuer_ring"), styled.call(HazardShape.arc(base + Vector2(28.0, 0.0), 4.5, 5.5, 0.4, 2.3), HazardShape.Style.BONES), "pursuer"],
		[make.call(&"pursuer_cleave"), styled.call(HazardShape.sector(base + Vector2(0.0, 14.0), 0.0, 5.0, 150.0), HazardShape.Style.PLAIN), "legacy"],
		[make.call(&"pursuer_cleave"), styled.call(HazardShape.lane(base + Vector2(14.0, 14.0), 0.0, 2.8, 0.75), HazardShape.Style.BLADE), "legacy"],
		[make.call(&"pursuer_furrow"), styled.call(HazardShape.arc(base + Vector2(28.0, 14.0), 4.5, 5.5, 0.4, 2.3), HazardShape.Style.BONES), "legacy"],
		[make.call(&"pursuer_ring"), styled.call(HazardShape.arc(base + Vector2(42.0, 14.0), 4.5, 5.5, 0.4, 2.3), HazardShape.Style.QUAKE), "legacy"],
		[make.call(&"infectious_puddle"), styled.call(HazardShape.arc(base + Vector2(0.0, 28.0), 4.5, 5.5, 0.4, 2.3), HazardShape.Style.BONES), "legacy"],
		[make.call(&"abomination_quake"), styled.call(HazardShape.arc(base + Vector2(14.0, 28.0), 4.5, 5.5, 0.4, 2.3), HazardShape.Style.QUAKE), "quake"],
		[make.call(&"pursuer_ring"), null, "disc"],
		[load(SAINT_POOL) as HazardDefinition, null, "saint"],
		[(load(BLOATED) as EnemyDefinition).death_hazard, null, "poison"],
	]
	for index in range(cases.size()):
		var entry: Array = cases[index]
		var piece: HazardShape = entry[1]
		var at := piece.anchor3() if piece != null else Vector3(base.x + 14.0 * float(index % 4), 0.0, base.y + 42.0 + 6.0 * float(index >> 2))
		field.request_hazard(entry[0] as HazardDefinition, at, 0, piece)
	field.call("flush_now")
	var children := field.get_children()
	var correct := children.size() == cases.size()
	var wrong: Array[String] = []
	for index in range(mini(children.size(), cases.size())):
		var hazard := children[index]
		var want := String((cases[index] as Array)[2])
		var pursuer := view_of(hazard) != null
		var quake := hazard.call("get_quake_view") != null
		var saint := hazard.call("get_saint_pool_view") != null
		var pixel := hazard.call("get_pixel_view") != null
		var legacy := hazard.get_node_or_null("ShapeFill") != null or hazard.get_node_or_null("Disc") != null
		var ok := false
		match want:
			"pursuer":
				ok = pursuer and not quake and not saint and not pixel and not legacy
			"legacy":
				ok = legacy and not pursuer and not quake
			"quake":
				ok = quake and not pursuer
			"disc":
				ok = hazard.get_node_or_null("Disc") != null and not pursuer
			"saint":
				ok = saint and not pursuer
			"poison":
				ok = pixel and not pursuer
		if not ok:
			correct = false
			wrong.append("%d:%s" % [index, want])
	check(correct, "ONLY the exact id + kind + style pairs get the Pursuer view; every foreign pair keeps its renderer (wrong: %s)" % str(wrong))
	check(get_nodes_in_group(PursuerView.GROUP).size() == 3 and get_nodes_in_group(QuakeView.GROUP).size() == 1
		and get_nodes_in_group(SaintPoolView.GROUP).size() == 1, "exactly three Pursuer views, one quake view and one Saint pool view exist")
	var opted := true
	for index in range(3):
		var hazard := children[index] if index < children.size() else null
		var view := view_of(hazard)
		opted = opted and view != null and view.ground_phase == Art.PHASE_WARNING and view.ground_node().visible \
			and params_match(view, hazard.get("shape") as HazardShape) and view.drawn_instances == 0
	check(opted, "each opted-in piece shows its exact WARNING ground from the creation tick, no upright art")
	field.call("clear_all")
	await frames(2)


# ----------------------------------------------------------------- cleave --

func _test_cleave() -> void:
	begin("cleave")
	var arena: Node = await make_arena(4401)
	var boss := await spawn(arena)
	check(boss != null and bool(boss.call("owned_hazard_ids").has(Fixture.CLEAVE)), "a real director hunter in APPROACH")
	if boss == null:
		return
	var field: Node3D = arena.hazards
	var started := await force(arena, boss, Fixture.CLEAVE, Fixture.CLEAVE_RANGE, Fixture.CLEAVE_BEARING)
	var pieces := Fixture.pieces_of(arena, Fixture.CLEAVE)
	var hazard: Node3D = pieces[0] if pieces.size() == 1 else null
	var view := view_of(hazard)
	var planned: Array = boss.get("planned_shapes")
	check(started and hazard != null and view != null and planned.size() == 1, "the real Grave Cleave requested ONE sector piece with a Pursuer view")
	if view == null:
		return
	var piece: HazardShape = hazard.get("shape")
	check(params_match(view, piece) and is_equal_approx(piece.radius, (planned[0] as HazardShape).radius)
		and view.ground_phase == Art.PHASE_WARNING and view.ground_node().visible and view.drawn_instances == 0,
		"WARNING from the first tick: the exact sector uniforms (r %.1f, %.0f deg), no upright" % [piece.radius, rad_to_deg(piece.half_angle) * 2.0])
	check(view.anchors().size() == PursuerView.MAX_SICKLES and anchors_clear(view, PursuerView.SICKLE_CLEAR),
		"three sickle anchors inside the sector with clearance")
	var inside_point := Vector3(piece.anchor.x, 0.0, piece.anchor.y) + Vector3(piece.direction().x, 0.0, piece.direction().y) * 2.5
	var agree := true
	var warning_uprights := false
	var active_uprights := 0
	var sickle_feet := {}
	var sickle_frames := {}
	var first_active_step_drawn := -1
	var contact_active := false
	var contact_other := false
	var own_piece := true
	var differs := false
	var faded_harmless := true
	var seen_fading := false
	for tick in range(240):
		if not is_instance_valid(hazard) or hazard.is_queued_for_deletion():
			break
		var phase := int(hazard.get("phase"))
		agree = agree and view.ground_phase == expected_phase(hazard)
		var touching: bool = field.find_touching(inside_point) == hazard
		if phase == H_ACTIVE:
			contact_active = contact_active or touching
			active_uprights = maxi(active_uprights, view.drawn_instances)
			if first_active_step_drawn < 0:
				first_active_step_drawn = view.drawn_instances
			for record: Dictionary in view.records():
				sickle_feet[str(record["foot"])] = true
				sickle_frames[int(record["frame"])] = true
		else:
			contact_other = contact_other or touching
			warning_uprights = warning_uprights or (phase == H_WARNING and view.drawn_instances > 0)
		if phase == H_FADING:
			seen_fading = true
			faded_harmless = faded_harmless and not view.danger_visible() and view.drawn_instances == 0
		own_piece = own_piece and uprights_in_own_piece(view)
		var boss_state := int(boss.get("state"))
		if phase == H_ACTIVE and boss_state == Fixture.S_RECOVERY:
			differs = true
		await physics_frame
	print("info: cleave active uprights peak=%d first=%d feet=%d frames=%s" % [active_uprights, first_active_step_drawn, sickle_feet.size(),
		str(sickle_frames.keys())])
	check(agree, "every tick the view's look IS its piece's field phase (WARNING / ACTIVE / harmless FADING)")
	check(not warning_uprights and first_active_step_drawn <= 1 and sickle_feet.size() == 3 and sickle_frames.has(Art.SICKLE_FORMING)
		and sickle_frames.has(Art.SICKLE_FULL) and sickle_frames.has(Art.SICKLE_TRAIL),
		"the sickle cut sweeps across the sector (3 anchors, frames 0..2) only while the field piece is ACTIVE")
	check(contact_active and not contact_other, "the sector is touchable only while ACTIVE (positive control), never in WARNING / FADING")
	check(own_piece and seen_fading and faded_harmless, "uprights never leave the sector's footprint; the natural fade is a harmless remnant")
	check(differs and Fixture.pieces_of(arena, Fixture.CLEAVE).is_empty(),
		"the boss is already in RECOVERY while the field piece is still ACTIVE (the field drives the look); freed after the fade")


# ----------------------------------------------------------------- furrow --

func _test_furrow() -> void:
	begin("furrow")
	var arena: Node = await make_arena(4402)
	var boss := await spawn(arena)
	check(boss != null, "a real director hunter")
	if boss == null:
		return
	var field: Node3D = arena.hazards
	var tune: PursuerTuning = boss.get("tune")
	var started := await force(arena, boss, Fixture.FURROW, Fixture.FURROW_RANGE, Fixture.FURROW_BEARING)
	var pieces := Fixture.pieces_of(arena, Fixture.FURROW)
	var exact := started and pieces.size() == tune.furrow_segments
	for hazard in pieces:
		var view := view_of(hazard)
		exact = exact and view != null and params_match(view, hazard.get("shape") as HazardShape) and view.ground_phase == Art.PHASE_WARNING \
			and view.drawn_instances == 0 and anchors_clear(view, PursuerView.SPIKE_CLEAR)
	check(exact, "%d lane pieces, each with the exact lane uniforms, a WARNING look and spike anchors inside it" % tune.furrow_segments)
	# No homing: the lanes were snapshotted at the commitment. The real player
	# is moved twice during the full warning (well off the committed line);
	# every piece's field shape and its view's exact uniforms stay as created.
	var committed := {}
	for index in range(pieces.size()):
		var view := view_of(pieces[index])
		if view != null:
			committed[index] = [lane_facts(pieces[index].get("shape") as HazardShape), uniform_facts(view)]
	var hero: Node3D = arena.player
	var start_spot := hero.global_position
	Fixture.place_player(arena, boss, Fixture.FURROW_RANGE, Fixture.FURROW_BEARING + 110.0)
	var moved := hero.global_position.distance_to(start_spot)
	var moved_again_at := 40
	var warning_ticks_after_move := 0
	var homing_free := committed.size() == pieces.size() and not committed.is_empty()
	var first_active := {}
	var agree := true
	var early_spikes := false
	var independent := false
	var own_piece := true
	var contact_ok := true
	for tick in range(260):
		if tick == moved_again_at:
			var middle_spot := hero.global_position
			Fixture.place_player(arena, boss, Fixture.FURROW_RANGE + 3.0, Fixture.FURROW_BEARING - 100.0)
			moved = minf(moved, hero.global_position.distance_to(middle_spot))
		for index: int in committed:
			var hazard := pieces[index]
			if not is_instance_valid(hazard) or hazard.is_queued_for_deletion():
				continue
			var view := view_of(hazard)
			if tick >= moved_again_at and int(hazard.get("phase")) == H_WARNING:
				warning_ticks_after_move += 1
			homing_free = homing_free and view != null and lane_facts(hazard.get("shape") as HazardShape) == (committed[index] as Array)[0] \
				and uniform_facts(view) == (committed[index] as Array)[1] and params_match(view, hazard.get("shape") as HazardShape)
		var live := 0
		var active_now := 0
		var warning_now := 0
		for index in range(pieces.size()):
			var hazard := pieces[index]
			if not is_instance_valid(hazard) or hazard.is_queued_for_deletion():
				continue
			live += 1
			var view := view_of(hazard)
			var phase := int(hazard.get("phase"))
			agree = agree and view.ground_phase == expected_phase(hazard)
			if phase == H_ACTIVE:
				active_now += 1
				if not first_active.has(index):
					first_active[index] = float(hazard.get("age"))
			elif phase == H_WARNING:
				warning_now += 1
				early_spikes = early_spikes or view.drawn_instances > 0
			own_piece = own_piece and uprights_in_own_piece(view)
			var shape: HazardShape = hazard.get("shape")
			var middle := shape.anchor + shape.direction() * shape.length * 0.5
			var touching: bool = field.find_touching(Vector3(middle.x, 0.0, middle.y)) == hazard
			contact_ok = contact_ok and touching == (phase == H_ACTIVE)
		independent = independent or (active_now > 0 and warning_now > 0)
		if live == 0:
			break
		await physics_frame
	var stagger_ok := first_active.size() == pieces.size()
	var ages: Array[String] = []
	for index in range(pieces.size()):
		var age := float(first_active.get(index, -1.0))
		ages.append("%.3f" % age)
		var want := tune.furrow_warning_seconds + tune.furrow_stagger_seconds * float(index)
		stagger_ok = stagger_ok and age >= want - 0.0001 and age < want + 0.05
	print("info: furrow first ACTIVE field ages %s" % str(ages))
	check(agree and not early_spikes, "every piece's view follows ITS field phase; no spike in any WARNING")
	check(stagger_ok and independent, "each piece erupts on its own field clock (1.3 s + 0.15 s x index), some ACTIVE while others still warn")
	check(own_piece and contact_ok, "spikes never leave their own piece; each piece hurts exactly while its field phase is ACTIVE")
	print("info: furrow no-homing player moves >= %.2f m, warning samples after the 2nd move %d, pieces %d" % [moved,
		warning_ticks_after_move, committed.size()])
	check(homing_free and moved > 4.0 and warning_ticks_after_move > 0,
		"no homing: the real player moved twice during the full warning (>= %.1f m); every snapshotted lane piece and its exact view uniforms stayed unchanged"
		% moved)
	# Bounded room: the lane is shortened at the wall and every piece clipped.
	await Fixture.wait_state(self, boss, Fixture.S_APPROACH, 600)
	var heading := Vector3(arena.player.global_position - boss.global_position)
	heading.y = 0.0
	heading = heading.normalized() if heading.length_squared() > 0.01 else Vector3(0.0, 0.0, 1.0)
	var room := Rect2(Vector2(boss.global_position.x - 40.0, boss.global_position.z - 40.0), Vector2(80.0, 80.0))
	var wall_point := boss.global_position + Vector3(cos(deg_to_rad(Fixture.FURROW_BEARING)), 0.0, sin(deg_to_rad(Fixture.FURROW_BEARING))) * 9.0
	room = Rect2(Vector2(wall_point.x, room.position.y), Vector2(room.end.x - wall_point.x, room.size.y))
	boss.call("set_arena_bounds", room)
	started = await force(arena, boss, Fixture.FURROW, 7.0, Fixture.FURROW_BEARING)
	var snapshot_length := float(boss.get("furrow_length_snapshot"))
	var clipped := Fixture.pieces_of(arena, Fixture.FURROW)
	var walled := started and snapshot_length < tune.furrow_length and not clipped.is_empty()
	var anchors_in_room := true
	for hazard in clipped:
		var view := view_of(hazard)
		var shape: HazardShape = hazard.get("shape")
		walled = walled and view != null and shape.clip == room and int(view.ground_state()["clipped"]) == 1 and params_match(view, shape)
		if view == null:
			continue
		for foot: Vector2 in view.anchors():
			var world := shape.anchor + foot
			anchors_in_room = anchors_in_room and AreaBounds.contains(room, Vector3(world.x, 0.0, world.y), PursuerView.SPIKE_CLEAR * 0.7)
		var box := Art.ground_bounds(shape)
		var clip_box := Art.clip_local(shape).grow(Art.CELL_SIZE + 0.0001)
		walled = walled and (not box.has_area() or clip_box.encloses(box))
	print("info: furrow wall clip length=%.2f pieces=%d" % [snapshot_length, clipped.size()])
	check(walled, "bounded room: shortened lane (%.2f m), every piece carries the wall in its clip uniforms; no ground box past the wall" % snapshot_length)
	check(anchors_in_room, "every spike foot stands inside the room with clearance")
	boss.call("set_arena_bounds", Rect2())
	await Fixture.wait_state(self, boss, Fixture.S_RECOVERY, 400)
	await physics(30)
	check(Fixture.live_pieces(arena, Fixture.FURROW).is_empty(), "the walled furrow resolved naturally")
	_furrow_spike_fit(arena, tune)


func spike_transform_source() -> String:
	# Under the headless display server the dummy rendering server does not
	# store MultiMesh instance data: get_instance_transform() returns IDENTITY
	# even though the CPU wrote the correct transform. (The rendering-method
	# name still reports forward_plus headless, so it is NOT a valid guard.)
	# Headless therefore validates the CPU-SUBMITTED transforms (the exact
	# records the view passed to set_instance_transform); a real display
	# renderer validates the actual API read-back. The dummy read-back is never
	# reported as a real one.
	return "cpu-submitted (headless)" if DisplayServer.get_name() == "headless" else "api-readback (renderer)"


func readback_in_piece(view: PursuerView, camera: Camera3D) -> bool:
	# Every instance quad of the view's MultiMesh, projected along the live
	# camera's view direction onto the ground (corners + edge midpoints), lies
	# inside the exact piece: both the CPU mirror and the production
	# HazardShape.contains_xz (margin 0). Source of the transforms: see
	# spike_transform_source() -- actual MultiMesh API read-back on a real
	# renderer, the exact CPU-submitted records under headless (which must
	# match visible_instance_count one-to-one).
	var multimesh := view.view_node().multimesh
	var facing := view.view_node().global_basis.orthonormalized().inverse() * camera.global_basis.orthonormalized()
	var forward := -facing.z
	if forward.y >= -0.05:
		return false
	var headless := DisplayServer.get_name() == "headless"
	var records := view.records()
	if headless and records.size() != multimesh.visible_instance_count:
		return false
	for index in range(multimesh.visible_instance_count):
		var placed: Transform3D = records[index]["placed"] if headless else multimesh.get_instance_transform(index)
		for corner: Vector2 in [Vector2(-0.5, -0.5), Vector2(0.5, -0.5), Vector2(0.5, 0.5), Vector2(-0.5, 0.5),
				Vector2(0.0, -0.5), Vector2(0.5, 0.0), Vector2(0.0, 0.5), Vector2(-0.5, 0.0)]:
			var point := placed * Vector3(corner.x, corner.y, 0.0)
			var travel := -point.y / forward.y
			var ground := Vector2(point.x + forward.x * travel, point.z + forward.z * travel)
			if not Art.local_inside(view.piece, ground) or not view.piece.contains_xz(view.piece.anchor + ground):
				return false
	return true


func _furrow_spike_fit(arena: Node, tune: PursuerTuning) -> void:
	# SPIKE FIT (supplementary to the real director attacks above): a real
	# PursuerHazardView under the REAL arena camera for standard, UNCLIPPED
	# real-recipe furrow pieces (tune.furrow_length / furrow_segments long,
	# furrow_width / 2 half wide, BONES) at every 45 deg heading plus the
	# shipped 200 deg bearing. In ACTIVE, at the early step (1) and the full
	# step (3), at least one spike is really drawn, at least one FULL at the
	# full step; every read-back quad's camera ground projection lies inside the
	# exact piece; per-redraw drawn + culled == anchors due (the whole-quad
	# own-piece cull is retained); budgets unchanged. Regression: at 0.055 m per
	# texel the cull refused EVERY spike at common headings (flat furrow).
	var camera: Camera3D = arena.camera
	var definition := HazardDefinition.new()
	definition.id = PursuerView.FURROW_ID
	definition.contact_margin = 0.0
	var segment := tune.furrow_length / float(tune.furrow_segments)
	var half := tune.furrow_width * 0.5
	var base := Vector2(arena.player.global_position.x, arena.player.global_position.z) + Vector2(3.0, 2.0)
	var planned := maxi(floori(segment / PursuerView.SPIKE_SPACING), 1)
	var fit_ok := camera != null
	var summary: Array[String] = []
	for heading: float in [0.0, 45.0, 90.0, 135.0, 180.0, 200.0, 225.0, 270.0, 315.0]:
		var shape := HazardShape.lane(base, deg_to_rad(heading), segment, half)
		shape.style = HazardShape.Style.BONES
		var holder := Node3D.new()
		holder.position = shape.anchor3()
		var view := PursuerView.new()
		view.setup(definition, shape)
		holder.add_child(view)
		root.add_child(holder)
		var budget := PursuerView.applies_to(definition, shape) and view.anchors().size() == mini(planned, PursuerView.MAX_SPIKES) \
			and view.anchors_dropped() == planned - mini(planned, PursuerView.MAX_SPIKES) \
			and view.view_node().multimesh.instance_count == PursuerView.MAX_UPRIGHT
		var counts: Array[int] = []
		var piece_ok := budget
		for step: int in [1, 3]:
			var culled_before := view.culled_uprights
			view.apply(PursuerView.PHASE_ACTIVE, (float(step) + 0.5) / PursuerView.FPS, tune.furrow_warning_seconds, 0.5, false)
			var due := 0
			for anchor_index in range(view.anchors().size()):
				due += 1 if view.upright_frame(anchor_index) >= 0 else 0
			var full := false
			var sized := true
			for record: Dictionary in view.records():
				full = full or int(record["frame"]) == Art.SPIKE_FULL
				var rect: Rect2i = (Art.cell(Art.Kind.SPIKE, int(record["variant"]), int(record["frame"]))[0])
				var placed: Transform3D = record["placed"]
				sized = sized and int(record["kind"]) == Art.Kind.SPIKE \
					and absf(placed.basis.y.length() - float(rect.size.y) * PursuerView.SPIKE_TEXEL) < 0.0001 \
					and absf(placed.basis.x.length() - float(rect.size.x) * PursuerView.SPIKE_TEXEL) < 0.0001
			var drawn := view.drawn_instances
			counts.append(drawn)
			piece_ok = piece_ok and drawn >= 1 and drawn <= PursuerView.MAX_SPIKES and drawn == view.records().size() \
				and drawn == view.view_node().multimesh.visible_instance_count and view.view_node().visible \
				and drawn + (view.culled_uprights - culled_before) == due and sized \
				and readback_in_piece(view, camera) and uprights_in_own_piece(view) and (step != 3 or full)
		summary.append("%.0f:%s" % [heading, str(counts)])
		fit_ok = fit_ok and piece_ok
		holder.free()
	var transform_source := spike_transform_source()
	print("info: furrow spike fit (heading:[early, full] drawn) %s; quad transforms validated from %s" % [str(summary), transform_source])
	check(fit_ok, "spike fit: every standard unclipped furrow piece at 0..315 deg (+200) really draws >= 1 SPIKE at the early and full ACTIVE step (a FULL one), %s quads project inside the exact piece, drawn + culled == due, budgets unchanged" % transform_source)
	# The own-piece cull is retained (negative control): a narrower lane whose
	# anchors still pass the clearance probes cannot hold the projected quad,
	# so every spike is culled and counted; the ground stays. Sickle / rib keep
	# the shared texel size.
	var narrow := HazardShape.lane(base, 0.0, segment, 0.3)
	narrow.style = HazardShape.Style.BONES
	var narrow_holder := Node3D.new()
	narrow_holder.position = narrow.anchor3()
	var narrow_view := PursuerView.new()
	narrow_view.setup(definition, narrow)
	narrow_holder.add_child(narrow_view)
	root.add_child(narrow_holder)
	narrow_view.apply(PursuerView.PHASE_ACTIVE, 3.5 / PursuerView.FPS, tune.furrow_warning_seconds, 0.5, false)
	var narrow_ok := not narrow_view.anchors().is_empty() and narrow_view.drawn_instances == 0 and narrow_view.records().is_empty() \
		and narrow_view.culled_uprights >= narrow_view.anchors().size() and narrow_view.ground_node().visible
	print("info: furrow narrow-lane cull control anchors=%d drawn=%d culled=%d" % [narrow_view.anchors().size(),
		narrow_view.drawn_instances, narrow_view.culled_uprights])
	narrow_holder.free()
	check(narrow_ok and is_equal_approx(PursuerView.texel_size(Art.Kind.SICKLE), Art.PIXEL_SIZE)
		and is_equal_approx(PursuerView.texel_size(Art.Kind.RIB), Art.PIXEL_SIZE)
		and is_equal_approx(PursuerView.texel_size(Art.Kind.SPIKE), PursuerView.SPIKE_TEXEL),
		"spike fit control: the whole-quad own-piece cull still refuses spikes that do not fit (narrow lane: 0 drawn, all counted); SICKLE / RIB keep 0.055 m texels")


# ------------------------------------------------------------------- ring --

func _test_ring() -> void:
	begin("ring")
	var arena: Node = await make_arena(4403)
	var boss := await spawn(arena)
	check(boss != null, "a real director hunter")
	if boss == null:
		return
	var tune: PursuerTuning = boss.get("tune")
	var started := await force(arena, boss, Fixture.RING, Fixture.RING_RANGE, Fixture.RING_BEARING)
	var pieces := Fixture.pieces_of(arena, Fixture.RING)
	var center: Vector2 = flat(boss.get("aim_origin"))
	var bearing := float(boss.get("ring_route_bearing"))
	var exact := started and pieces.size() == tune.ring_pieces()
	for hazard in pieces:
		var view := view_of(hazard)
		exact = exact and view != null and params_match(view, hazard.get("shape") as HazardShape) and view.drawn_instances == 0 \
			and anchors_clear(view, PursuerView.RIB_CLEAR) and not view.anchors().is_empty()
	check(exact, "%d broken arcs, each with the exact band uniforms and rib anchors inside it" % tune.ring_pieces())
	# Corridors: the shared radial gaps, the free annuli and the gap chords.
	var corridor_hits := 0
	var share := TAU / float(tune.ring_gaps_per_ring)
	for gap_index in range(tune.ring_gaps_per_ring):
		var gap_center := bearing + share * float(gap_index)
		for step in range(0, 121):
			var point := center + Vector2(cos(gap_center), sin(gap_center)) * (0.05 + float(step) * 0.1)
			for hazard in pieces:
				var shape: HazardShape = hazard.get("shape")
				if Art.local_inside(shape, point - shape.anchor):
					corridor_hits += 1
	var annulus_hits := 0
	for ring_index in range(tune.ring_radii.size() - 1):
		var free_radius := (float(tune.ring_radii[ring_index]) + float(tune.ring_radii[ring_index + 1])) * 0.5
		for sample in range(144):
			var angle := TAU * float(sample) / 144.0
			var point := center + Vector2(cos(angle), sin(angle)) * free_radius
			for hazard in pieces:
				var shape: HazardShape = hazard.get("shape")
				if Art.local_inside(shape, point - shape.anchor):
					annulus_hits += 1
	check(corridor_hits == 0 and annulus_hits == 0, "no piece (drawn = hurt model) touches a radial gap corridor or a free annulus (%d / %d)"
		% [corridor_hits, annulus_hits])
	var first_active := {}
	var agree := true
	var early := false
	var rises := {}
	# First ACTIVE sample per arc. An arc whose first sample lies in rise step 0
	# (phase_time < 1/12 s) must show ONLY the low rib on every drawn rib; an
	# arc may legitimately draw nothing there when the own-footprint rule refused
	# every planned rib (the culled count since its WARNING then accounts for
	# every undrawn anchor, apply by apply). At least one arc must really draw
	# low ribs, and every such arc must later draw the high rib.
	var low_first := true
	var observed_low := 0
	var accounted := true
	var low_then_high := {}
	var culled_at_warning := {}
	var first_facts: Array[String] = []
	var fade_frames := {}
	var own_piece := true
	for tick in range(300):
		var live := 0
		for index in range(pieces.size()):
			var hazard := pieces[index]
			if not is_instance_valid(hazard) or hazard.is_queued_for_deletion():
				continue
			live += 1
			var view := view_of(hazard)
			var phase := int(hazard.get("phase"))
			agree = agree and view.ground_phase == expected_phase(hazard)
			own_piece = own_piece and uprights_in_own_piece(view)
			if phase == H_WARNING:
				early = early or view.drawn_instances > 0
				culled_at_warning[index] = view.culled_uprights
			elif phase == H_ACTIVE:
				if not first_active.has(index):
					first_active[index] = float(hazard.get("age"))
					var phase_time := float(hazard.get("phase_time"))
					var frames_now := {}
					var all_low := true
					for record: Dictionary in view.records():
						frames_now[int(record["frame"])] = true
						all_low = all_low and int(record["frame"]) == Art.RIB_LOW
					var planned := view.anchors().size()
					var undrawn := planned - view.drawn_instances
					var culled_delta := view.culled_uprights - int(culled_at_warning.get(index, view.culled_uprights))
					if phase_time < 1.0 / PursuerView.FPS:
						# Every ACTIVE apply so far drew step 0 (same quads, same camera
						# basis): each refused exactly the undrawn anchors.
						var piece_accounted := view.records().size() == view.drawn_instances and undrawn >= 0 \
							and (culled_delta == 0 if undrawn == 0 else (culled_delta >= undrawn and culled_delta % undrawn == 0))
						accounted = accounted and culled_at_warning.has(index) and piece_accounted
						low_first = low_first and all_low
						if view.drawn_instances > 0 and all_low:
							observed_low += 1
							low_then_high[index] = false
					first_facts.append("#%d t=%.4f anchors=%d drawn=%d culled=%d frames=%s" % [index, phase_time, planned,
						view.drawn_instances, culled_delta, str(frames_now.keys())])
				for record: Dictionary in view.records():
					rises[int(record["frame"])] = true
					if int(record["frame"]) == Art.RIB_HIGH and low_then_high.has(index):
						low_then_high[index] = true
			elif phase == H_FADING and not bool(hazard.get("evicted")):
				agree = agree and not view.danger_visible()
				for record: Dictionary in view.records():
					fade_frames[int(record["frame"])] = true
		if live == 0:
			break
		await physics_frame
	var stagger_ok := first_active.size() == pieces.size()
	var ages: Array[String] = []
	for index in range(pieces.size()):
		var shape: HazardShape = pieces[index].get("shape") if is_instance_valid(pieces[index]) else null
		var age := float(first_active.get(index, -1.0))
		ages.append("%.3f" % age)
		if shape != null:
			var want := tune.ring_warning_seconds + shape.extra_warning
			stagger_ok = stagger_ok and age >= want - 0.0001 and age < want + 0.05
	print("info: ring first ACTIVE field ages %s rises=%s fades=%s" % [str(ages), str(rises.keys()), str(fade_frames.keys())])
	check(agree and not early, "every arc's view follows ITS field phase; no rib in WARNING; the natural fade is never a danger look")
	check(stagger_ok, "rings erupt outwards on their own field clocks (1.4 s + 0.35 s x ring)")
	var high_followed := not low_then_high.is_empty()
	for index: int in low_then_high:
		high_followed = high_followed and bool(low_then_high[index])
	print("info: ring first ACTIVE per arc %s observed_low=%d accounted=%s" % [str(first_facts), observed_low, str(accounted)])
	check(rises.has(Art.RIB_LOW) and rises.has(Art.RIB_HIGH) and low_first and observed_low > 0 and high_followed and accounted,
		"two stepped rise drawings: every rib drawn in an arc's first ACTIVE step is the low rib (%d arcs observed), then the high rib; undrawn ribs are own-footprint culls"
		% observed_low)
	check(fade_frames.has(Art.RIB_COLLAPSE) or fade_frames.has(Art.RIB_RUBBLE), "the natural fade collapses the ribs into harmless rubble")
	check(own_piece, "every drawn rib's projected footprint stays inside its own arc (corridors, annuli and gaps stay readable)")
	check(Fixture.pieces_of(arena, Fixture.RING).is_empty(), "every arc and its view is freed after its fade")


# ----------------------------------------------------------------- phase2 --

func _test_phase2() -> void:
	begin("phase2")
	var arena: Node = await make_arena(4404)
	var boss := await spawn(arena)
	check(boss != null, "a real director hunter")
	if boss == null:
		return
	Fixture.enter_phase2(boss)
	await physics(3)
	var tells_before := int((ga.sfx_counts as Dictionary).get(&"pursuer_furrow_tell", 0))
	var started := await force(arena, boss, Fixture.CLEAVE, Fixture.CLEAVE_RANGE, Fixture.CLEAVE_BEARING)
	check(started and bool(boss.call("is_phase2")) and bool(boss.get("combo_pending")), "phase 2: a real cleave queues the combo furrow")
	var overlap := false
	var furrow_seen_at := -1
	var cleave_unresolved_then := false
	var fresh := true
	for tick in range(360):
		var cleave_hurts := false
		var cleave_unresolved := false
		for hazard in Fixture.pieces_of(arena, Fixture.CLEAVE):
			cleave_hurts = cleave_hurts or bool(hazard.call("can_infect"))
			cleave_unresolved = cleave_unresolved or (int(hazard.get("phase")) < H_FADING and not bool(hazard.get("evicted")))
		var furrows := Fixture.pieces_of(arena, Fixture.FURROW)
		var furrow_hurts := false
		for hazard in furrows:
			furrow_hurts = furrow_hurts or bool(hazard.call("can_infect"))
		overlap = overlap or (cleave_hurts and furrow_hurts)
		if furrow_seen_at < 0 and not furrows.is_empty():
			furrow_seen_at = tick
			cleave_unresolved_then = cleave_unresolved
			for hazard in furrows:
				var view := view_of(hazard)
				var shape: HazardShape = hazard.get("shape")
				fresh = fresh and view != null and view.ground_phase == Art.PHASE_WARNING and view.ground_stage == 0 \
					and float(hazard.get("phase_time")) < 0.05 and is_equal_approx((hazard.get("definition") as HazardDefinition).warning_seconds,
					float(boss.get("tune").get("furrow_warning_seconds")) + shape.extra_warning)
		if furrow_seen_at >= 0 and int(boss.get("state")) == Fixture.S_RECOVERY:
			break
		await physics_frame
	print("info: phase2 combo furrow first seen at tick %d" % furrow_seen_at)
	check(furrow_seen_at > 0 and not cleave_unresolved_then, "the combo furrow pieces appear only after the cleave piece left WARNING / ACTIVE")
	check(fresh, "every combo piece starts a FRESH full warning (stage 0, 1.3 s + stagger) in its own view")
	check(not overlap and int(boss.get("combos_started")) == 1, "the cleave and the furrow never hurt at the same time; exactly one combo")
	check(int((ga.sfx_counts as Dictionary).get(&"pursuer_furrow_tell", 0)) == tells_before + 1, "the combo plays ONE fresh furrow tell")


# -------------------------------------------------------------- lifecycle --

func _test_lifecycle() -> void:
	begin("lifecycle")
	var arena: Node = await make_arena(4405)
	var boss := await spawn(arena)
	check(boss != null, "a real director hunter")
	if boss == null:
		return
	var field: Node3D = arena.hazards
	# Rejected requests build nothing.
	var rejected_before := int(field.get("requests_rejected"))
	field.set("accepting", false)
	var started := await force(arena, boss, Fixture.CLEAVE, Fixture.CLEAVE_RANGE, Fixture.CLEAVE_BEARING)
	check(started and Fixture.pieces_of(arena, Fixture.CLEAVE).is_empty() and int(field.get("requests_rejected")) == rejected_before + 1
		and get_nodes_in_group(PursuerView.GROUP).is_empty(), "a rejected request builds no piece and no view")
	field.set("accepting", true)
	# Owner cleanup (the director's evict_kind) hides every arc at once.
	started = await force(arena, boss, Fixture.RING, Fixture.RING_RANGE, Fixture.RING_BEARING)
	await physics(4)
	var rings := Fixture.pieces_of(arena, Fixture.RING)
	field.call("evict_kind", Fixture.RING, boss.get_instance_id())
	var hidden := not rings.is_empty()
	for hazard in rings:
		var view := view_of(hazard)
		hidden = hidden and view.hidden_by_eviction and not view.ground_node().visible and view.drawn_instances == 0 \
			and not view.danger_visible() and not view.seen_active
	check(started and hidden, "evict_kind hides every evicted arc at once; nothing ever looked like an eruption")
	await Fixture.wait_state(self, boss, Fixture.S_RECOVERY, 400)
	# Pause, the real pause menu and an upgrade modal freeze the views.
	started = await force(arena, boss, Fixture.FURROW, Fixture.FURROW_RANGE, Fixture.FURROW_BEARING)
	await physics(10)
	var furrows := Fixture.pieces_of(arena, Fixture.FURROW)
	var probe: Node3D = furrows[0] if not furrows.is_empty() else null
	var probe_view := view_of(probe)
	var applies := probe_view.applies if probe_view != null else -1
	var phase_time := float(probe.get("phase_time")) if probe != null else -1.0
	paused = true
	await frames(20)
	var frozen := probe_view != null and probe_view.applies == applies and float(probe.get("phase_time")) == phase_time
	paused = false
	arena.toggle_pause()
	await frames(15)
	frozen = frozen and probe_view.applies == applies and float(probe.get("phase_time")) == phase_time
	arena.toggle_pause()
	await frames(1)
	applies = probe_view.applies if probe_view != null else -1
	phase_time = float(probe.get("phase_time")) if probe != null else -1.0
	arena.run_state.grant_bonus_level()
	arena.check_level_up()
	await frames(15)
	var modal := int(arena.flow.state) == RunFlow.State.UPGRADE
	frozen = frozen and modal and probe_view.applies == applies and float(probe.get("phase_time")) == phase_time
	arena.flow.request(RunFlow.State.PLAYING)
	arena.run_state.pending_level_ups = 0
	await frames(2)
	check(started and frozen, "a paused tree, the real pause menu and an upgrade modal freeze the piece clock and its view")
	await Fixture.wait_state(self, boss, Fixture.S_RECOVERY, 400)
	await physics(40)
	# A long field step from WARNING straight into FADING: no cut is drawn.
	var stale_before := int(field.get("stale_activation_skips"))
	var lone_shape := HazardShape.sector(flat(arena.player.global_position) + Vector2(30.0, 0.0), 0.4, 5.0, 150.0)
	lone_shape.style = HazardShape.Style.BLADE
	var recipe: HazardDefinition = boss.get("cleave_hazard")
	field.request_hazard(recipe, lone_shape.anchor3(), 0, lone_shape)
	field.call("flush_now")
	var lone: Node3D = null
	for hazard in Fixture.pieces_of(arena, Fixture.CLEAVE):
		lone = hazard
	var lone_definition: HazardDefinition = lone.get("definition") if lone != null else null
	if lone != null:
		field.call("advance", lone_definition.warning_seconds + lone_definition.active_seconds + 0.05)
	var lone_view := view_of(lone)
	check(lone != null and int(lone.get("phase")) == H_FADING and int(field.get("stale_activation_skips")) == stale_before + 1
		and lone_view.ground_phase == Art.PHASE_FADING and lone_view.drawn_instances == 0 and not lone_view.danger_visible(),
		"a long step from WARNING into FADING shows only the harmless remnant (no sickle) and skips the stale cue")
	field.call("clear_all")
	await frames(2)
	check(get_nodes_in_group(PursuerView.GROUP).is_empty(), "clear_all (area travel) frees every piece view with its hazard")
	# The 12-node cap: Pursuer pieces (cap priority 2) outlive puddles.
	started = await force(arena, boss, Fixture.RING, Fixture.RING_RANGE, Fixture.RING_BEARING)
	var puddle := (load(BLOATED) as EnemyDefinition).death_hazard
	for index in range(8):
		field.request_hazard(puddle, arena.player.global_position + Vector3(14.0 + 2.0 * float(index), 0.0, 9.0))
	field.call("flush_now")
	var live_rings := Fixture.live_pieces(arena, Fixture.RING).size()
	check(started and int(field.get_child_count()) <= 12 and live_rings == 6, "the 12-node cap removes puddles, never a live Pursuer arc (%d nodes, %d arcs)"
		% [field.get_child_count(), live_rings])
	await Fixture.wait_state(self, boss, Fixture.S_RECOVERY, 400)
	field.call("clear_all")
	await physics(4)
	# Death in WARNING: the director evicts; no cut is ever drawn.
	started = await force(arena, boss, Fixture.CLEAVE, Fixture.CLEAVE_RANGE, Fixture.CLEAVE_BEARING)
	var cleaves := Fixture.pieces_of(arena, Fixture.CLEAVE)
	var dying_view := view_of(cleaves[0]) if not cleaves.is_empty() else null
	kill(boss)
	boss = null
	await frames(3)
	check(started and dying_view != null and is_instance_valid(dying_view) and dying_view.hidden_by_eviction and not dying_view.seen_active
		and not dying_view.ground_node().visible and dying_view.drawn_instances == 0, "a death in the WARNING hides the sector at once; no cut is drawn")
	# Restart through the REAL pause menu: its Restart button -> restart_requested ->
	# Arena.leave_paused_run(true) -> SceneTree.reload_current_scene(). STAGING:
	# make_arena() instantiates arena.tscn with debug_fixture = false, so
	# debug_hooks is null and debug_navigation_requested does NOT intercept the
	# navigation (asserted); the reload builds a fresh Arena from the same file.
	var restarted_from: Node = await make_arena(4408)
	var restart_boss := await spawn(restarted_from)
	var restart_started: bool = restart_boss != null and await force(restarted_from, restart_boss, Fixture.FURROW, Fixture.FURROW_RANGE,
		Fixture.FURROW_BEARING)
	var old_hazards: Array[Node3D] = Fixture.pieces_of(restarted_from, Fixture.FURROW)
	var old_views: Array[Node] = []
	for hazard in old_hazards:
		var view := view_of(hazard)
		if view != null:
			old_views.append(view)
	var old_id := restarted_from.get_instance_id()
	var not_intercepted: bool = restarted_from.get("debug_hooks") == null and restarted_from.scene_file_path == ARENA_SCENE
	restarted_from.toggle_pause()
	await frames(2)
	var pause_menu := restarted_from.get("pause_menu") as Control
	var restart_button: Button = null
	if pause_menu != null:
		restart_button = pause_menu.get("restart_button") as Button
	var paused_ok := int(restarted_from.flow.state) == RunFlow.State.PAUSED and paused and pause_menu != null and pause_menu.visible \
		and restart_button != null and not restart_button.disabled
	if restart_button != null:
		restart_button.pressed.emit()
	await frames(8)
	var fresh_arena := current_scene
	var old_gone := not is_instance_valid(restarted_from)
	for node: Node in old_hazards:
		old_gone = old_gone and not is_instance_valid(node)
	for node: Node in old_views:
		old_gone = old_gone and not is_instance_valid(node)
	var fresh_ok := fresh_arena != null and fresh_arena.get_instance_id() != old_id and fresh_arena.scene_file_path == ARENA_SCENE \
		and fresh_arena.get("flow") != null and int(fresh_arena.flow.state) == RunFlow.State.PLAYING and not paused \
		and Fixture.pieces_of(fresh_arena, Fixture.FURROW).is_empty() and get_nodes_in_group(PursuerView.GROUP).is_empty()
	print("info: lifecycle restart pieces=%d views=%d intercepted=%s paused=%s old_gone=%s fresh=%s" % [old_hazards.size(), old_views.size(),
		str(not not_intercepted), str(paused_ok), str(old_gone), str(fresh_ok)])
	check(restart_started and not old_views.is_empty() and old_views.size() == old_hazards.size() and not_intercepted and paused_ok
		and old_gone and fresh_ok,
		"pause menu Restart (real reload, not intercepted) frees every old furrow piece and view and builds a fresh PLAYING Arena with none")
	# Result: a fresh hunter's telegraphs are evicted at the shutdown.
	var second: Node = await make_arena(4406)
	var other := await spawn(second)
	started = other != null and await force(second, other, Fixture.FURROW, Fixture.FURROW_RANGE, Fixture.FURROW_BEARING)
	var marked := Fixture.pieces_of(second, Fixture.FURROW)
	second.finish_run(false, &"hit")
	await frames(3)
	var result_hidden := not marked.is_empty()
	for hazard in marked:
		var view := view_of(hazard)
		result_hidden = result_hidden and (not is_instance_valid(view) or (view.hidden_by_eviction and not view.ground_node().visible))
	check(started and result_hidden, "the run result evicts the pending furrow; every view is hidden")
	paused = false
	var applies_after := {}
	for view_node: Node in get_nodes_in_group(PursuerView.GROUP):
		applies_after[view_node] = (view_node as PursuerView).applies
	await frames(10)
	var still := true
	for view_node: Variant in applies_after:
		still = still and (not is_instance_valid(view_node) or (view_node as PursuerView).applies == int(applies_after[view_node]))
	check(still, "after the result nothing advances a view (the field is frozen with the run)")
	change_scene_to_file(TITLE_SCENE)
	await frames(8)
	check(get_nodes_in_group(PursuerView.GROUP).is_empty(), "Title frees every Pursuer view with the arena")


# --------------------------------------------------------------------- ab --

func _scenario(detach: bool) -> Dictionary:
	PursuerView.detach_new = detach
	seed(434343)
	var arena: Node = await make_arena(1414)
	# Deterministic coupling (see ArenaPhysicsDriver) from BEFORE the hunter
	# exists: every later run-loop step is one physics tick of 1/60 s.
	arena.set_process(false)
	var driver := ArenaPhysicsDriver.new()
	driver.name = "ABPhysicsDriver"
	driver.arena = arena
	arena.add_child(driver)
	var boss := await spawn(arena)
	var trace: Array = []
	var timing: Array = []
	if boss == null:
		PursuerView.detach_new = false
		return {"trace": trace, "timing": timing, "counters": [], "drew": false, "views_seen": 0, "applies_seen": 0, "visible_ticks": 0,
			"coupled": false}
	# View evidence is sampled INSIDE the tick loop while the pieces exist (a
	# ring has faded and been freed long before the last of its 190 ticks).
	# Read-only: it never touches the trace, the boss or the field.
	var views_seen := {}
	var applies_seen := 0
	var visible_ticks := 0
	var rng: RandomNumberGenerator = boss.get("behavior_rng")
	var field: Node3D = arena.hazards
	var plan := [[Fixture.CLEAVE, Fixture.CLEAVE_RANGE, Fixture.CLEAVE_BEARING, 110], [Fixture.FURROW, Fixture.FURROW_RANGE,
		Fixture.FURROW_BEARING, 170], [Fixture.RING, Fixture.RING_RANGE, Fixture.RING_BEARING, 190]]
	var frames_at_start := -1
	var advances_at_start := -1
	var elapsed_at_start := 0.0
	var frames_at_end := -1
	var advances_at_end := -1
	var elapsed_at_end := 0.0
	var advanced_window := 0.0
	var seconds_at_start := 0.0
	for step_index in range(plan.size()):
		var step: Array = plan[step_index]
		# The unwrapped fixture force (physics-tick waits only) + exactly ONE
		# physics tick for the field's deferred flush: never a process-frame
		# wait, whose physics-tick count varies under --max-fps 60.
		await Fixture.force(self, arena, boss, StringName(step[0]), float(step[1]), float(step[2]))
		await physics_frame
		for tick in range(int(step[3])):
			if frames_at_start < 0:
				frames_at_start = Engine.get_physics_frames()
				advances_at_start = driver.advances
				seconds_at_start = driver.advanced_seconds
				elapsed_at_start = float(arena.get("elapsed_time"))
			var ages: Array[float] = []
			for hazard: Node in field.get_children():
				ages.append(snappedf(float(hazard.get("age")), 0.0001))
			# Timing diagnostics only (never compared as the trace).
			timing.append({"step": String(step[0]), "tick": tick, "physics_frame": Engine.get_physics_frames() - frames_at_start,
				"driver_advances": driver.advances - advances_at_start, "elapsed": float(arena.get("elapsed_time")), "piece_ages": ages,
				"boss_state_time": boss.get("state_time")})
			var phases: Array[int] = []
			for hazard: Node in field.get_children():
				phases.append(int(hazard.get("phase")))
			trace.append([int(boss.get("state")), boss.global_position.snapped(Vector3.ONE * 0.0001), rng.state,
				bool(field.call("has_unresolved_kind", Fixture.CLEAVE)), bool(field.call("has_unresolved_kind", Fixture.FURROW)),
				bool(field.call("has_unresolved_kind", Fixture.RING)), field.find_touching(arena.player.global_position) != null, phases])
			var tick_visible := false
			for seen_node: Node in get_nodes_in_group(PursuerView.GROUP):
				var live := seen_node as PursuerView
				if live == null:
					continue
				views_seen[live.get_instance_id()] = true
				applies_seen = maxi(applies_seen, live.applies)
				var ground := live.ground_node()
				tick_visible = tick_visible or (ground != null and ground.visible) or live.drawn_instances > 0
			visible_ticks += 1 if tick_visible else 0
			await physics_frame
	frames_at_end = Engine.get_physics_frames()
	advances_at_end = driver.advances
	advanced_window = driver.advanced_seconds - seconds_at_start
	elapsed_at_end = float(arena.get("elapsed_time"))
	# Coupling health: exactly one Arena advance per physics tick of the
	# window, all of it at the physics delta, and nothing else moved the clock.
	var coupled := frames_at_start >= 0 and frames_at_end - frames_at_start >= trace.size() \
		and advances_at_end - advances_at_start == frames_at_end - frames_at_start \
		and absf((elapsed_at_end - elapsed_at_start) - advanced_window) < 1.0e-6 and not arena.is_processing()
	print("info: ab coupling detach=%s physics_ticks=%d arena_advances=%d elapsed=%.6f advanced=%.6f process=%s" % [str(detach),
		frames_at_end - frames_at_start, advances_at_end - advances_at_start, elapsed_at_end - elapsed_at_start, advanced_window,
		str(arena.is_processing())])
	var counters := [(boss.get("attacks_planned") as Dictionary).duplicate(), int(boss.get("pieces_requested")), int(boss.get("windups_started")),
		int(field.get("requests_received")), int(field.get("hazards_created")), int(field.get("hazards_evicted")),
		int(field.get("activation_cues")), int(field.get("stale_activation_skips")), int(arena.combat.hazard_hits),
		int(arena.run_state.hits_taken), int(arena.run_state.hits_ignored)]
	var drew := false
	for view_node: Node in get_nodes_in_group(PursuerView.GROUP):
		drew = drew or (view_node as PursuerView).applies > 0
	var applied := 0
	for hazard: Node in field.get_children():
		var view := view_of(hazard)
		applied += view.applies if view != null else 0
	var defeated := [0]
	boss.connect(&"defeated", func(_enemy: Node) -> void: defeated[0] = int(defeated[0]) + 1)
	kill(boss)
	boss = null
	await physics(4)
	counters.append(int(defeated[0]))
	PursuerView.detach_new = false
	print("info: ab detach=%s views_seen=%d max_applies=%d visible_ticks=%d end_applies=%d" % [str(detach), views_seen.size(),
		applies_seen, visible_ticks, applied])
	return {"trace": trace, "timing": timing, "counters": counters, "drew": drew or applied > 0 or applies_seen > 0 or visible_ticks > 0,
		"views_seen": views_seen.size(), "applies_seen": applies_seen, "visible_ticks": visible_ticks, "coupled": coupled}


func _test_ab() -> void:
	begin("ab")
	var drawn: Dictionary = await _scenario(false)
	var detached: Dictionary = await _scenario(true)
	var trace_a: Array = drawn["trace"]
	var trace_b: Array = detached["trace"]
	check(bool(drawn["coupled"]) and bool(detached["coupled"]),
		"both runs advanced the real Arena exactly once per physics tick at the physics delta (no PROCESS-delta advance)")
	check(trace_a.size() == 470 and trace_a.size() == trace_b.size(), "both runs recorded the same number of ticks (%d)" % trace_a.size())
	var first_diff := -1
	for index in range(mini(trace_a.size(), trace_b.size())):
		if trace_a[index] != trace_b[index]:
			first_diff = index
			break
	var timing_diff := -1
	var all_timing_a: Array = drawn["timing"]
	var all_timing_b: Array = detached["timing"]
	for index in range(mini(all_timing_a.size(), all_timing_b.size())):
		if all_timing_a[index] != all_timing_b[index]:
			timing_diff = index
			break
	print("info: ab first trace diff %d, first timing diff %d (step / tick / relative physics frame / advances / elapsed / piece ages / boss state time)"
		% [first_diff, timing_diff])
	if first_diff >= 0:
		# Which components differ, and the timing of both runs around it.
		var row_a: Array = trace_a[first_diff]
		var row_b: Array = trace_b[first_diff]
		for part in range(mini(row_a.size(), TRACE_PARTS.size())):
			if row_a[part] != row_b[part]:
				print("info: ab first diff %d component %s: drawn=%s detached=%s" % [first_diff, TRACE_PARTS[part], str(row_a[part]),
					str(row_b[part])])
		for index in range(maxi(first_diff - 2, 0), mini(first_diff + 1, mini(all_timing_a.size(), all_timing_b.size()))):
			print("info: ab timing %d drawn=%s" % [index, str(all_timing_a[index])])
			print("info: ab timing %d detached=%s" % [index, str(all_timing_b[index])])
	check(first_diff < 0, "per-tick state, position, boss RNG state, field queries, contact and piece phases are identical (first diff %d)" % first_diff)
	check(drawn["counters"] == detached["counters"], "attack / piece / request / field / activation / contact / hit / kill facts are identical %s vs %s"
		% [str(drawn["counters"]), str(detached["counters"])])
	check(bool(drawn["drew"]) and not bool(detached["drew"]) and int(drawn["views_seen"]) > 0
		and int(detached["views_seen"]) > 0 and int(detached["applies_seen"]) == 0
		and int(detached["visible_ticks"]) == 0,
		"the first run really drew while its pieces existed (views %d, max applies %d, visible ticks %d), the second built views too and really was detached (views %d, applies %d, visible ticks %d)"
		% [int(drawn["views_seen"]), int(drawn["applies_seen"]), int(drawn["visible_ticks"]), int(detached["views_seen"]),
		int(detached["applies_seen"]), int(detached["visible_ticks"])])


# ----------------------------------------------------------------- stress --

func _test_stress() -> void:
	begin("stress")
	var arena: Node = await make_arena(4407)
	var boss := await spawn(arena)
	check(boss != null, "a real director hunter")
	if boss == null:
		return
	var field: Node3D = arena.hazards
	var made_before := Art.ground_materials_made
	var started := await force(arena, boss, Fixture.RING, Fixture.RING_RANGE, Fixture.RING_BEARING)
	var rings := Fixture.pieces_of(arena, Fixture.RING)
	var budgets := started and rings.size() == 6 and Art.ground_materials_made == made_before + 6
	var materials := {}
	for hazard in rings:
		var view := view_of(hazard)
		budgets = budgets and view.view_node().multimesh.instance_count == PursuerView.MAX_UPRIGHT \
			and view.view_node().multimesh.mesh == Art.upright_quad() and view.ground_node().mesh == Art.ground_plane() \
			and view.anchors().size() <= PursuerView.MAX_RIBS
		materials[view.ground_node().material_override] = true
	check(budgets and materials.size() == 6, "per arc: one private ground material on the ONE shared plane, one 6-slot MultiMesh on the ONE shared quad")
	await Fixture.wait_state(self, boss, Fixture.S_RECOVERY, 400)
	field.call("clear_all")
	await frames(2)
	# Decoration overflow: a near-full ring keeps its whole ground, drops ribs.
	var far := Vector3(3000.0, 0.0, -3000.0)
	var recipes: Array[HazardDefinition] = [boss.get("cleave_hazard"), boss.get("furrow_hazard"), boss.get("ring_hazard")]
	var shapes: Array[HazardShape] = [HazardShape.sector(flat(far), 0.7, 5.0, 150.0), HazardShape.lane(flat(far) + Vector2(12.0, 0.0), 1.2, 2.8, 0.75),
		HazardShape.arc(flat(far) + Vector2(-14.0, 0.0), 11.5, 12.5, 0.1, TAU - 0.2)]
	shapes[0].style = HazardShape.Style.BLADE
	shapes[1].style = HazardShape.Style.BONES
	shapes[2].style = HazardShape.Style.BONES
	for index in range(3):
		field.request_hazard(recipes[index], shapes[index].anchor3(), 0, shapes[index])
	field.call("flush_now")
	arena.player.global_position = far + Vector3(0.0, arena.player.global_position.y, 4.0)
	await physics(3)
	var longest := 0.0
	for recipe in recipes:
		longest = maxf(longest, recipe.sanitized().warning_seconds)
	field.call("advance", longest + 0.1)
	var local_ok := true
	var drawn := 0
	var overflow_ok := false
	for hazard: Node in field.get_children():
		var view := view_of(hazard)
		if view == null:
			local_ok = false
			continue
		view.refresh()
		drawn += view.drawn_instances
		var extent := (hazard.get("shape") as HazardShape).max_extent()
		var box := view.view_node().custom_aabb
		if view.drawn_instances > 0 and (box.get_center().length() > extent + 2.0 or box.size.length() > 2.0 * extent + 4.0):
			local_ok = false
		if view.ground_node().transform.origin.length() > extent + 1.0:
			local_ok = false
		for record: Dictionary in view.records():
			local_ok = local_ok and (record["placed"] as Transform3D).origin.length() < extent + 2.0
		if (hazard.get("shape") as HazardShape).kind == HazardShape.Kind.ARC:
			overflow_ok = view.anchors().size() == PursuerView.MAX_RIBS and view.anchors_dropped() > 0 and view.ground_node().visible \
				and view.danger_visible()
	check(local_ok and drawn > 0, "at (+3000, -3000) every ground transform, upright bound and instance is LOCAL to its piece (%d drawn)" % drawn)
	check(overflow_ok, "a near-full ring caps its ribs at %d (extra anchors dropped) and still shows its whole danger ground" % PursuerView.MAX_RIBS)
	# Global RNG probe. The field / audio / arena work above is done (a live
	# field.advance legitimately plays activation cues, and GameAudio's pitch
	# jitter uses the global RNG). Now ONLY view operations run, synchronously
	# (no frame can pass): setup + apply + refresh of a fresh view on each REAL
	# piece's shape and definition, plus a refresh of each live piece view.
	var view_ops := 0
	var probe_drawn := 0
	var probe_grounds := 0
	var holders: Array[Node3D] = []
	seed(6161)
	var probe := randi()
	seed(6161)
	for hazard: Node in field.get_children():
		var live_view := view_of(hazard)
		if live_view == null:
			continue
		live_view.refresh()
		view_ops += 1
		probe_drawn += live_view.drawn_instances
		var holder := Node3D.new()
		holder.name = "RngProbeHolder"
		root.add_child(holder)
		holder.global_transform = (hazard as Node3D).global_transform
		holders.append(holder)
		var definition: HazardDefinition = hazard.get("definition")
		var fresh := PursuerView.new()
		fresh.setup(definition, hazard.get("shape") as HazardShape)
		holder.add_child(fresh)
		fresh.apply(int(hazard.get("phase")), float(hazard.get("phase_time")), definition.warning_seconds, definition.fade_seconds,
			bool(hazard.get("evicted")))
		fresh.refresh()
		view_ops += 3
		probe_drawn += fresh.drawn_instances
		probe_grounds += 1 if fresh.ground_node().visible else 0
	var rng_after := randi()
	for probe_holder in holders:
		probe_holder.free()
	print("info: stress RNG probe view_ops=%d drawn=%d grounds=%d" % [view_ops, probe_drawn, probe_grounds])
	check(rng_after == probe and view_ops >= 12 and probe_drawn > 0 and probe_grounds > 0,
		"piece views never draw from the global RNG (%d synchronous setup / apply / refresh operations, %d uprights drawn)" % [view_ops, probe_drawn])
	check(Art.atlas_builds == 1, "the shared atlas was still built only once")
	field.call("clear_all")
	await frames(2)
