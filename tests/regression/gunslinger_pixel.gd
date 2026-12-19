extends SceneTree

# ---------------------------------------------------------------------------
# GUNSLINGER PIXEL regression (Gunslinger pixel-art pass: attack VFX + report routing). It
# exercises the PRODUCTION art module, the run's pixel renderer
# (CombatController.pixel_fx), real arenas, real Player triggers, real
# bullets in real physics steps and the real Powder Mark / Steady Hand
# models. Gameplay balance stays covered by gunslinger_balance /
# character_balance / character_skill_expansion; here only the
# presentation boundary and that it changes no gameplay fact.
#
#   art        one shared atlas: every cell alpha 0/1, <= 6 colours, closed
#              tinted outline, free border; compact sizes (muzzle ~8x8, hit
#              7x7, blast 24x24 inside the shipped blast radius incl. the
#              ground it hides); hot muzzle its own larger hot drawing, split
#              wider; exact 8 octants; crit/ricochet palette channels; no
#              shader TIME; ground cell rule and bounded caches
#   ownership  only the pistol resource is styled; from_stats / incendiary
#              are not; the stamp survives boosted / follow-up copies
#   arena      Split Shot: ONE muzzle and ONE report per trigger, N real
#              projectiles all drawn by the renderer (legacy body hidden);
#              hot muzzle + hot report replacing gun_shot; Hot + Crit +
#              Pierce + Ricochet on one real bullet: reduced pierce accent,
#              crit accents, spark only at the real redirect, all looks
#              combined, pierce-before-ricochet and unique hit ids intact;
#              loadout change: a flying bullet keeps its style, Dragon Breath
#              shells stay untouched
#   powder     no mark before the third real trigger, the pixel reticle on
#              the marked target, ONE blast flipbook + exact radius rim per
#              RESOLVED explosion, no extra hit, rim on the model's clock
#   steady     ring APPEAR once at the real readiness change, at the feet,
#              RELEASE + steady muzzle only on real consumption, hidden at
#              once when movement discards it
#   isolation  Scattergunner pellets are never Gunslinger-styled (they
#              belong to the Scattergunner renderer), the shotgun
#              report is untouched, this renderer stays idle for them and
#              for the Reaper
#   lifecycle  pause freezes the renderer clock; a dense real volley
#              overflows the HIT budget while every real contact is still
#              accepted; a huge step expires bursts silently; travel, the
#              secured cancellation, a result and Restart clear / free it
#   farorigin  the surface is unbounded: at home and after teleporting the
#              REAL player beyond the old +-2048 m culling box (one positive,
#              one negative world translation, shot lanes free of cacti),
#              the renderer's custom_aabb (view-local) encloses every live
#              owned projectile and every drawn quad corner read back from
#              the MultiMesh, stays small and is no longer origin-anchored;
#              the same real shot lands with the same damage everywhere
#              (crit chance staged to 0 for a deterministic comparison)
#
#   REAL RENDERER REQUIRED (no --headless): the farorigin quad-corner checks
#   read the drawn quads back from the renderer's MultiMesh buffer, and the
#   headless/dummy rendering server returns IDENTITY from
#   MultiMesh.get_instance_transform for every index. Launched headless, the
#   suite refuses to run: it prints "GUNSLINGER PIXEL UNSUPPORTED ..." plus a
#   failing summary and exits 2 BEFORE touching leases, settings or scenes.
#   Mandatory gate (Forward+, fixed 60 fps recommended):
#
#   <godot_console.exe> --path . --audio-driver Dummy --fixed-fps 60 \
#       --script res://tests/regression/gunslinger_pixel.gd
#
# Prints "SECTION <name>", "FAIL: ..." lines, "SECTION <name> checks=N" and
# "GUNSLINGER PIXEL CHECKS=N FAILURES=M sections=K/K"; exits 1 on any failure,
# 2 when started without a rendering device.
# All four persistence leases are held; the real settings/profile files are
# compared byte-for-byte (SHA-256) at the end. Never exported.
# ---------------------------------------------------------------------------

const Art := preload("res://scripts/presentation/gunslinger_pixel_art.gd")
const Fx := preload("res://scripts/presentation/gunslinger_pixel_fx.gd")
const PowderMarks := preload("res://scripts/combat/powder_marks.gd")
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
# Ground depth hidden behind an upright billboard of height H is H / CAMERA_SIN.
const CAMERA_SIN := 0.819
# Floors equal the checks each finished section makes unconditionally (no
# early returns or skipped branches; the art kind loop is 6 checks, the rim
# radius loop 3). The initial scaffolding over-estimated four of them and
# was corrected after an audit: art 40 -> 35, arena 30 -> 26, powder 12 -> 11,
# lifecycle 14 -> 13 (ownership 8, steady 9, isolation 7 unchanged).
# farorigin: 8 checks per origin x 3 origins + 2 summary checks = 26.
const SECTION_MINIMUMS := {"art": 35, "ownership": 8, "arena": 26, "powder": 11, "steady": 9, "isolation": 7,
	"lifecycle": 13, "farorigin": 26}
# Far-origin case: the old fixed culling box was origin +-OLD_CULL_EXTENT.
const OLD_CULL_EXTENT := 2048.0
const FAR_TARGETS: Array[Vector3] = [Vector3(5216.0, 0.0, 3104.0), Vector3(-6304.0, 0.0, -4720.0)]
# Shot lanes at the feet (x from -west to +east, |dz| <= half width) must be
# free of cacti so the real shot reaches its tank / flies freely.
const FAR_LANE_WEST := 5.0
const FAR_LANE_EAST := 5.0
const FAR_LANE_HALF := 1.5
const FAR_ATTEMPTS := 8
# "Small": the live quads here span a few metres; never a world-sized box.
const FAR_MAX_BOX := 64.0

var checks := 0
var failures := 0
var section := ""
var section_counts := {}
var captured: Array = []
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
	# Fail fast before any lease, setting or scene change: the MultiMesh
	# buffer readbacks need a real rendering device (see the header).
	if DisplayServer.get_name() == "headless":
		printerr("GUNSLINGER PIXEL UNSUPPORTED: --headless has no rendering device; MultiMesh readbacks would be"
			+ " identity transforms. Run without --headless, e.g. <godot_console.exe> --path . --audio-driver Dummy"
			+ " --fixed-fps 60 --script res://tests/regression/gunslinger_pixel.gd")
		print("GUNSLINGER PIXEL UNSUPPORTED MODE headless (real renderer required)")
		print("GUNSLINGER PIXEL CHECKS=0 FAILURES=1 sections=0/%d" % SECTION_MINIMUMS.size())
		quit(2)
		return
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
	_test_ownership()
	await _test_arena()
	await _test_powder()
	await _test_steady()
	await _test_isolation()
	await _test_lifecycle()
	await _test_far_origin()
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
	print("GUNSLINGER PIXEL CHECKS=%d FAILURES=%d sections=%d/%d" % [checks, failures, complete, SECTION_MINIMUMS.size()])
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
		arena.set(property, 4646)
	change_scene_to_node(arena)
	await frames(5)
	arena.director.spawning_enabled = false
	arena.run_state.immunity_remaining = 1.0e6
	arena.combat.clear_transient_actors(null)
	await physics(2)
	return arena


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


func capture(_origin: Vector3, _direction: Vector3, payload: AttackPayload, critical: bool) -> void:
	captured.append([payload, critical])


func fire(arena: Node, direction: Vector3) -> void:
	# One REAL trigger through Player._perform_attack, cooldown reset first.
	arena.player.shot_cooldown = 0.0
	arena.player._perform_attack(direction)


func fx_of(arena: Node) -> Fx:
	return arena.combat.pixel_fx as Fx


func spawned(fx: Fx, kind: int) -> int:
	return int(fx.spawned.get(kind, 0))


func played(id: StringName) -> int:
	return int(ga.sfx_counts.get(id, 0))


func quiet_audio() -> void:
	# Stop old voices BEFORE resetting the counters (assertions assume an idle pool).
	ga.stop_all_sfx()
	ga.reset_stats()


func health_lost(enemy: Node) -> float:
	return float(enemy.get("max_health")) - float(enemy.get("health"))


func newest(fx: Fx, kind: int) -> Dictionary:
	var best := {}
	for entry: Dictionary in fx.bursts():
		if int(entry["kind"]) == kind and (best.is_empty() or int(entry["order"]) > int(best["order"])):
			best = entry
	return best


func cell_image(kind: int, variant: int, frame: int, octant: int) -> Image:
	var entry := Art.cell(kind, variant, frame, octant)
	var rect: Rect2i = entry[0]
	return Art.atlas_texture().get_image().get_region(rect)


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


func same_color(a: Color, b: Color) -> bool:
	return absf(a.r - b.r) < 0.006 and absf(a.g - b.g) < 0.006 and absf(a.b - b.b) < 0.006


func has_color(image: Image, color: Color) -> bool:
	for y in range(image.get_height()):
		for x in range(image.get_width()):
			var pixel := image.get_pixel(x, y)
			if pixel.a > 0.5 and same_color(pixel, color):
				return true
	return false


func shader_code_without_comments(code: String) -> String:
	# Godot shader source minus /* block */ and // line comments (the shader
	# language has no string literals, so no quoting rules are needed).
	var without_blocks := RegEx.create_from_string("(?s)/\\*.*?\\*/").sub(code, " ", true)
	return RegEx.create_from_string("//[^\\n]*").sub(without_blocks, "", true)


func cell_problem(image: Image, outline: Color) -> String:
	# "" when the cell is drop-style pixel art: alpha 0/1, <= 6 colours, every
	# coloured texel enclosed by opaque texels (only the tinted outline may
	# reach the cell edge; the atlas gutter separates cells).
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


# -------------------------------------------------------------------- art --

func _test_art() -> void:
	begin("art")
	var atlas := Art.atlas_texture()
	var builds := int(Art.atlas_builds)
	check(Art.atlas_texture() == atlas and int(Art.atlas_builds) == builds, "one atlas, built once and shared")
	check(atlas.get_width() == Art.ATLAS_WIDTH and atlas.get_height() <= 256, "a small atlas (%dx%d)" % [atlas.get_width(),
		atlas.get_height()])
	var kinds := [Art.Kind.MUZZLE, Art.Kind.PROJECTILE, Art.Kind.HOT_PROJECTILE, Art.Kind.HIT, Art.Kind.SPARK, Art.Kind.BLAST]
	for kind: int in kinds:
		var problems := PackedStringArray()
		var cells := 0
		for variant in range(Art.variant_count(kind)):
			var outline: Color = Art.colors_for(kind, variant)[Art.K_OUTLINE]
			for frame in range(Art.frame_count(kind, variant)):
				for octant in range(8 if Art.is_directional(kind) else 1):
					if not Art.has_cell(kind, variant, frame, octant):
						problems.append("missing %d/%d/%d" % [variant, frame, octant])
						continue
					cells += 1
					var problem := cell_problem(cell_image(kind, variant, frame, octant), outline)
					if not problem.is_empty():
						problems.append("%d/%d/%d %s" % [variant, frame, octant, problem])
		check(problems.is_empty() and cells > 0, "kind %d: %d cells are alpha 0/1, <= 6 colours, closed by a tinted outline %s"
			% [kind, cells, str(problems.slice(0, 3))])
	# Compact sizes (opaque extent incl. outline, east-facing).
	var base := opaque_box(cell_image(Art.Kind.MUZZLE, Art.MUZZLE_BASE, 0, 0))
	var split := opaque_box(cell_image(Art.Kind.MUZZLE, Art.MUZZLE_SPLIT, 0, 0))
	var hot_image := cell_image(Art.Kind.MUZZLE, Art.MUZZLE_HOT, 0, 0)
	var hot := opaque_box(hot_image)
	print("info: muzzle boxes base=%s split=%s hot=%s" % [str(base.size), str(split.size), str(hot.size)])
	check(base.size.x <= 9 and base.size.y <= 9 and base.size.x >= 6, "the base muzzle star is about 8x8 (%s)" % str(base.size))
	check(split.size.y > base.size.y, "Split Shot widens the muzzle across the aim (%d > %d)" % [split.size.y, base.size.y])
	check(hot.size.x > base.size.x and hot.size.y > base.size.y and Art.cell(Art.Kind.MUZZLE, Art.MUZZLE_HOT, 0, 0)[0].size.x > 15,
		"Hot Barrel: a larger muzzle on its own bigger canvas")
	check(has_color(hot_image, Art.HOT_MUZZLE_COLORS[Art.K_BODY]) and not has_color(hot_image, Art.MUZZLE_COLORS[Art.K_BODY]),
		"Hot Barrel uses its own hot palette (no recoloured base pixels)")
	var hot_count := opaque_count(hot_image)
	var base_count := opaque_count(cell_image(Art.Kind.MUZZLE, Art.MUZZLE_BASE, 0, 0))
	check(hot_count != base_count * 4 and hot_count > base_count, "the hot star is drawn, not a 2x upscale (%d vs %d)" % [hot_count, base_count])
	check(has_color(cell_image(Art.Kind.MUZZLE, Art.MUZZLE_STEADY, 0, 0), Art.MUZZLE_COLORS[Art.K_ACCENT])
		and not has_color(cell_image(Art.Kind.MUZZLE, Art.MUZZLE_BASE, 0, 0), Art.MUZZLE_COLORS[Art.K_ACCENT]),
		"only the consumed Steady Hand muzzle carries the steel accent")
	var hit := opaque_box(cell_image(Art.Kind.HIT, Art.HIT_PLAIN, 0, 0))
	check(hit.size.x <= 7 and hit.size.y <= 7, "the hit accent is 7x7 (%s)" % str(hit.size))
	check(opaque_count(cell_image(Art.Kind.HIT, Art.HIT_PIERCE, 0, 0)) < opaque_count(cell_image(Art.Kind.HIT, Art.HIT_PLAIN, 0, 0)),
		"a pierce-through accent is reduced")
	var shot := opaque_box(cell_image(Art.Kind.PROJECTILE, 0, 0, 0))
	check(shot.size.x <= 7 and shot.size.y <= 7, "a compact projectile (%s)" % str(shot.size))
	# Directions: exact mirrored octants, distinct diagonals.
	var east := cell_image(Art.Kind.MUZZLE, Art.MUZZLE_BASE, 0, 0)
	var west := cell_image(Art.Kind.MUZZLE, Art.MUZZLE_BASE, 0, 4)
	var mirrored := east.duplicate() as Image
	mirrored.flip_x()
	check(mirrored.get_data() == west.get_data(), "west is the exact mirror of east (whole-texel directions)")
	check(east.get_data() != cell_image(Art.Kind.MUZZLE, Art.MUZZLE_BASE, 0, 1).get_data(), "the diagonal is its own drawing")
	# Palette channels combine.
	var rose: Color = Art.SHOT_COLORS[Art.K_ACCENT]
	check(not has_color(cell_image(Art.Kind.PROJECTILE, 0, 0, 0), rose) and has_color(cell_image(Art.Kind.PROJECTILE,
		Art.SHOT_CRIT, 0, 0), rose), "crit adds rose jag tips, plain shots have none")
	var combo := cell_image(Art.Kind.HOT_PROJECTILE, Art.SHOT_CRIT | Art.SHOT_RICOCHET, 0, 0)
	check(has_color(combo, rose) and has_color(combo, Art.RICOCHET_GOLD) and has_color(combo, Art.HOT_SHOT_COLORS[Art.K_BODY]),
		"hot + crit + ricochet coexist on one projectile cell")
	check(has_color(cell_image(Art.Kind.HIT, Art.HIT_CRIT, 0, 0), Art.CRIT_COLORS[Art.K_BODY])
		and not has_color(cell_image(Art.Kind.HIT, Art.HIT_PLAIN, 0, 0), Art.CRIT_COLORS[Art.K_BODY]), "a crit hit is the rose jagged star")
	# Blast: 24x24, inside the shipped minimum radius including the ground it hides.
	var outside := 0
	var remnant_low := true
	for frame in range(Art.BLAST_FRAMES):
		var image := cell_image(Art.Kind.BLAST, 0, frame, 0)
		for y in range(image.get_height()):
			for x in range(image.get_width()):
				if image.get_pixel(x, y).a < 0.5:
					continue
				var lateral := (float(x) + 0.5 - 12.0) * Art.PIXEL_SIZE
				var height := (24.0 - float(y)) * Art.PIXEL_SIZE
				var behind := Art.BLAST_TOWARD_CAMERA - height / CAMERA_SIN
				if Vector2(lateral, behind).length() > Art.MIN_SHIPPED_BLAST_RADIUS or Vector2(lateral, Art.BLAST_TOWARD_CAMERA).length() > Art.MIN_SHIPPED_BLAST_RADIUS:
					outside += 1
				if frame >= 6 and y < 14:
					remnant_low = false
	check(Art.cell(Art.Kind.BLAST, 0, 0, 0)[0].size == Art.BLAST_SIZE, "the Powder blast is a 24x24 flipbook")
	check(outside == 0, "every blast texel and the ground it hides stay inside the %.1f m radius (%d outside)"
		% [Art.MIN_SHIPPED_BLAST_RADIUS, outside])
	check(remnant_low and has_color(cell_image(Art.Kind.BLAST, 0, 6, 0), Art.BLAST_COLORS[Art.K_DARK]),
		"the last two frames are a low dark remnant")
	# Clock and shader.
	check(near(Art.total_seconds(Art.Kind.MUZZLE, 0), 0.125, 0.001) and near(Art.total_seconds(Art.Kind.BLAST, 0), 0.5 + 1.0 / 3.0, 0.001),
		"muzzle 3 frames @ 24 fps, blast 6 @ 12 fps + 2 remnant @ 6 fps")
	check(Art.frame_at(Art.timeline(Art.Kind.HIT, 0), 0.0) == 0 and Art.frame_at(Art.timeline(Art.Kind.HIT, 0), 5.0) == -1,
		"a frame is a pure function of the age (a long step just ends it)")
	# TIME is judged on the executable shader source only: the production
	# comment explaining "there is no TIME" is documentation, not a use. The
	# live material's code is inspected as well as the constant.
	var live_code := (Art.upright_material().shader as Shader).code
	var executable := shader_code_without_comments(Art.WEAPON_SHADER_CODE)
	var time_token := RegEx.create_from_string("\\bTIME\\b")
	check(executable.contains("fragment") and time_token.search(executable) == null and live_code == Art.WEAPON_SHADER_CODE
		and Art.upright_material() == Art.upright_material() and Art.upright_quad().material == Art.upright_material(),
		"one shared shader material without executable TIME")
	# Ground art.
	var ring := Art.ring_image(Art.RING_READY)
	var ring_outside := 0
	for y in range(ring.get_height()):
		for x in range(ring.get_width()):
			var d := Vector2(float(x) + 0.5 - 6.0, float(y) + 0.5 - 6.0).length() * Art.CELL_SIZE
			if ring.get_pixel(x, y).a > 0.0 and d > 0.55 + 0.0001:
				ring_outside += 1
	check(ring_outside == 0 and Art.ring_material(Art.RING_READY) == Art.ring_material(Art.RING_READY),
		"the foot ring is a shared 0.1 m cell ring within 0.55 m")
	for radius: float in [1.5, 1.75, 2.0]:
		var rim := Art.rim_image(radius, 0)
		var cells := rim.get_width()
		var beyond := 0
		for y in range(cells):
			for x in range(cells):
				var centre := Vector2(float(x) + 0.5 - cells * 0.5, float(y) + 0.5 - cells * 0.5) * Art.CELL_SIZE
				if rim.get_pixel(x, y).a > 0.0 and centre.length() > radius + 0.0001:
					beyond += 1
		var gaps := 0
		for index in range(72):
			var angle := TAU * float(index) / 72.0
			var covered := false
			for sample in range(10):
				var probe := Vector2(cos(angle), sin(angle)) * (radius - 0.19 + 0.02 * float(sample))
				var cell := Vector2i(floori(probe.x / Art.CELL_SIZE + cells * 0.5), floori(probe.y / Art.CELL_SIZE + cells * 0.5))
				if rim.get_pixel(clampi(cell.x, 0, cells - 1), clampi(cell.y, 0, cells - 1)).a > 0.5:
					covered = true
			if not covered:
				gaps += 1
		check(beyond == 0 and gaps == 0, "radius %.2f: the rim is complete and never beyond the radius (%d / %d)" % [radius, beyond, gaps])
	var resets := int(Art.rim_cache_resets)
	for index in range(40):
		Art.rim_material(0.6 + 0.05 * float(index), 0)
	check(int(Art.rim_entry_count()) <= Art.MAX_RIM_ENTRIES and int(Art.rim_cache_resets) > resets, "the rim cache stays bounded")
	var mark := Art.mark_image()
	check(mark.get_width() == Art.MARK_TEXELS and cell_problem(mark, Art.MARK_COLORS[Art.K_OUTLINE]).is_empty(),
		"the mark reticle is an 11x11 drop-style sprite")
	check(Fx.MUZZLE_BUDGET + Fx.HIT_BUDGET + Fx.SPARK_BUDGET + Fx.BLAST_BUDGET <= Fx.MAX_TRANSIENT and Fx.MAX_TRANSIENT <= 48
		and Fx.MAX_PROJECTILES == 256, "hard budgets: transient <= 48, projectiles = the 256 bullet cap")


# -------------------------------------------------------------- ownership --

func _test_ownership() -> void:
	begin("ownership")
	check(Art.style_for_weapon(load(PISTOL)) == Art.STYLE_ID, "the Gunslinger pistol owns the style")
	check(Art.style_for_weapon(load(SHOTGUN)) == &"" and Art.style_for_weapon(load(SABER)) == &"" and Art.style_for_weapon(null) == &"",
		"shotgun, scythe and nothing do not")
	var stats := WeaponStats.new()
	var plain := AttackPayload.from_stats(stats)
	check(plain.shot_style == &"" and not Art.owns(plain), "a payload built without a Player trigger keeps the old look")
	plain.shot_style = Art.STYLE_ID
	check(Art.owns(plain), "a stamped payload is owned")
	plain.incendiary = true
	check(not Art.owns(plain), "an incendiary (Dragon Breath) trigger is never restyled")
	plain.incendiary = false
	check(plain.make_boosted(stats, false, 0.5).shot_style == Art.STYLE_ID and plain.make_follow_up(0.5).shot_style == Art.STYLE_ID,
		"the stamp survives boosted and follow-up copies (frozen snapshot)")
	var hot := plain.make_boosted(stats, false, 0.0)
	hot.empowered = true
	hot.steady_bonus = 1.0
	check(Art.muzzle_variant(hot) == Art.MUZZLE_HOT, "hot owns its muzzle drawing even with steady")
	plain.projectile_count = 5
	check(Art.muzzle_variant(plain) == Art.MUZZLE_SPLIT and Art.hit_variant(true, true) == Art.HIT_PIERCE_CRIT,
		"split fan / pierce + crit accent selection")


# ------------------------------------------------------------------ arena --

func _test_arena() -> void:
	begin("arena")
	var arena: Node = await new_arena(GUNSLINGER)
	var player: Node3D = arena.player
	var fx := fx_of(arena)
	check(fx != null and fx.get_parent() == arena.combat and fx.get_parent() != arena.effects, "the renderer is the combat controller's child")
	check(fx != null and fx.view_node().multimesh.instance_count == Fx.MAX_PROJECTILES + Fx.MAX_TRANSIENT
		and fx.view_node().multimesh.mesh == Art.upright_quad(), "ONE bounded MultiMesh with the shared quad")
	var camera: Camera3D = arena.camera
	var right := camera.global_basis.x.normalized()
	var up := camera.global_basis.y.normalized()
	check(Art.octant_of(Vector3.RIGHT, right, up) == 0 and Art.octant_of(Vector3.FORWARD, right, up) == 2
		and Art.octant_of(Vector3.BACK, right, up) == 6, "world aim -> screen octant through the live camera")
	# Split Shot: one muzzle, one report, N real projectiles.
	check(give(arena, &"split_shot", 3), "Split Shot rank 3 applies")
	player.shot_requested.connect(capture)
	captured.clear()
	quiet_audio()
	var muzzles := spawned(fx, Art.Kind.MUZZLE)
	var bullets_before: int = arena.combat.bullets_spawned
	fire(arena, Vector3.RIGHT)
	var count: int = player.get_stats().projectile_count
	check(count >= 3 and captured.size() == count and int(arena.combat.bullets_spawned) - bullets_before == count,
		"the trigger emits its %d real projectiles (unchanged count)" % count)
	check(spawned(fx, Art.Kind.MUZZLE) == muzzles + 1 and int(newest(fx, Art.Kind.MUZZLE).get("variant", -1)) == Art.MUZZLE_SPLIT,
		"ONE widened muzzle for the whole fan")
	check(played(&"gun_shot") == 1, "ONE gun_shot report for the fan (%d)" % played(&"gun_shot"))
	var origin := player.global_position + Vector3.UP * 0.9
	var muzzle_point: Vector3 = newest(fx, Art.Kind.MUZZLE).get("point", Vector3.INF)
	check(muzzle_point.distance_to(origin + Vector3.RIGHT * player.get("weapon").muzzle_forward) < 0.01, "the muzzle sits on the real firing ray")
	var legacy_hidden := true
	for bullet: Node in arena.bullets.get_children():
		legacy_hidden = legacy_hidden and bool(bullet.get("pixel_style")) and not (bullet.get_node("MeshInstance3D") as Node3D).visible \
			and not (bullet.get_node("GPUParticles3D") as GPUParticles3D).emitting
	check(legacy_hidden and fx.projectile_count() == count, "every pellet is drawn by the renderer, its sphere/trail hidden")
	fx.refresh()
	check(fx.drawn_instances == count + 1, "one draw call holds %d projectiles + 1 muzzle (%d instances)" % [count, fx.drawn_instances])
	# An ordinary pistol bullet lives 18 m / 32 m/s = 0.56 s.
	await physics(steps(0.7))
	check(fx.projectile_count() == 0 and fx.live_count(Art.Kind.MUZZLE) == 0, "projectiles and the muzzle end with their real lifetime")
	# Hot Barrel: its own muzzle, hot projectiles, the hot report replacing gun_shot.
	check(give(arena, &"long_barrel", 1), "Hot Barrel rank 1 applies")
	player.set("hot_barrel_counter", int(player.get_stats().hot_barrel_every) - 1)
	quiet_audio()
	captured.clear()
	fire(arena, Vector3.RIGHT)
	var hot_payload: AttackPayload = captured[0][0]
	check(hot_payload.empowered and int(newest(fx, Art.Kind.MUZZLE).get("variant", -1)) == Art.MUZZLE_HOT, "the hot trigger shows the hot muzzle")
	var first_bullet: Node3D = arena.bullets.get_child(0)
	check(int(fx.projectile_look(first_bullet).get("kind", -1)) == Art.Kind.HOT_PROJECTILE, "hot projectiles")
	check(played(&"gun_shot_hot") == 1 and played(&"gun_shot") == 0, "the hot report REPLACES gun_shot (one report)")
	arena.combat.clear_transient_actors(null)
	await physics(2)
	# Hot + Crit + Pierce + Ricochet on ONE real bullet with the real hot snapshot.
	check(give(arena, &"piercing_rounds", 1) and give(arena, &"ricochet", 1), "Piercing Rounds and Ricochet apply")
	player.set("hot_barrel_counter", int(player.get_stats().hot_barrel_every) - 1)
	captured.clear()
	fire(arena, Vector3.LEFT)
	var combo: AttackPayload = captured[0][0]
	arena.combat.clear_transient_actors(null)
	await physics(1)
	var first := spawn(arena, TANK, Vector3(3.0, 0.0, 0.0), 20.0)
	var second := spawn(arena, TANK, Vector3(5.5, 0.0, 0.0), 20.0)
	var third := spawn(arena, TANK, Vector3(5.5, 0.0, 3.2), 20.0)
	await physics(2)
	var hits_before := spawned(fx, Art.Kind.HIT)
	var sparks_before := spawned(fx, Art.Kind.SPARK)
	var direct_before: int = arena.combat.direct_hits
	arena.combat.spawn_bullet(player.global_position + Vector3.UP * 0.9, Vector3.RIGHT, combo, true)
	var bullet: Node3D = arena.bullets.get_child(arena.bullets.get_child_count() - 1)
	var seen := {}
	var sequence: Array = []
	var look := {}
	var hit_log: Array = []
	var ricochets := 0
	var halo := false
	var early_redirect := false
	for index in range(steps(1.0)):
		await physics_frame
		for entry: Dictionary in fx.bursts():
			if not seen.has(int(entry["order"])):
				seen[int(entry["order"])] = true
				sequence.append([int(entry["kind"]), int(entry["variant"])])
		if not is_instance_valid(bullet):
			break
		hit_log = (bullet.get("hit_log") as Array).duplicate()
		ricochets = int(bullet.get("ricochets_done"))
		halo = halo or bullet.get_node_or_null(^"RicochetHalo") != null
		if bool(bullet.get("redirected")):
			early_redirect = early_redirect or int(bullet.get("pierce_left")) > 0
			if look.is_empty():
				look = fx.projectile_look(bullet)
	print("info: combo sequence %s hit_log %d ricochets %d" % [str(sequence), hit_log.size(), ricochets])
	# The bullet frees itself in the step of its last contact, so the polled
	# log holds the first two; the third is proven by the combat counter.
	var direct := int(arena.combat.direct_hits) - direct_before
	check(hit_log.size() >= 2 and hit_log[0] == first.get_instance_id() and hit_log[1] == second.get_instance_id()
		and not early_redirect, "gameplay unchanged: pierce through the line first, never a redirect before")
	check(direct == 3 and health_lost(second) > 0.0 and health_lost(third) > 0.0,
		"three direct hits on three different tanks (unique ids), the ricochet reached the third (%d)" % direct)
	check(near(health_lost(first), combo.hit_damage(null, true), 0.001), "the first hit keeps the hot crit damage (%.3f)" % health_lost(first))
	check(spawned(fx, Art.Kind.HIT) - hits_before == 3 and spawned(fx, Art.Kind.SPARK) - sparks_before == ricochets and ricochets == 1,
		"one accent per REAL contact, one spark per REAL redirect")
	var kinds := sequence.map(func(item: Array) -> int: return int(item[0]))
	check(sequence.size() == 4 and kinds == [Art.Kind.HIT, Art.Kind.HIT, Art.Kind.SPARK, Art.Kind.HIT]
		and int(sequence[0][1]) == Art.HIT_PIERCE_CRIT and int(sequence[1][1]) == Art.HIT_CRIT and int(sequence[3][1]) == Art.HIT_CRIT,
		"reduced crit pierce accent, crit stop accent, spark at the redirect, crit accent (%s)" % str(sequence))
	check(int(look.get("kind", -1)) == Art.Kind.HOT_PROJECTILE and int(look.get("variant", 0)) == Art.SHOT_CRIT | Art.SHOT_RICOCHET,
		"after the redirect the bullet shows hot + crit + ricochet together")
	check(not halo, "no torus halo child on an owned bullet")
	arena.combat.clear_transient_actors(null)
	await physics(2)
	# Loadout change mid-flight: the flying bullet keeps its snapshot style.
	fire(arena, Vector3.FORWARD)
	var flying: Node3D = arena.bullets.get_child(0)
	player.call("set_ultimate_shot_style", &"ultimate_dragon_shot", true)
	quiet_audio()
	muzzles = spawned(fx, Art.Kind.MUZZLE)
	fire(arena, Vector3.BACK)
	var flame: Node3D = arena.bullets.get_child(arena.bullets.get_child_count() - 1)
	check(bool(flying.get("pixel_style")) and int(fx.projectile_look(flying).size()) == 2, "the earlier bullet stays styled in flight")
	check(not bool(flame.get("pixel_style")) and flame.get_node_or_null(^"FlameShell") != null
		and (flame.get_node("MeshInstance3D") as Node3D).visible, "a Dragon Breath pellet keeps its flame shell and sphere")
	check(spawned(fx, Art.Kind.MUZZLE) == muzzles and played(&"ultimate_dragon_shot") == 1 and played(&"gun_shot") == 0,
		"Dragon Breath: no pixel muzzle, its own report replaces the shot")
	player.call("set_ultimate_shot_style", &"", false)


# ----------------------------------------------------------------- powder --

func _test_powder() -> void:
	begin("powder")
	var arena: Node = await new_arena(GUNSLINGER)
	var fx := fx_of(arena)
	var marks: PowderMarks = arena.combat.powder_marks
	check(give(arena, &"powder_mark", 1), "Powder Mark rank 1 applies")
	var tank := spawn(arena, TANK, Vector3(5.0, 0.0, 0.0), 50.0)
	await physics(2)
	for shot in range(2):
		fire(arena, Vector3.RIGHT)
		await physics(steps(0.35))
	check(not marks.is_marked(tank) and marks.mark_visuals().is_empty(), "no mark before the real third trigger")
	fire(arena, Vector3.RIGHT)
	await physics(steps(0.35))
	var reticle := marks.mark_visual_of(tank)
	check(marks.is_marked(tank) and reticle != null and reticle.mesh == PowderMarks.shared_mark_mesh(), "the third real trigger marks: one reticle")
	check(reticle != null and reticle.mesh.surface_get_material(0) == Art.mark_material() and reticle.is_visible_in_tree(),
		"the reticle is the shared pixel material")
	var offset := reticle.global_position - tank.global_position if reticle != null else Vector3.ZERO
	check(Vector2(offset.x, offset.z).length() < 0.05 and offset.y > 1.5, "it floats right above ITS target")
	var radius := float(arena.player.get_stats().powder_mark_radius)
	var blasts_before := spawned(fx, Art.Kind.BLAST)
	var done: int = marks.explosions_done
	var blast_hits: int = marks.blast_hits
	var death_point := tank.global_position
	tank.call("take_attributed_hit", 1.0e6, DamageSource.PROJECTILE)
	for index in range(6):
		await physics_frame
		if marks.explosions_done > done:
			break
	check(marks.explosions_done == done + 1 and spawned(fx, Art.Kind.BLAST) == blasts_before + 1,
		"ONE blast flipbook for ONE resolved explosion")
	var blast := newest(fx, Art.Kind.BLAST)
	var blast_point: Vector3 = blast.get("point", Vector3.INF)
	check(Vector2(blast_point.x - death_point.x, blast_point.z - death_point.z).length() < 0.05, "the blast stands on the death point")
	check(marks.blast_hits == blast_hits, "the art adds no hit (blast hits unchanged with no neighbour)")
	var rims := marks.blast_visuals()
	check(rims.size() == 1 and near(rims[0].scale.x, Art.rim_extent(radius), 0.0001)
		and rims[0].material_override == Art.rim_material(radius, 0), "the exact-radius pixel rim at once (no growing scale)")
	await physics(steps(0.3))
	check(marks.blast_visuals().is_empty() and fx.live_count(Art.Kind.BLAST) == 1, "the rim cools away on the model clock; the remnant lingers")
	await physics(steps(0.7))
	check(fx.live_count(Art.Kind.BLAST) == 0, "the blast and its remnant end on the gameplay clock")


# ----------------------------------------------------------------- steady --

func _test_steady() -> void:
	begin("steady")
	var arena: Node = await new_arena(GUNSLINGER)
	var player: Node3D = arena.player
	var fx := fx_of(arena)
	check(give(arena, &"steady_hand", 1), "Steady Hand rank 1 applies")
	await physics(steps(0.5))
	check(not fx.ring_node().visible and fx.ring_appears == 0, "no ring while charging")
	await physics(steps(0.65))
	check(bool(player.get("steady_ready")) and fx.ring_appears == 1, "the ring appears once at the real readiness change")
	await physics(steps(0.5))
	fx.refresh()
	var ring := fx.ring_node()
	var feet := ring.global_position - player.global_position
	check(ring.visible and fx.ring_phase == Fx.Ring.READY and fx.ring_appears == 1 and Vector2(feet.x, feet.z).length() < 0.01,
		"READY at the feet, never re-appearing while stored")
	fire(arena, Vector3.RIGHT)
	check(int(newest(fx, Art.Kind.MUZZLE).get("variant", -1)) == Art.MUZZLE_STEADY, "the consumed bonus fires the stronger muzzle")
	await physics(2)
	check(fx.ring_releases == 1 and fx.ring_phase == Fx.Ring.RELEASE, "RELEASE only on real consumption")
	fire(arena, Vector3.RIGHT)
	check(int(newest(fx, Art.Kind.MUZZLE).get("variant", -1)) == Art.MUZZLE_BASE, "the next trigger is ordinary again")
	await physics(steps(1.2))
	check(fx.ring_appears == 2 and fx.ring_phase == Fx.Ring.READY, "ready again")
	Input.action_press(&"move_right")
	await physics(3)
	Input.action_release(&"move_right")
	fx.refresh()
	check(not fx.ring_node().visible and fx.ring_releases == 1, "moving discards: hidden at once, no release")


# -------------------------------------------------------------- isolation --

func _test_isolation() -> void:
	begin("isolation")
	var arena: Node = await new_arena(SCATTERGUNNER)
	var fx := fx_of(arena)
	var walker := spawn(arena, WALKER, Vector3(2.5, 0.0, 0.0), 20.0)
	await physics(2)
	quiet_audio()
	fire(arena, Vector3.RIGHT)
	# The Scattergunner pixel-art pass changed the shotgun's OWN look (its pellets are now drawn by the
	# separate Scattergunner renderer); what this check guards is unchanged:
	# a shotgun pellet is never Gunslinger-styled or fed to THIS renderer.
	var legacy: bool = arena.bullets.get_child_count() > 0
	for bullet: Node in arena.bullets.get_children():
		legacy = legacy and not bool(bullet.get("pixel_style")) and bool(bullet.get("scatter_style")) \
			and bool(arena.combat.scatter_fx.is_tracked(bullet as Node3D))
	check(legacy, "Scattergunner pellets are never Gunslinger-styled (drawn by their own renderer)")
	check(fx.projectile_count() == 0 and spawned(fx, Art.Kind.MUZZLE) == 0, "the renderer stays idle for the shotgun")
	check(played(&"shotgun_blast") == 1 and played(&"gun_shot") == 0 and played(&"gun_shot_hot") == 0, "the shotgun report is untouched")
	await physics(steps(0.3))
	check(health_lost(walker) > 0.0 and spawned(fx, Art.Kind.HIT) == 0, "shotgun contacts damage as before, without pixel accents")
	var reaper: Node = await new_arena(REAPER)
	var reaper_fx := fx_of(reaper)
	fire(reaper, Vector3.RIGHT)
	await physics(2)
	check(reaper_fx.live_count() == 0 and spawned(reaper_fx, Art.Kind.MUZZLE) == 0, "a Reaper swing never feeds the renderer")
	check(reaper.combat.pixel_fx != fx, "every run composes its own renderer")
	check(not is_instance_valid(fx), "the previous run's renderer was freed with its scene")


# -------------------------------------------------------------- lifecycle --

func _test_lifecycle() -> void:
	begin("lifecycle")
	var arena: Node = await new_arena(GUNSLINGER)
	var fx := fx_of(arena)
	# Pause freezes the renderer clock and every burst.
	fire(arena, Vector3.RIGHT)
	var clock := fx.clock()
	var ages := str(fx.bursts())
	arena.toggle_pause()
	await frames(12)
	check(near(fx.clock(), clock) and str(fx.bursts()) == ages and fx.live_count(Art.Kind.MUZZLE) == 1, "pause freezes the bursts")
	arena.toggle_pause()
	await physics(steps(0.3))
	check(fx.live_count() == 0 and fx.clock() > clock, "after resume they finish on the gameplay clock")
	# Dense real volley: the HIT budget overflows, every real contact still lands.
	check(give(arena, &"split_shot", 3) and give(arena, &"piercing_rounds", 2), "a dense piercing fan")
	var walkers: Array[Node3D] = []
	for column in range(4):
		for row in range(6):
			walkers.append(spawn(arena, WALKER, Vector3(2.5 + 0.8 * float(column), 0.0, -2.0 + 0.8 * float(row)), 100.0))
	await physics(3)
	var hits_before := spawned(fx, Art.Kind.HIT)
	var direct_before: int = arena.combat.direct_hits
	var overflow_before := int(fx.overflowed.get(Art.Kind.HIT, 0))
	var peak := 0
	for trigger in range(4):
		fire(arena, Vector3.RIGHT)
		await physics_frame
		peak = maxi(peak, fx.live_count(Art.Kind.HIT))
	for index in range(steps(0.4)):
		await physics_frame
		peak = maxi(peak, fx.live_count(Art.Kind.HIT))
	var requested := spawned(fx, Art.Kind.HIT) - hits_before
	print("info: dense volley contacts=%d hit_peak=%d overflowed=%d" % [requested, peak,
		int(fx.overflowed.get(Art.Kind.HIT, 0)) - overflow_before])
	check(requested > Fx.HIT_BUDGET, "the volley made more real contacts than the HIT budget (%d)" % requested)
	check(peak <= Fx.HIT_BUDGET and fx.peak_transient <= Fx.MAX_TRANSIENT, "live accents never exceed the budget (%d)" % peak)
	check(int(fx.overflowed.get(Art.Kind.HIT, 0)) > overflow_before, "decoration was dropped (oldest evicted)")
	check(int(arena.combat.direct_hits) - direct_before == requested, "every real contact was still accepted as a hit")
	# A huge step ends every burst without catch-up or sound.
	fire(arena, Vector3.RIGHT)
	quiet_audio()
	fx.advance(30.0)
	check(fx.live_count() == 0 and int(ga.stats["played"]) == 0, "a huge step ends bursts silently")
	# Travel clears.
	fire(arena, Vector3.RIGHT)
	var clears := fx.clears
	arena.travel.debug_enabled = true
	var travelled := bool(arena.travel.debug_travel_now(true))
	await frames(8)
	check(travelled and fx.clears > clears and fx.live_count() == 0 and fx.projectile_count() == 0, "area travel leaves no accent or projectile")
	for index in range(240):
		if arena.flow.is_playing():
			break
		await process_frame
	await physics(4)
	# Secured cancellation and the result clear.
	fire(arena, Vector3.RIGHT)
	arena.combat.cancel_pending_effects()
	check(fx.live_count() == 0, "the secured-finale cancellation clears the accents")
	fire(arena, Vector3.RIGHT)
	check(fx.live_count() == 1, "a fresh muzzle before the result")
	arena.finish_run(false, &"hit")
	await frames(10)
	check(int(arena.flow_state) == FLOW_RESULT and fx.live_count() == 0 and not fx.ring_node().visible, "the run result clears them")
	# Restart frees the renderer with the scene.
	var restarted: Node = await new_arena(GUNSLINGER)
	check(not is_instance_valid(fx) and fx_of(restarted) != null and fx_of(restarted).live_count() == 0, "Restart: a fresh, empty renderer")


# ------------------------------------------------------------- far origin --

func cactus_points() -> Array[Vector3]:
	# The live cacti of the surface's recycled desert tiles (real obstacles).
	var result: Array[Vector3] = []
	var ground := root.find_child("DesertGround", true, false)
	if ground == null:
		return result
	for list: Array in ground.get("_tile_cacti"):
		for cactus: Variant in list:
			if is_instance_valid(cactus) and (cactus as Node3D).is_inside_tree():
				result.append((cactus as Node3D).global_position)
	return result


func lanes_clear(feet: Vector3) -> bool:
	for point in cactus_points():
		var dx := point.x - feet.x
		var dz := point.z - feet.z
		if dx >= -FAR_LANE_WEST - FAR_LANE_HALF and dx <= FAR_LANE_EAST + FAR_LANE_HALF and absf(dz) <= FAR_LANE_HALF:
			return false
	return true


func on_camera(camera: Camera3D, point: Vector3) -> bool:
	return not camera.is_position_behind(point) and camera.get_viewport().get_visible_rect().has_point(camera.unproject_position(point))


func _test_far_origin() -> void:
	begin("farorigin")
	var arena: Node = await new_arena(GUNSLINGER)
	var player: Node3D = arena.player
	var fx := fx_of(arena)
	var view := fx.view_node()
	var multimesh := view.multimesh
	var children := fx.get_child_count()
	player.shot_requested.connect(capture)
	# Fixture staging: no crit roll, so the three shots are directly comparable.
	var stats: WeaponStats = player.get_stats()
	var crit_before := stats.crit_chance
	stats.crit_chance = 0.0
	var damages: Array[float] = []
	damages.append(await _far_case(arena, "home", player.global_position, false))
	for target: Vector3 in FAR_TARGETS:
		damages.append(await _far_case(arena, "far %s" % str(target), target, true))
	stats.crit_chance = crit_before
	print("info: far-origin damages %s bounds_updates %d" % [str(damages), fx.bounds_updates])
	check(damages.size() == 3 and damages[0] > 0.0 and near(damages[1], damages[0], 0.001) and near(damages[2], damages[0], 0.001),
		"gameplay unchanged far from the origin: the same real shot deals the same damage (%s)" % str(damages))
	check(fx.view_node() == view and view.multimesh == multimesh and fx.get_child_count() == children
		and multimesh.instance_count == Fx.MAX_PROJECTILES + Fx.MAX_TRANSIENT and fx.bounds_updates > 0,
		"one view, one MultiMesh, no extra nodes: only the bounds value follows the quads (%d updates)" % fx.bounds_updates)


func _far_case(arena: Node, label: String, target: Vector3, far: bool) -> float:
	# One origin: move the REAL player there (a debug placement; the desert
	# tiles recycle around it), then a real shot into a surviving tank, then a
	# free shot west whose projectile and muzzle are live at the bounds check.
	var player: Node3D = arena.player
	var camera: Camera3D = arena.camera
	var fx := fx_of(arena)
	arena.combat.clear_transient_actors(null)
	await physics(2)
	var feet := Vector3.INF
	for attempt in range(FAR_ATTEMPTS):
		var candidate := target + Vector3(0.0, 0.0, 6.0 * float(attempt))
		player.global_position = Vector3(candidate.x, player.global_position.y, candidate.z)
		player.set("velocity", Vector3.ZERO)
		await physics(4)
		var here := player.global_position
		if Vector2(here.x - candidate.x, here.z - candidate.z).length() < 0.05 and lanes_clear(here):
			feet = here
			break
	var beyond := feet.is_finite() and (absf(feet.x) > OLD_CULL_EXTENT or absf(feet.z) > OLD_CULL_EXTENT)
	check(feet.is_finite() and beyond == far, "%s: the player stands at %s with clear shot lanes (beyond the old +-%d m box: %s)"
		% [label, str(feet), int(OLD_CULL_EXTENT), str(beyond)])
	# A real hit on a surviving tank.
	var tank := spawn(arena, TANK, Vector3(3.5, 0.0, 0.0), 20.0)
	await physics(2)
	captured.clear()
	var hits_before := spawned(fx, Art.Kind.HIT)
	var direct_before: int = arena.combat.direct_hits
	fire(arena, Vector3.RIGHT)
	for index in range(steps(0.5)):
		await physics_frame
		if spawned(fx, Art.Kind.HIT) > hits_before:
			break
	var damage := health_lost(tank) if is_instance_valid(tank) else -1.0
	var expected := -2.0
	if not captured.is_empty():
		expected = (captured[0][0] as AttackPayload).hit_damage(null, bool(captured[0][1]))
	check(int(arena.combat.direct_hits) - direct_before == 1 and spawned(fx, Art.Kind.HIT) == hits_before + 1
		and near(damage, expected, 0.001) and is_instance_valid(tank) and float(tank.get("health")) > 0.0,
		"%s: one real contact, one accent, the payload's damage (%.3f / %.3f)" % [label, damage, expected])
	# A free shot: its projectile and muzzle (and the hit accent if still
	# running) are live quads now.
	fire(arena, Vector3.LEFT)
	await physics(3)
	fx.refresh()
	var view := fx.view_node()
	var multimesh := view.multimesh
	var box: AABB = view.custom_aabb
	var to_local := view.global_transform.affine_inverse()
	var owned: Array[Node3D] = []
	for bullet: Node in arena.bullets.get_children():
		if bool(bullet.get("pixel_style")) and not bullet.is_queued_for_deletion():
			owned.append(bullet as Node3D)
	var drawn := multimesh.visible_instance_count
	check(owned.size() >= 1 and fx.projectile_count() == owned.size() and fx.live_count(Art.Kind.MUZZLE) >= 1
		and drawn == fx.projectile_count() + fx.live_count(), "%s: %d owned projectiles + %d bursts drawn (%d instances)"
		% [label, owned.size(), fx.live_count(), drawn])
	var uncovered := 0
	var off_camera := 0
	for bullet in owned:
		if not box.has_point(to_local * bullet.global_position):
			uncovered += 1
		if not on_camera(camera, bullet.global_position):
			off_camera += 1
	check(owned.size() >= 1 and uncovered == 0, "%s: the bounds %s enclose every live owned projectile (%d outside)"
		% [label, str(box), uncovered])
	# Every drawn quad's four corners, read back from the instance buffer.
	var quad := Art.upright_quad().get_aabb()
	var corners := 0
	var outside := 0
	for index in range(drawn):
		var instance := multimesh.get_instance_transform(index)
		for corner_x: float in [0.0, 1.0]:
			for corner_y: float in [0.0, 1.0]:
				var corner := instance * (quad.position + Vector3(quad.size.x * corner_x, quad.size.y * corner_y, 0.0))
				corners += 1
				if not box.has_point(corner):
					outside += 1
	check(corners == drawn * 4 and drawn >= 2 and outside == 0, "%s: the bounds enclose all %d quad corners (%d outside)"
		% [label, corners, outside])
	var world_box := view.global_transform * box
	check(box.has_volume() and box.size.x < FAR_MAX_BOX and box.size.y < FAR_MAX_BOX and box.size.z < FAR_MAX_BOX
		and (not far or not world_box.has_point(Vector3.ZERO)), "%s: bounded (%s), not anchored at the world origin" % [label,
		str(world_box.size)])
	check(owned.size() >= 1 and off_camera == 0, "%s: the live projectiles are on the real camera (%d off)" % [label, off_camera])
	var old_box := AABB(Vector3(-OLD_CULL_EXTENT, -64.0, -OLD_CULL_EXTENT), Vector3(OLD_CULL_EXTENT * 2.0, 128.0, OLD_CULL_EXTENT * 2.0))
	check(old_box.intersects(world_box) != far, "%s: the old fixed origin box would %s these quads" % [label,
		"have culled" if far else "still contain"])
	return damage
